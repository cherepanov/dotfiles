# dotfiles

Personal configs and small system scripts.

## Layout

| Path | Description |
|------|-------------|
| `bin/` | Standalone scripts you can run or symlink into `~/bin`. |

## `bin/tb-wakeup-off.sh`

Stops **Thunderbolt / USB-C hotplug** from waking the laptop during suspend (common with docks like Dell **WD22TB4** on Intel Core Ultra TB ports).

Touches ACPI wake names (`TXHC`, `TDM0/1`, `TRP*`) and PCI `power/wakeup` for `00:0d.*` and the TB bridge when present.

### Install

```bash
git clone git@github.com:cherepanov/dotfiles.git ~/dotfiles
chmod +x ~/dotfiles/bin/tb-wakeup-off.sh
# optional convenience link:
ln -sf ~/dotfiles/bin/tb-wakeup-off.sh ~/tb-wakeup-off.sh
```

### Usage

```bash
~/dotfiles/bin/tb-wakeup-off.sh status      # no sudo
~/dotfiles/bin/tb-wakeup-off.sh temporal    # until reboot
~/dotfiles/bin/tb-wakeup-off.sh permanent   # systemd oneshot on boot
~/dotfiles/bin/tb-wakeup-off.sh uninstall   # remove unit + restore wake settings
```

`permanent` writes `tb-wakeup-off.service` with `ExecStart` pointing at **the path of the script when you run it**. Keep the clone at a fixed location, or re-run `permanent` after moving the repo.

### Notes

- Needs **sudo** for `temporal`, `permanent`, and `uninstall`.
- Try `temporal` before `permanent`; disabling TB wake may also stop wake-from-dock keyboard/mouse depending on firmware.
- State for restore is stored in `/var/lib/tb-wakeup-off`.