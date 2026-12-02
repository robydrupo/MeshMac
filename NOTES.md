# Dev notes: test radio & tooling

Complements CLAUDE.md; only facts not already stated there.

## Test radio
- Board: Heltec V4.3 OLED, ESP32-S3 (QFN56, rev v0.2), 16 MB flash, 2 MB embedded PSRAM.
- Firmware: MeshCore Companion BLE v1.18.0 (companion radio protocol 14).
- Correct build: `heltec_v4_companion_radio_ble-<ver>-merged.bin` (plain `heltec_v4`).
  The `r8` variants expect 8 MB PSRAM and boot-loop this chip.
- The advertised Bluetooth name follows the node name (`MeshCore-<name>`); a fresh node uses the first
  bytes of its public key as its name.
- The Heltec V4 has a low-noise amplifier in front of the radio chip (about +18 dB) that the firmware does
  not subtract: its reported noise floor and RSSI read about 18 dB high (the app corrects for it).

## BLE behaviour observed
- While a client (e.g. the iPhone app) is connected, the node stops advertising,
  so it won't show up in scans.
- CoreBluetooth cannot start pairing programmatically. macOS shows the PIN dialog
  on the first write to an encrypted characteristic. If nobody answers it, writes
  time out (the Python client gave up after 10 s): don't mistake that for a protocol failure.

## Reference client (to cross-check the Swift implementation)
Python `meshcore-cli` (v1.6.12 tested) connects over BLE and works:

    python3 -m venv .venv && .venv/bin/pip install meshcore-cli
    .venv/bin/meshcli -a MeshCore-<name> infos ver

## Reflashing
    pip install esptool
    esptool -p /dev/cu.usbmodem* erase-flash
    esptool -p /dev/cu.usbmodem* write-flash 0x0 heltec_v4_companion_radio_ble-<ver>-merged.bin

- Releases: https://github.com/meshcore-dev/MeshCore/releases (tag `companion-v<ver>`).
- USB serial is for flashing only; the BLE firmware prints nothing over USB.
- After a full erase, the first boot shows "Loading..." for a while (storage format): normal.
