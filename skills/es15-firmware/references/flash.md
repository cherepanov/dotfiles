# Flash

Work in `~/es15-firmware`. Confirm the FAT label is `ES15_DFU` or `ES15S_DFU` before writing. Script paths below assume the skill source at `~/dotfiles/skills/es15-firmware`.

## Enter DFU

1. Unplug USB-C. Wait until the screen is dark.
2. Hold **SET** (the button beside the USB-C port).
3. Plug USB-C, keep holding until the OLED shows **DFU** (for example `DFU3.52B`).
4. Re-run `status.py`. Label must be `*_DFU`. If the disk is `*_APP`, the tool booted normally; retry DFU entry.

If SET alone does not enter DFU: keep holding SET, plug in, then tap **RUN**. Prefer a direct USB port and a data cable.

## Linux copy

`flash.py` mounts the DFU disk as `msdos` (via `pkexec` when needed), copies an 8.3 uppercase HEX name, unmounts, and waits.

Miniware DFU often renames the first copy to `.ERR`. Leave that `.ERR` file on the disk and copy the same HEX again. `.RDY` is success.

```bash
python3 ~/dotfiles/skills/es15-firmware/scripts/prepare.py --model es15
python3 ~/dotfiles/skills/es15-firmware/scripts/flash.py --image <prepare JSON image>
```

Use `--model es15s` and the ES15S image when the label is `ES15S_*`. Destination names are `ES15APP.HEX` and `ES15SAPP.HEX`.

Manual fallback if the script cannot mount:

```bash
# replace /dev/sdX with the DFU disk from status.py
# replace IMAGE with the HEX path from prepare JSON
udisksctl unmount -b /dev/sdX
pkexec mount -t msdos -o uid=$(id -u),gid=$(id -g) /dev/sdX /tmp/es15-dfu
cp IMAGE /tmp/es15-dfu/ES15APP.HEX   # ES15S: ES15SAPP.HEX
sync
pkexec umount /tmp/es15-dfu
```

Remount and read the extension. If it is `.ERR`, copy the HEX again and leave `.ERR` in place.

## After flash

Unplug, press **RUN**, long-press **SET**, confirm **Sver**. Then the tool can be plugged in normally (`*_APP` + `CONFIG.TXT`).
