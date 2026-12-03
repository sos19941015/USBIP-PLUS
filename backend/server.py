#!/usr/bin/env python3
"""LAN-bound, fixed-operation API for the USB/IP web manager."""

import http.server
import ipaddress
import json
import mimetypes
import os
import re
import subprocess
import sys
from pathlib import Path

CONFIG = Path(os.environ.get("USBIP_CONFIG", "/etc/usbip-autobind.conf"))
WEB_ROOT = Path(os.environ.get("USBIP_WEB_ROOT", "/opt/usbip-web-manager/web"))
MAX_BODY = 65536
BUSID_RE = re.compile(r"^[0-9]+-[0-9]+(?:\.[0-9]+)*$")
IDENTITY_RE = re.compile(r"^[0-9a-fA-F]{4}\|[0-9a-fA-F]{4}\|[^\r\n]*$")


def command(args, timeout=12):
    return subprocess.run(args, check=False, capture_output=True, text=True, timeout=timeout)


def property_for(busid, key):
    result = command(["udevadm", "info", "--query=property", "--path=/sys/bus/usb/devices/" + busid])
    prefix = key + "="
    for line in result.stdout.splitlines():
        if line.startswith(prefix):
            return line[len(prefix):]
    return ""


def configured_identities():
    try:
        return [line.strip() for line in CONFIG.read_text().splitlines()
                if line.strip() and not line.startswith("#")]
    except FileNotFoundError:
        return []


def devices():
    configured = set(configured_identities())
    result = []
    for entry in Path("/sys/bus/usb/devices").glob("*"):
        busid = entry.name
        if not BUSID_RE.fullmatch(busid) or not (entry / "idVendor").is_file():
            continue
        device_class = entry / "bDeviceClass"
        if device_class.is_file() and device_class.read_text().strip().lower() == "09":
            continue
        vendor = (entry / "idVendor").read_text().strip()
        product = (entry / "idProduct").read_text().strip()
        serial = property_for(busid, "ID_SERIAL_SHORT")
        identity = f"{vendor}|{product}|{serial}"
        manufacturer = property_for(busid, "ID_VENDOR_FROM_DATABASE") or property_for(busid, "ID_VENDOR")
        model = property_for(busid, "ID_MODEL_FROM_DATABASE") or property_for(busid, "ID_MODEL")
        label = " ".join(part for part in (manufacturer, model) if part) or "USB 裝置"
        result.append({
            "busid": busid,
            "identity": identity,
            "name": f"{label} ({vendor}:{product})",
            "enabled": identity in configured,
            "bound": (entry / "driver").is_symlink() and (entry / "driver").resolve().name == "usbip-host",
        })
    return sorted(result, key=lambda item: item["busid"])


def service_state():
    active = command(["systemctl", "is-active", "usbip-server.service"]).stdout.strip() == "active"
    enabled = command(["systemctl", "is-enabled", "usbip-server.service"]).stdout.strip() == "enabled"
    current = devices()
    connected_identities = {item["identity"] for item in current}
    return {
        "active": active,
        "enabled": enabled,
        "devices": current,
        "offline": [identity for identity in configured_identities()
                    if identity not in connected_identities],
        "exports": [f'{item["busid"]} · {item["name"]}' for item in current if item["bound"]],
    }


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "USBIPWeb/1.0"

    def log_message(self, fmt, *args):
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    def body(self):
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0 or length > MAX_BODY:
            raise ValueError("Invalid request size")
        return json.loads(self.rfile.read(length))

    def reply(self, code, data, content_type="application/json; charset=utf-8"):
        payload = data if isinstance(data, bytes) else json.dumps(data, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.path == "/api/status":
            try:
                return self.reply(200, service_state())
            except (OSError, subprocess.TimeoutExpired) as error:
                return self.reply(503, {"error": str(error)})
        if self.path.startswith("/api/"):
            return self.reply(404, {"error": "找不到 API"})
        target = (WEB_ROOT / self.path.lstrip("/")).resolve()
        root = WEB_ROOT.resolve()
        if root not in target.parents and target != root:
            return self.reply(403, {"error": "Forbidden"})
        if target.is_dir():
            target = target / "index.html"
        if not target.is_file():
            target = root / "index.html"
        if not target.is_file():
            return self.reply(503, {"error": "Flutter Web 尚未部署"})
        mime = mimetypes.guess_type(target.name)[0] or "application/octet-stream"
        if target.suffix in {".html", ".js", ".css", ".json", ".svg"}:
            mime += "; charset=utf-8"
        return self.reply(200, target.read_bytes(), mime)

    def do_POST(self):
        try:
            data = self.body()
        except (ValueError, json.JSONDecodeError):
            return self.reply(400, {"error": "無效的 JSON"})
        try:
            if self.path == "/api/service":
                return self.service_action(data)
            if self.path == "/api/devices":
                return self.save_devices(data)
            return self.reply(404, {"error": "找不到 API"})
        except (ValueError, OSError, subprocess.TimeoutExpired) as error:
            return self.reply(400, {"error": str(error)})

    def service_action(self, data):
        action = data.get("action")
        allowed = {
            "start": [["systemctl", "enable", "--now", "usbip-server.service"]],
            "restart": [["systemctl", "restart", "usbip-server.service"]],
            "stop": [["systemctl", "disable", "--now", "usbip-server.service"]],
            "reload": [
                ["systemctl", "daemon-reload"],
                ["udevadm", "control", "--reload-rules"],
                ["modprobe", "-a", "usbip-core", "usbip-host"],
                ["systemctl", "restart", "usbip-server.service"],
            ],
        }
        if action not in allowed:
            raise ValueError("不支援的操作")
        for args in allowed[action]:
            result = command(args, timeout=25)
            if result.returncode:
                raise ValueError(result.stderr.strip() or "操作失敗")
        return self.reply(200, {"ok": True})

    def save_devices(self, data):
        busids = data.get("busids")
        if not isinstance(busids, list) or any(not isinstance(item, str) for item in busids):
            raise ValueError("裝置清單格式錯誤")
        current = devices()
        selected = set(busids)
        current_by_busid = {item["busid"]: item for item in current}
        if not selected.issubset(current_by_busid):
            raise ValueError("裝置清單已變更，請重新整理")
        active_identities = {item["identity"] for item in current}
        old = configured_identities()
        offline = {item for item in old if item not in active_identities}
        keep_offline = data.get("keep_offline")
        if keep_offline is None:
            keep_offline = offline
        elif not isinstance(keep_offline, list) or any(not isinstance(item, str) for item in keep_offline):
            raise ValueError("離線裝置清單格式錯誤")
        else:
            keep_offline = set(keep_offline)
            if not keep_offline.issubset(offline):
                raise ValueError("離線裝置清單已變更，請重新整理")
        identities = [item for item in old if item in keep_offline]
        identities.extend(current_by_busid[busid]["identity"] for busid in sorted(selected))
        identities = list(dict.fromkeys(item for item in identities if IDENTITY_RE.fullmatch(item)))
        CONFIG.parent.mkdir(parents=True, exist_ok=True)
        CONFIG.write_text("# vendor_id|product_id|serial_short\n" + "".join(item + "\n" for item in identities))
        CONFIG.chmod(0o600)
        warnings = []
        for item in current:
            if item["busid"] not in selected and item["bound"]:
                result = command(["usbip", "unbind", "--busid=" + item["busid"]])
                if result.returncode:
                    warnings.append(result.stderr.strip() or f'unbind 失敗：{item["busid"]}')
        for busid in sorted(selected):
            if not current_by_busid[busid]["bound"]:
                result = command(["usbip", "bind", "--busid=" + busid])
                if result.returncode:
                    warnings.append(result.stderr.strip() or f"bind 失敗：{busid}")
        return self.reply(200, {"ok": True, "warnings": warnings})


def main():
    if os.geteuid() != 0:
        raise SystemExit("Run as root via the supplied systemd service")
    address = ipaddress.ip_address(os.environ.get("USBIP_WEB_BIND", "127.0.0.1"))
    lan_networks = tuple(map(ipaddress.ip_network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))
    if not any(address in network for network in lan_networks):
        raise SystemExit("USBIP_WEB_BIND must be an RFC1918 LAN address, not a Tailscale address")
    http.server.ThreadingHTTPServer((str(address), 8787), Handler).serve_forever()


if __name__ == "__main__":
    main()
