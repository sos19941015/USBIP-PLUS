#!/usr/bin/env bash
# USB/IP server setup and persistent auto-bind manager for Raspberry Pi OS.
# Run with: sudo bash usbip-whiptail.sh

set -Eeuo pipefail

readonly APP_NAME='USB/IP Whiptail 管理工具'
readonly INSTALL_PATH='/usr/local/sbin/usbip-whiptail'
readonly CONFIG_PATH='/etc/usbip-autobind.conf'
readonly MODULES_PATH='/etc/modules-load.d/usbip.conf'
readonly UNIT_PATH='/etc/systemd/system/usbip-server.service'
readonly AUTOBIND_UNIT_PATH='/etc/systemd/system/usbip-autobind@.service'
readonly UDEV_PATH='/etc/udev/rules.d/99-usbip-autobind.rules'

need_root() {
    if (( EUID != 0 )); then
        printf '請使用 sudo 執行：sudo bash %s\n' "$0" >&2
        exit 1
    fi
}

is_wsl() {
    grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null
}

require_native_usb_host() {
    if is_wsl; then
        whiptail --msgbox '偵測到 WSL。WSL 可測試 Whiptail 介面，但不是此工具的 USB/IP 伺服器目標；請在實體 Linux／樹莓派執行伺服器安裝。' 11 80
        return 1
    fi
}

usbip_bin() {
    command -v usbip 2>/dev/null || find /usr/lib/linux-tools -type f -name usbip -perm -111 2>/dev/null | sort -V | tail -n 1
}

usbipd_bin() {
    command -v usbipd 2>/dev/null || find /usr/lib/linux-tools -type f -name usbipd -perm -111 2>/dev/null | sort -V | tail -n 1
}

run_usbip() {
    local binary
    binary=$(usbip_bin || true)
    [[ -n $binary ]] || {
        logger -t usbip-autobind 'usbip command was not found'
        return 127
    }
    "$binary" "$@"
}

run_daemon() {
    local binary
    binary=$(usbipd_bin || true)
    [[ -n $binary ]] || exit 127
    exec "$binary"
}

prop() {
    local busid=$1 key=$2
    udevadm info --query=property --path="/sys/bus/usb/devices/$busid" 2>/dev/null \
        | awk -F= -v key="$key" '$1 == key { print substr($0, length(key) + 2); exit }'
}

device_identity() {
    local busid=$1 vendor product serial
    vendor=$(prop "$busid" ID_VENDOR_ID)
    product=$(prop "$busid" ID_MODEL_ID)
    serial=$(prop "$busid" ID_SERIAL_SHORT)
    [[ -n $vendor && -n $product ]] || return 1
    printf '%s|%s|%s\n' "$vendor" "$product" "$serial"
}

is_enabled() {
    local identity=$1
    [[ -f $CONFIG_PATH ]] && grep -Fqx -- "$identity" "$CONFIG_PATH"
}

list_busids() {
    local dir busid
    for dir in /sys/bus/usb/devices/*; do
        busid=${dir##*/}
        [[ $busid =~ ^[0-9]+-[0-9]+(\.[0-9]+)*$ ]] || continue
        [[ -r $dir/idVendor && -r $dir/idProduct ]] || continue
        printf '%s\n' "$busid"
    done
}

install_pi_dependencies() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y usbip hwdata usbutils whiptail
}

install_linux_dependencies() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y linux-tools-generic linux-cloud-tools-generic
}

install_runtime() {
    install -Dm755 "$0" "$INSTALL_PATH"

    install -Dm644 /dev/stdin "$MODULES_PATH" <<'EOF'
usbip-core
usbip-host
EOF
    install -Dm644 /dev/stdin "$UNIT_PATH" <<'EOF'
[Unit]
Description=USB/IP server daemon
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStartPre=/sbin/modprobe usbip-core
ExecStartPre=/sbin/modprobe usbip-host
ExecStart=/usr/local/sbin/usbip-whiptail --daemon
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    install -Dm644 /dev/stdin "$AUTOBIND_UNIT_PATH" <<'EOF'
[Unit]
Description=USB/IP auto-bind for %i
After=usbip-server.service
Wants=usbip-server.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/usbip-whiptail --bind %i
EOF
    install -Dm644 /dev/stdin "$UDEV_PATH" <<'EOF'
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", TAG+="systemd", ENV{SYSTEMD_WANTS}+="usbip-autobind@%k.service"
EOF
    touch "$CONFIG_PATH"
    chmod 600 "$CONFIG_PATH"
    systemctl daemon-reload
    udevadm control --reload-rules
    modprobe -a usbip-core usbip-host
    systemctl enable --now usbip-server.service
}

ensure_server_runtime() {
    require_native_usb_host || return 1
    if [[ -z $(usbip_bin || true) || -z $(usbipd_bin || true) ]]; then
        whiptail --msgbox '尚未安裝 USB/IP 伺服器套件。請先選主選單第 1 或第 2 項。' 9 68
        return 1
    fi
    install_runtime
}

bind_device() {
    local busid=$1 identity attempt
    [[ -d /sys/bus/usb/devices/$busid ]] || return 0
    identity=$(device_identity "$busid") || return 0
    is_enabled "$identity" || return 0

    # udev may run before a newly inserted device is ready for usbip-host.
    for attempt in 1 2 3 4 5; do
        run_usbip bind --busid="$busid" && return 0
        sleep 1
    done
    logger -t usbip-autobind "Unable to bind selected USB device $busid ($identity)"
    return 1
}

choose_devices() {
    local busid identity vendor product serial manufacturer model description state
    local -a args=() active_busids=() active_identities=() selected_tags=() kept=()
    local -A selected_busids=()
    local selected_file tmp_config line

    while IFS= read -r busid; do
        identity=$(device_identity "$busid") || continue
        IFS='|' read -r vendor product serial <<<"$identity"
        manufacturer=$(prop "$busid" ID_VENDOR_FROM_DATABASE)
        model=$(prop "$busid" ID_MODEL_FROM_DATABASE)
        [[ -n $manufacturer ]] || manufacturer=$(cat "/sys/bus/usb/devices/$busid/manufacturer" 2>/dev/null || true)
        [[ -n $model ]] || model=$(cat "/sys/bus/usb/devices/$busid/product" 2>/dev/null || true)
        description="$manufacturer ${model:-Unknown} ($vendor:$product)"
        if [[ -n $serial ]]; then
            description+="，序號：$serial"
        else
            description+='，無 USB 序號：同型號裝置無法區分'
        fi
        state=OFF
        is_enabled "$identity" && state=ON
        args+=("$busid" "$description" "$state")
        active_busids+=("$busid")
        active_identities+=("$identity")
    done < <(list_busids)

    if (( ${#args[@]} == 0 )); then
        whiptail --msgbox '沒有找到可選擇的 USB 裝置。請先插入裝置後再試。' 9 70
        return
    fi

    selected_file=$(mktemp)
    if ! whiptail --title "$APP_NAME" --separate-output --checklist \
        '勾選要在重插或換 USB port 後自動匯出的裝置：' 20 110 10 \
        "${args[@]}" 2>"$selected_file"; then
        rm -f "$selected_file"
        return
    fi
    mapfile -t selected_tags < <(tr -d '"' <"$selected_file")
    rm -f "$selected_file"
    for busid in "${selected_tags[@]}"; do
        selected_busids["$busid"]=1
    done

    # Keep saved devices which are not connected right now. Connected entries are
    # replaced with the current checklist choices, so unchecking disables them.
    if [[ -f $CONFIG_PATH ]]; then
        while IFS= read -r line; do
            [[ -n $line && $line != \#* ]] || continue
            if [[ " ${active_identities[*]} " != *" $line "* ]]; then
                kept+=("$line")
            fi
        done <"$CONFIG_PATH"
    fi
    for busid in "${selected_tags[@]}"; do
        identity=$(device_identity "$busid") || continue
        kept+=("$identity")
    done

    tmp_config=$(mktemp)
    {
        printf '# vendor_id|product_id|serial_short (empty serial means VID/PID-only match)\n'
        printf '%s\n' "${kept[@]}" | awk 'NF && !seen[$0]++'
    } >"$tmp_config"
    install -m600 "$tmp_config" "$CONFIG_PATH"
    rm -f "$tmp_config"

    # Apply the checklist immediately; future insertions are handled by udev.
    for busid in "${active_busids[@]}"; do
        if [[ -z ${selected_busids[$busid]+x} ]]; then
            run_usbip unbind --busid="$busid" >/dev/null 2>&1 || true
        fi
    done
    for busid in "${selected_tags[@]}"; do
        bind_device "$busid" || true
    done
    whiptail --msgbox "已儲存 ${#selected_tags[@]} 個目前連線裝置的選擇。\n\n可用 journalctl -u 'usbip-autobind@*' 查看自動綁定紀錄。" 11 76
}

show_status() {
    local status exports status_file
    status=$(systemctl is-active usbip-server.service 2>/dev/null || true)
    exports=$(run_usbip list --local 2>&1 || true)
    status_file=$(mktemp)
    printf 'usbip-server：%s\n\n%s\n' "$status" "$exports" >"$status_file"
    whiptail --title "$APP_NAME" --scrolltext --textbox "$status_file" 24 100
    rm -f "$status_file"
}

daemon_menu() {
    local action
    action=$(whiptail --title "$APP_NAME：守護程序" --menu '管理 Linux／樹莓派 USB/IP 伺服器（↑↓ 選擇，Enter 確定）：' 17 78 6 \
        '1' '啟動並設為開機自動啟動' \
        '2' '重新啟動' \
        '3' '停止並取消開機自動啟動' \
        '4' '查看狀態' \
        '0' '返回主選單' 3>&1 1>&2 2>&3) || return
    case $action in
        1) systemctl enable --now usbip-server.service; whiptail --msgbox 'USB/IP 守護程序已啟動，且會隨開機啟動。' 8 62 ;;
        2) systemctl restart usbip-server.service; whiptail --msgbox 'USB/IP 守護程序已重新啟動。' 8 50 ;;
        3) systemctl disable --now usbip-server.service; whiptail --msgbox 'USB/IP 守護程序已停止，且不會隨開機啟動。' 8 58 ;;
        4) show_status ;;
    esac
}

install_web_manager() {
    require_native_usb_host || return 0

    local default_dir project_dir lan_ip install_log
    default_dir=$(dirname -- "${BASH_SOURCE[0]}")
    if [[ ! -f $default_dir/install-pi.sh ]]; then
        default_dir=$PWD
    fi

    project_dir=$(whiptail --title "$APP_NAME" --inputbox \
        '請輸入網頁專案資料夾的路徑，內含 install-pi.sh、backend/server.py 與已建置的 build/web/。' \
        10 78 "$default_dir" 3>&1 1>&2 2>&3) || return 0
    if [[ -z $project_dir || ! -f $project_dir/install-pi.sh || ! -f $project_dir/backend/server.py || ! -f $project_dir/build/web/index.html ]]; then
        whiptail --msgbox '找不到安裝腳本、後端或已建置的網頁。請確認專案路徑，並先執行 flutter build web --release。' 10 78
        return 0
    fi

    lan_ip=$(whiptail --title "$APP_NAME" --inputbox \
        '請輸入這台主機的區網 IPv4 位址（可用 ip -4 -br addr 查詢）。網頁沒有登入驗證，請只在可信任的區網使用。' \
        10 78 '' 3>&1 1>&2 2>&3) || return 0

    install_log=$(mktemp)
    if (cd -- "$project_dir" && bash ./install-pi.sh "$lan_ip") >"$install_log" 2>&1; then
        whiptail --title "$APP_NAME" --msgbox \
            "網頁服務已啟動，且會隨開機啟動。請在同一區網開啟 http://$lan_ip:8787" 10 78
    else
        whiptail --title '網頁安裝失敗' --scrolltext --textbox "$install_log" 18 78
    fi
    rm -f -- "$install_log"
}

main() {
    need_root
    if [[ ${1:-} == --daemon ]]; then
        run_daemon
    fi
    if [[ ${1:-} == --bind ]]; then
        [[ -n ${2:-} ]] || exit 2
        bind_device "$2"
        exit $?
    fi

    command -v whiptail >/dev/null 2>&1 || {
        echo '找不到 whiptail，先安裝 whiptail。'
        apt-get update
        apt-get install -y whiptail
    }

    while true; do
        case $(whiptail --title "$APP_NAME" --menu '選擇功能（↑↓ 選擇，Enter 確定）：' 18 78 8 \
            '1' '安裝 Linux 伺服器套件與自動綁定服務' \
            '2' '安裝樹莓派伺服器套件與自動綁定服務' \
            '3' '選擇伺服器要自動 bind 的 USB 裝置' \
            '4' '管理 USB/IP 守護程序' \
            '5' '查看 USB/IP 與匯出狀態' \
            '6' '立即重新載入伺服器規則與服務' \
            '7' '安裝網頁管理介面（選用）' \
            '0' '離開' 3>&1 1>&2 2>&3) in
            1) require_native_usb_host && install_linux_dependencies && install_runtime && whiptail --msgbox 'Linux 伺服器套件與服務安裝完成。' 8 56 ;;
            2) require_native_usb_host && install_pi_dependencies && install_runtime && whiptail --msgbox '樹莓派伺服器套件與服務安裝完成。' 8 58 ;;
            3) ensure_server_runtime && choose_devices ;;
            4) ensure_server_runtime && daemon_menu ;;
            5) show_status ;;
            6) ensure_server_runtime && systemctl daemon-reload && udevadm control --reload-rules && modprobe -a usbip-core usbip-host && systemctl restart usbip-server.service && whiptail --msgbox '規則與服務已重新載入。' 8 50 ;;
            7) install_web_manager ;;
            0|'') exit 0 ;;
        esac
    done
}

main "$@"
