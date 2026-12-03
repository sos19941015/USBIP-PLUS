# USBIP-PLUS

Flutter Web UI and a small Python API for the existing USB/IP server setup.
The API only binds to the selected Raspberry Pi LAN address; it does not bind
to `tailscale0` or `0.0.0.0`.

## Set up USB/IP on the Raspberry Pi

Copy `usbip-whiptail.sh` to the Pi and run `sudo bash usbip-whiptail.sh`.
Select the Raspberry Pi installation option (2) to enable `usbip-server.service`
at boot. Use option 3 to select USB devices for automatic binding when plugged in.
Automatic startup and binding use systemd and udev.

## Build on a machine with Flutter

```sh
cd usbip-web-manager
flutter pub get
flutter build web --release
```

Copy `install-pi.sh`, `backend/server.py`, and `build/web/` to a directory on the
Pi, keeping those relative paths. From that directory, run the installer with the
Pi's LAN address. It installs the web files under `/opt/usbip-web-manager/` and
enables `usbip-web-manager.service` at boot:

```sh
sudo bash install-pi.sh 192.168.123.248
```

Reserve that address in the router's DHCP settings. Do not create a router port
forward for this service. The web UI is plain HTTP and is intended only for a
trusted home LAN.

The installer disables login. Anyone who can reach the Pi's selected LAN IP and
port can view USB devices and control USB/IP services. It runs the API as root
because USB/IP and systemd management require privileges; the API exposes only
fixed operations and never accepts shell commands from the browser.

Open `http://192.168.123.248:8787` from a device on the same LAN. Do not forward
this port from the internet or use an untrusted Wi-Fi network.

The device list reads USB devices attached to this Pi. Search filters the
currently connected devices and saved offline rules by name, bus ID, VID/PID,
or serial; the refresh button scans the Pi again. This does not discover other
USB/IP servers on the network.

## API

- `GET /api/status` returns service state, bound exports, connected USB devices,
  and saved offline identities.
- `POST /api/devices` updates connected selections and the offline identities
  to keep.
- `POST /api/service` supports `start`, `restart`, `stop`, and `reload`.

The API has no authentication and must only be reachable on a trusted LAN.
