# cosmic-de

COSMIC desktop customs not covered by `bin/` lid-suspend / tb-wakeup. Not installed automatically — review, then copy or run.

## Layout

| Path | Purpose |
|------|---------|
| `install.sh` | Ubuntu: add hepp3n PPA, install `cosmic-session`, set `cosmic-greeter`, run shortcut import |
| `import-gnome-shortcuts.sh` | GNOME/Ubuntu keybindings → COSMIC `custom` RON; also Caps Lock layout switch via `CosmicComp` `xkb_config` |
| `shortcuts/custom` | Snapshot of live COSMIC custom shortcuts after import + tweaks |
| `intel-lpmd-cosmic.md` | Notes only (not installed by `install.sh`) |

## Install on Ubuntu (like this machine)

```bash
~/dotfiles/cosmic-de/install.sh
# keep gdm3 / current DM:
~/dotfiles/cosmic-de/install.sh --keep-gdm
# also Disable overlapping stock COSMIC Super+… bindings during import:
~/dotfiles/cosmic-de/install.sh --disable-old-keys
```

Does: `ppa:hepp3n/cosmic-epoch` → `apt install cosmic-session` (with recommends) → enable `cosmic-greeter` as display manager → `import-gnome-shortcuts.sh` as your user.

Does **not** install lid-suspend, tb-wakeup, or intel-lpmd.

## Already elsewhere in this repo

| Path | Role |
|------|------|
| `bin/install-lid-suspend.sh` + `etc/…/50-lid-suspend.conf` + `71-lid-suspend.rules` | Always suspend on lid close (bypass cosmic-comp inhibitor) |
| `bin/tb-wakeup-off.sh` + `bin/reinstall-tb-wakeup-service.sh` | Disable Thunderbolt dock wake during suspend |

## Import GNOME shortcuts only

```bash
# overwrites COSMIC custom (backs up to custom.bak.<timestamp>)
~/dotfiles/cosmic-de/import-gnome-shortcuts.sh
# optional: also Disable overlapping stock COSMIC Super+… bindings
~/dotfiles/cosmic-de/import-gnome-shortcuts.sh --disable-old-keys
```

Then re-login (or restart cosmic-settings / session) so COSMIC reloads shortcuts and XKB.

Also writes `~/.config/cosmic/com.system76.CosmicComp/v1/xkb_config` with `grp:caps_toggle` (Caps Lock switches layouts). Layouts come from GNOME `input-sources` when ≥2 are set; otherwise defaults to `us,ru`.

Restore published snapshot without re-import:

```bash
mkdir -p ~/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1
cp -a ~/dotfiles/cosmic-de/shortcuts/custom \
  ~/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom
```

## Caveats

1. **Import needs `dconf`** and existing GNOME `custom-keybindings` under `/org/gnome/settings-daemon/plugins/media-keys/`.
2. **Built-in GNOME media-keys** (not only customs) are mapped via a fixed Ubuntu-ish block (Ctrl+Alt+T → `cosmic-term`, Super+L lock, Super+arrows, etc.), not a full schema dump.
3. **`shortcuts/custom`** may contain absolute paths (e.g. flameshot under `${HOME}/opt/...`); adjust after install.
4. **Caps Lock** becomes layout toggle (`grp:caps_toggle`); it is no longer Caps Lock. Cosmic Settings may overwrite `xkb_config` if you change Input Devices later.
5. **`intel-lpmd`** is optional system package docs only — no installer here.
6. **cosmic-switch-less** (Alt+Tab overlay) lives under `~/opt/cosmic-switch-less-*` + `~/.local/bin`; third-party binary, not vendored.

## Dropped vs home

| Home path | Action |
|-----------|--------|
| `~/cm_sh.sh` | Published as `import-gnome-shortcuts.sh` |
| `~/intel-lpmd-cosmic.md` | Copied |
| `~/.config/cosmic/.../Shortcuts/v1/custom` | Snapshot under `shortcuts/custom` |
| `~/opt/cosmic-switch-less-*` | Documented only (large upstream binary) |
