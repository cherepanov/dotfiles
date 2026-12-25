# Troubleshooting

## Status cannot see the screwdriver

- Charge-only cable: the tool can power while USB never enumerates.
- APP mode label is `ES15_APP` or `ES15S_APP`. DFU label is `ES15_DFU` or `ES15S_DFU`.
- USB ID `0483:5720` is shared by APP and DFU. If `lsusb` shows the ID but `lsblk` has no matching label, wait a second and re-run `status.py`.

## Installed version unknown

USB APP mode exposes settings in `CONFIG.TXT`. Ask the user to unplug, wake with **RUN**, long-press **SET**, and page to the version screen. Read **Sver**. Use **Sver** for update decisions; **Hver** is hardware.

## DFU never appears

- Hold **SET** before plugging USB-C, and keep holding until the OLED shows **DFU**.
- If the disk returns as `*_APP`, unplug and retry.
- Try the other cable orientation, a USB2 path, or a USB-C data cable. Skip hubs when enumeration is flaky.

## Flash ends in `.ERR`

- Confirm the HEX matches the label (`ES15_*` vs `ES15S_*`). A mismatch can also show **App Not Match** after reboot.
- On Linux, mount as `msdos`. Desktop `vfat` automount often produces `.ERR`.
- Copy the HEX again without deleting `.ERR`. Several copies can be required.
- Miniware documents Windows as the most reliable host. If Linux keeps returning `.ERR`, flash from Windows 10/11 with File Explorer.

## After a bad flash

Re-enter DFU and flash a known-good HEX for the same model. Keep the matching previous HEX from `prepare.py --version` if a rollback is needed. ES15 `1.09` recovery image is `ES15APPV109.zip`; ES15S recovery uses the matching `ES15SAPPV*.zip`.
