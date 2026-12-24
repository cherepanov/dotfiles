# Troubleshooting

## Status cannot see the iron

- Normal IronOS firmware does not present a USB serial or mass-storage device. Use BLE on V2, or ask the user to hold `-` and read the screen.
- V2 BLE off: Settings → BLE → On, then reboot the iron. v2.23+ ships with BLE off.
- Charge-only cable: power LED/screen can work while data never enumerates.
- `status.py` BLE miss with a V1 is expected. Identify V1 by blue grip / `28e9:0189` in flash mode.

## Flash mode never appears

- Hold `-` **before** plugging USB-C into the iron.
- Keep holding 10–15 seconds after plug-in.
- Flip the cable, try another port, skip hubs, try a USB-C to USB-A cable.
- USB-C to USB-C can fail on some hosts because V2 exposes extra USB3 pins; a USB2 path often works.
- Screen must be black. A lit IronOS screen means the iron booted normally.

## Flasher errors

- V2 `Device not found`: confirm `lsusb` / `/dev/ttyACM*`, then pass `-p /dev/ttyACM0`.
- Permission denied on ttyACM: `sudo`, or add the user to `dialout` and replug.
- V1 `More than one DFU capable USB device`: `dfu-util -l`, then `-d 28e9:0189 -a 0`.
- Timeout / protocol errors: shorter shielded cable; USB2 path; avoid Apple charge cables on some PCs.

## After a bad flash

The Pinecil bootloader lives in ROM. Re-enter flash mode and flash a known-good stable image. A black screen after a wrong file is recoverable by flashing again.

## Safety

USB-C **or** the DC barrel jack, never both. Dual power during a PC flash can damage the computer and the iron.
