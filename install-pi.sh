#!/usr/bin/env bash
set -Eeuo pipefail

if (( EUID != 0 )); then
    echo "Run with sudo: sudo bash $0 LAN_IP" >&2
    exit 1
fi

lan_ip=${1:-}
if [[ ! $lan_ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    echo "Usage: sudo bash $0 LAN_IP (example: 192.168.123.248)" >&2
    exit 2
fi
ip -o -4 addr show | awk '{split($4,a,"/"); print a[1]}' | grep -Fxq "$lan_ip" || {
    echo "The address is not currently assigned to this Pi. Check LAN_IP first." >&2
    exit 1
}
[[ -x /usr/local/sbin/usbip-whiptail ]] || {
    echo "Install the existing USB/IP server first." >&2
    exit 1
}
[[ -f /etc/usbip-autobind.conf ]] || {
    echo "The USB/IP auto-bind config is missing; run the existing setup first." >&2
    exit 1
}
[[ -d build/web ]] || {
    echo "Build Flutter Web first: flutter build web --release" >&2
    exit 1
}

install -d -m755 /opt/usbip-web-manager/backend /opt/usbip-web-manager/web
install -m755 backend/server.py /opt/usbip-web-manager/backend/server.py
cp -a build/web/. /opt/usbip-web-manager/web/
printf 'USBIP_WEB_BIND=%s\nUSBIP_WEB_ROOT=/opt/usbip-web-manager/web\n' \
    "$lan_ip" > /etc/usbip-web-manager.env
chmod 600 /etc/usbip-web-manager.env
cat > /etc/systemd/system/usbip-web-manager.service <<'EOF'
[Unit]
Description=LAN-only USB/IP web manager
After=network-online.target usbip-server.service
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/usbip-web-manager.env
ExecStart=/usr/bin/python3 /opt/usbip-web-manager/backend/server.py
Restart=on-failure
RestartSec=3
User=root
Group=root
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=/etc/usbip-autobind.conf

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now usbip-web-manager.service
echo "Installed. LAN URL: http://$lan_ip:8787"
echo "Authentication is disabled; keep this service on a trusted LAN only."
