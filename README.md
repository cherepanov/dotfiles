# dotfiles

Personal configs and small system scripts.

## Layout

| Path | Description |
|------|-------------|
| `bin/` | Installers and standalone scripts. |
| `bash/` | Interactive `bashrc` (+ README; not auto-installed). |
| `mpv/` | `mpv` player config (+ README; not auto-installed). |
| `cosmic-de/` | Ubuntu COSMIC install + shortcuts import (+ README; lid/tb stay in `bin/`/`etc/`; optional TPM keyring guide). |
| `Kimax_BS-U35WF/` | OpenWrt full-backup script for Kimax BS-U35WF (+ README). |
| `xiaomi_15c/` | Redmi 15C (`dew`) HyperOS post-flash setup skill + scripts (+ README). |
| `etc/` | Templates installed under `/etc` by `bin/*` helpers. |

## Lid close → suspend (COSMIC / dock)

`logind` ignores the lid switch; **udev** runs `systemctl suspend` on lid close so **cosmic-comp**’s `handle-lid-switch` inhibitor does not block suspend with external displays.

```bash
sudo ~/dotfiles/bin/install-lid-suspend.sh
```

Files: `etc/systemd/logind.conf.d/50-lid-suspend.conf`, `etc/udev/rules.d/71-lid-suspend.rules`.

## `bin/tb-wakeup-off.sh`

Stops **Thunderbolt / USB-C hotplug** from waking the laptop during suspend (common with docks like Dell **WD22TB4** on Intel Core Ultra TB ports).

Touches ACPI wake names (`TXHC`, `TDM0/1`, `TRP*`) and PCI `power/wakeup` for `00:0d.*` and the TB bridge when present.

### Install

```bash
git clone git@github.com:cherepanov/dotfiles.git ~/dotfiles
chmod +x ~/dotfiles/bin/tb-wakeup-off.sh
chmod +x ~/dotfiles/bin/reinstall-tb-wakeup-service.sh
# if you previously used ~/tb-wakeup-off.sh with permanent mode:
sudo ~/dotfiles/bin/reinstall-tb-wakeup-service.sh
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