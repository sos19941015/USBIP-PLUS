# USBIP-PLUS

在一般 Linux 主機或樹莓派上分享 USB 裝置。可用 Whiptail 終端機選單管理，樹莓派也可以依本指南加裝區網網頁介面。

| 你的情況 | 該怎麼做 |
| --- | --- |
| 已有 Whiptail 選單，只想用終端機管理 | 選 `5` 查看 USB/IP 服務狀態。服務已在執行就可以繼續使用，無需執行 `install-pi.sh`。 |
| 第一次在一般 Linux 主機安裝 USB/IP | 選 `1` 安裝 Linux 伺服器套件與自動綁定服務。此選項使用 Ubuntu 的通用核心工具套件。 |
| 第一次在樹莓派安裝 USB/IP | 選 `2` 安裝樹莓派伺服器套件與自動綁定服務。 |
| 想讓指定 USB 裝置在開機後自動分享 | 先插上裝置，再用選項 `3` 勾選並儲存。下次開機或重新插入時會自動綁定並匯出。 |
| 想用 Windows 連線 | 在 Windows 安裝 [usbip-win2](https://github.com/vadimgrn/usbip-win2)，再依下方步驟連接已匯出的 USB 裝置。 |
| 想新增網頁管理 | 先完成 USB/IP 安裝並建置網頁，再選 Whiptail 選項 `7`。也可以直接執行 `install-pi.sh`。 |
| 已能從同一區網開啟並操作管理頁面 | 沿用現有網址即可，無需重裝。 |

## 1. 安裝與使用 Whiptail 選單

如果主機已安裝 Whiptail 管理腳本，可直接開啟：

```sh
sudo /usr/local/sbin/usbip-whiptail
```

第一次安裝時，在要分享 USB 裝置的 Linux 主機或樹莓派上下載專案並執行腳本：

```sh
git clone https://github.com/sos19941015/USBIP-PLUS.git
cd USBIP-PLUS
sudo bash usbip-whiptail.sh
```

1. 依作業系統選擇安裝方式。
   - **一般 Linux 主機（Ubuntu 通用核心）** 選 `1`。腳本使用 `apt-get` 安裝 `linux-tools-generic` 和 `linux-cloud-tools-generic`。其他 Linux 發行版需依各自的套件與核心環境準備 `usbip`、`usbipd` 和所需核心模組，不能直接套用這個套件安裝流程。
   - **樹莓派（Raspberry Pi OS）** 選 `2`。腳本使用 `apt-get` 安裝 `usbip`、`hwdata`、`usbutils` 和 `whiptail`。
2. 插入要分享的 USB 裝置，選 `3`，用空白鍵勾選裝置並確認。儲存後會嘗試立即綁定，之後插入符合規則的裝置也會自動綁定。
3. 選 `5` 查看 USB/IP 服務與匯出狀態。

兩種安裝方式都會透過 systemd 立即啟動 `usbip-server.service`，並設定每次開機自動啟動。裝置插入時，由 udev 觸發自動綁定。Whiptail 選單需要手動開啟。WSL 可用來看選單，伺服器安裝需要在原生 Linux 環境執行。

### USB 裝置開機自動掛載（伺服器端綁定與匯出）

在 Linux 主機或樹莓派上插入 USB 裝置，進入選項 `3`，用空白鍵勾選並確認。選擇會儲存在 `/etc/usbip-autobind.conf`。下次開機偵測到已插著的裝置，或開機後重新插入時，udev 會觸發 systemd 服務，依已儲存的規則執行 `usbip bind`。完成後，客戶端即可透過 USB/IP 連接該裝置。客戶端的 `usbip attach` 與磁碟檔案系統的掛載由客戶端另外處理。

可讓裝置保持插著，等主機下次重開機後執行以下指令，檢查可供遠端連接的裝置與本次開機的自動綁定紀錄。也可以從 Whiptail 選項 `5` 查看匯出狀態。

```sh
usbip list --remote=127.0.0.1
sudo journalctl -b -u 'usbip-autobind@*'
```

## 2. 在 Windows 連接 USB 裝置

Windows 客戶端推薦使用 [usbip-win2](https://github.com/vadimgrn/usbip-win2)。先在 Linux 主機或樹莓派用選項 `3` 分享裝置，再從與伺服器同一區網的 Windows 電腦操作。

1. 到 [usbip-win2 Releases](https://github.com/vadimgrn/usbip-win2/releases) 下載符合 Windows 架構的官方簽署版安裝程式。依上游建議先建立系統還原點，安裝時 USB 集線器可能會短暫重啟。
2. 安裝完成後開啟 PowerShell，用下列指令列出伺服器已匯出的裝置。將範例 IP 換成 USB/IP 伺服器的區網 IP。

   ```powershell
   usbip.exe list -r 192.168.123.248
   ```

3. 找到裝置的 Bus ID，將下列範例的 `3-2` 換成你的 Bus ID 再連接。成功後，Windows 會偵測到這個 USB 裝置，指令會回報連接埠編號。

   ```powershell
   usbip.exe attach -r 192.168.123.248 -b 3-2
   ```

4. 要中斷連線時，用 `attach` 回報的連接埠編號。下例中的 `1` 是 Windows 客戶端的連接埠編號。

   ```powershell
   usbip.exe detach -p 1
   ```

這組指令直接連到 USB/IP 伺服器。只需要連接 USB 裝置的話，可略過網頁管理介面的安裝。

## 3. 在樹莓派加裝網頁管理介面（選用）

1. 先確認樹莓派已完成上面的 USB/IP 安裝。
2. 在裝有 Flutter 的電腦上，從含有 `pubspec.yaml` 的 `USBIP-PLUS` 專案根目錄建置網頁：

   ```sh
   flutter pub get
   flutter build web --release
   ```

3. 如果在另一台電腦建置，把下列檔案與目錄複製到樹莓派的同一個資料夾，保留相對路徑。如果在樹莓派建置，留在專案根目錄即可。

   ```text
   usbip-whiptail.sh   （用新版 Whiptail 選單安裝時需要）
   install-pi.sh
   backend/server.py
   build/web/          （整個資料夾）
   ```

4. 在樹莓派進入含有 `install-pi.sh` 的資料夾。執行 `sudo bash usbip-whiptail.sh`，選 `7`「安裝網頁管理介面（選用）」，再輸入專案路徑及樹莓派的區網 IPv4 位址。可先用 `ip -4 -br addr` 查詢位址。如果原本已裝好 USB/IP，直接從下載的新版腳本開選單即可。

   也可以在同一個資料夾直接執行安裝指令，將範例 IP 換成樹莓派的實際位址：

   ```sh
   sudo bash install-pi.sh 192.168.123.248
   ```

5. 在同一區網用瀏覽器開啟 `http://192.168.123.248:8787`，網址中的 IP 也要換成安裝時指定的位址。

安裝器會把網頁檔案放到 `/opt/usbip-web-manager/`，並設定 `usbip-web-manager.service` 立即啟動、每次開機自動啟動。開機後背景服務會自動提供網頁，瀏覽器要手動開啟。

## 確認開機自動啟動與目前狀態

在 USB/IP 主機執行：

```sh
systemctl is-enabled usbip-server.service usbip-web-manager.service
systemctl is-active usbip-server.service usbip-web-manager.service
```

兩個指令都依序顯示 USB/IP 服務與網頁服務的結果。`enabled` 表示隨開機啟動，`active` 表示目前正在執行。若只安裝了 Whiptail 與 USB/IP，查詢網頁服務時會顯示找不到或未執行。

網頁只監聽安裝時指定的樹莓派區網位址，使用 HTTP 且沒有登入驗證。能連到該位址和連接埠的人都可以查看裝置及控制 USB/IP 服務。請只在可信任的區網使用，避免在路由器對外轉發 `8787`。可在路由器保留樹莓派的 DHCP 位址，避免重開機後網址失效。

## 網頁功能與 API

網頁會列出接在這台樹莓派上的 USB 裝置及儲存的離線規則。可依裝置名稱、Bus ID、VID/PID 或序號搜尋。重新整理會再次掃描這台樹莓派的裝置。

- `GET /api/status` 查詢服務狀態、已綁定的裝置、目前連線的裝置及離線規則。
- `POST /api/devices` 更新選取的裝置以及要保留的離線規則。
- `POST /api/service` 支援 `start`、`restart`、`stop` 和 `reload`。

## 致謝與參考資料

本頁的安裝步驟依本專案的 `usbip-whiptail.sh` 與 `install-pi.sh` 整理。`usbip-whiptail.sh` 收錄的是樹莓派上的部署版本，其更早的來源目前未能確認。

感謝下列工具及文件的維護者：

- [vadimgrn/usbip-win2](https://github.com/vadimgrn/usbip-win2) 提供本專案推薦的 Windows 客戶端與連線說明。其 [Ubuntu／Raspberry Pi 伺服器教學](https://github.com/vadimgrn/usbip-win2#set-up-usbip-server-on-ubuntu-linux) 也列出與本專案相符的 USB/IP 基礎套件和模組設定，可作為伺服器安裝的參考。
- [Linux 核心 USB/IP 工具文件](https://github.com/torvalds/linux/blob/master/tools/usb/usbip/README) 說明 `usbipd`、裝置綁定與遠端連接。
- [systemctl 手冊](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) 與 [systemd.device 手冊](https://www.freedesktop.org/software/systemd/man/latest/systemd.device.html) 說明服務開機啟動，以及透過 udev 的 `SYSTEMD_WANTS` 在裝置插入時啟動服務。
- [Debian 的 Whiptail 手冊](https://manpages.debian.org/testing/whiptail/whiptail.1.en.html) 說明終端機選單與核取清單。
- [Flutter Web 官方部署文件](https://docs.flutter.dev/deployment/web) 說明如何建置網頁與 `build/web/` 輸出位置。
