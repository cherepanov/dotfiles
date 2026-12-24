# cosmic-de

COSMIC desktop customs not covered by `bin/` lid-suspend / tb-wakeup. Not installed automatically — review, then copy or run.

## Layout

| Path | Purpose |
|------|---------|
| `install.sh` | Ubuntu: add hepp3n PPA, install `cosmic-session`, set `cosmic-greeter`, run shortcut import + KDE Connect Flatpak |
| `import-gnome-shortcuts.sh` | GNOME/Ubuntu keybindings → COSMIC `custom` RON; also Caps Lock layout switch via `CosmicComp` `xkb_config` |
| `install-kdeconnect.sh` | User Flatpak: COSMIC remote + `io.github.hepp3n.kdeconnect` ([upstream](https://github.com/cosmic-ext-orbit/kdeconnect)) |
| `shortcuts/custom` | Snapshot of live COSMIC custom shortcuts after import + tweaks |
| `intel-lpmd-cosmic.md` | Notes only (not installed by `install.sh`) |
| `tpm-keyring-setup.sh` | Optional. Signed kernel + Secure Boot, then [tpm-keyring-unlock](https://github.com/dmitriitimoshenko/tpm-keyring-unlock) for fingerprint → login keyring |
| `tpm-keyring-reseal.sh` | After Secure Boot / PCR 7 drift: probe unseal, then re-seal (see `tpm-keyring-unlock.md`) |
| `tpm-keyring-unlock.md` | Guide for those scripts (not installed by `install.sh`) |
| `osd/osd.sh` | Build and install a patched `cosmic-osd` to `~/.local/bin` |
| `osd/Makefile` | Patch, debug-test, and release-install a patched `cosmic-osd` |
| `osd/patches/` | Diffs applied on `c8d86ac` (current `cosmic-osd` master; installed PPA is still `3d8f746`) |
| `osd/config/show_keyboard_layout_osd` | User cosmic-config value that turns the layout-switch OSD off |
| `AGENTS.md` | Agent rules for patch edits: compile-check, no new warnings, review gate |
| `osd/EVENTS.md` | Every `cosmic-osd` overlay, dialog, CLI command, and visibility key |
| `settings/Makefile` | Patch, test, and release-install a patched `cosmic-settings` |
| `settings/patches/` | Diffs applied on `33991c1` (`epoch-1.12.0`, matches the installed PPA build) |

## Install on Ubuntu (like this machine)

```bash
~/dotfiles/cosmic-de/install.sh
# keep gdm3 / current DM:
~/dotfiles/cosmic-de/install.sh --keep-gdm
# also Disable overlapping stock COSMIC Super+… bindings during import:
~/dotfiles/cosmic-de/install.sh --disable-old-keys
# skip Cosmic KDE Connect Flatpak:
~/dotfiles/cosmic-de/install.sh --skip-kdeconnect
```

Does: `ppa:hepp3n/cosmic-epoch` → `apt install cosmic-session` (with recommends) → enable `cosmic-greeter` as display manager → `import-gnome-shortcuts.sh` as your user → `install-kdeconnect.sh`.

Does **not** install lid-suspend, tb-wakeup, intel-lpmd, or TPM keyring unlock.

## Cosmic KDE Connect only

```bash
~/dotfiles/cosmic-de/install-kdeconnect.sh
# if UFW is on but you manage firewall yourself:
~/dotfiles/cosmic-de/install-kdeconnect.sh --skip-firewall
# if COSMIC Flatpak remote pull fails (checksum errors), build from git:
~/dotfiles/cosmic-de/install-kdeconnect.sh --from-source
```

Then: **COSMIC Settings → Desktop → Panel → Configure Panel Applets → add KDE Connect**. Conflicts with distro `kdeconnect` (same ports); the script removes that package if installed. Flatpak is preferred; source fallback needs `libxkbcommon-dev`, `libdbus-1-dev`, and a recent rustc (≥1.93).

## Patched cosmic-osd

`osd/osd.sh install` clones pop-os/cosmic-osd into `/tmp/cosmic-osd-build`, checks out `c8d86ac` (override with `COSMIC_OSD_REV`), applies every `osd/patches/*.patch`, runs the unit tests, builds, and installs the binary to `~/.local/bin/cosmic-osd`. Session PATH finds that override before `/usr/bin/cosmic-osd`. If `show_keyboard_layout_osd` is missing, install also copies the published `false` key. Review the patches, then run it yourself. `osd/osd.sh revert` removes the `~/.local/bin` override. The Makefile keeps its clone in `${XDG_CACHE_HOME:-$HOME/.cache}/cosmic-de/osd`.

```bash
~/dotfiles/cosmic-de/osd/osd.sh install
~/dotfiles/cosmic-de/osd/osd.sh revert
```

Manual test without installing:

```bash
cd ~/dotfiles/cosmic-de/osd
make prepare && make build
make run          # terminal 1
make prompt       # terminal 2
make restore
```

Release install of the patched binary:

```bash
cd ~/dotfiles/cosmic-de/osd
make install
```

`make install` writes `~/.local/bin/cosmic-osd`. `make install` and `make restore` stop `cosmic-osd`. `cosmic-session` starts the binary from PATH. If the session has already hit its restart cap, log out and back in. `~/.local/bin` must stay ahead of `/usr/bin` on PATH; `~/.profile` already does that on this machine.

| Patch | Why |
|-------|-----|
| `fingerprint-polkit.patch` | Polkit dialog shows PAM finger prompts and match failures, and hides the password field until `pam_fprintd` finishes. The finger slot is at least as tall as the password field and grows when the finger message is taller. A failed password conversation keeps the password field until the next finger prompt. Upstream stores those strings and never draws them, so the dialog looks password-only. |
| `osd-visibility.patch` | Each overlay reads a bool under `com.system76.CosmicOsd` `v1`. A watch keeps those keys in memory. If the watch is down, the next overlay event re-reads the file. Missing keys stay shown. A present key that is not a RON bool hides that OSD. `show_overlays=false` hides every overlay pill and leaves the per-overlay keys as stored. |

Install copies `osd/config/show_keyboard_layout_osd` when that user key is absent. To turn the layout OSD back on, or to flip another popup:

```bash
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1"
printf 'true\n' > "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/show_keyboard_layout_osd"
```

The file is one RON bool. `false` hides that popup; delete the file or write `true` to show it again. The watch picks up the edit. If the watch is down, the next popup of that kind re-reads the file.

To hide every overlay pill at once, without stopping `cosmic-osd`:

```bash
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1"
printf 'false\n' > "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/show_overlays"
```

Identify-display numbers, polkit, and the power and headphone dialogs stay on. Per-overlay keys stay as stored, so writing `true` to `show_overlays` restores the previous mix.

Full event list, including dialogs that stay on and the checklist for a new event: [`osd/EVENTS.md`](osd/EVENTS.md).

## Patched cosmic-settings

`settings/Makefile` clones pop-os/cosmic-settings at `33991c1` (override with `COSMIC_SETTINGS_REV`) into `${XDG_CACHE_HOME:-$HOME/.cache}/cosmic-de/settings`, applies `settings/patches/*.patch`, runs the on-screen-display tests, and installs the binary to `~/.local/bin/cosmic-settings`. Review the patch, then install it yourself. Build packages match `debian/control`, including `libdav1d-dev`. The Makefile calls cargo directly.

```bash
sudo apt-get install -y git build-essential pkg-config clang lld \
  libdav1d-dev libinput-dev libudev-dev libwayland-dev libxkbcommon-dev
cd ~/dotfiles/cosmic-de/settings
make prepare && make test
make install
```

After install, **COSMIC Settings → Desktop → On-screen display** writes the same `com.system76.CosmicOsd` keys that patched `cosmic-osd` reads. **Show overlays** writes `show_overlays` and hides every overlay pill when off. Missing keys stay on. Dialogs listed in `osd/EVENTS.md` stay always-on. `make restore` stops Settings; open it again from the session so PATH picks `~/.local/bin/cosmic-settings`.

| Patch | Why |
|-------|-----|
| `osd-visibility-settings.patch` | Adds Desktop → On-screen display: a master **Show overlays** toggler and one toggler per overlay key. |

To drop the override:

```bash
rm -f ~/.local/bin/cosmic-settings
```

The old `dpkg-divert` install is commented out in the Makefiles and `osd/osd.sh`. If a machine still has those diversions:

```bash
sudo rm -f /usr/bin/cosmic-osd /usr/bin/cosmic-settings
sudo dpkg-divert --remove --rename --divert /usr/bin/cosmic-osd.ppa /usr/bin/cosmic-osd
sudo dpkg-divert --remove --rename --divert /usr/bin/cosmic-settings.ppa /usr/bin/cosmic-settings
```

## Optional: TPM login-keyring unlock

Fingerprint login on COSMIC leaves the GNOME keyring locked, because the finger never supplies the keyring password. `tpm-keyring-setup.sh` switches GRUB to a signed kernel, walks Secure Boot on, then runs upstream `install.sh`. Skip it when the disk is encrypted.

```bash
~/dotfiles/cosmic-de/tpm-keyring-setup.sh
```

Re-run after each reboot until it launches the installer. On `Let the reader try 3 times…?` type `n`, or fingerprint leaves `common-auth` and the greeter falls back to a password. The lock screen stays on the finger for 5 tries and 30 seconds each; the commands are in `tpm-keyring-unlock.md`.

If fingerprint login works but the **keyring password** returns after a Secure Boot / MOK / UEFI dbx change, PCR 7 drifted — re-seal. A fwupd dbx install marked Failed with `expected … and got (null)` can still have updated firmware; details are in `tpm-keyring-unlock.md`. This machine’s checkout is `~/opt/tpm-keyring-unlock`:

```bash
TPM_KEYRING_REPO="$HOME/opt/tpm-keyring-unlock" ~/dotfiles/cosmic-de/tpm-keyring-reseal.sh
```

## Already elsewhere in this repo

| Path | Role |
|------|------|
| `bin/install-lid-suspend.sh` + `etc/…/50-lid-suspend.conf` | Suspend (+ lock) on lid close via logind |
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
5. **KDE Connect** Flatpak needs the panel applet added manually once; `sshfs` is required for Browse Device.
6. **`intel-lpmd`** is optional system package docs only — no installer here.
7. **TPM keyring unlock** needs Secure Boot and a signed kernel. Answering yes to the upstream "3 times" prompt removes fingerprint from `common-auth`. A later UEFI dbx update moves PCR 7 and brings the keyring prompt back. See `tpm-keyring-unlock.md`.
8. **cosmic-switch-less** (Alt+Tab overlay) lives under `~/opt/cosmic-switch-less-*` + `~/.local/bin`; third-party binary, not vendored.
9. **Patched cosmic-osd** pins `c8d86ac`. **Patched cosmic-settings** pins `33991c1`. Both install to `~/.local/bin`. The installed PPA `cosmic-osd` is still `3d8f746`; the local override is built from current master so the fingerprint patch keeps the later polkit fixes. A later upstream bump needs the matching patches rebased; the new-event checklist is in `osd/EVENTS.md`. osd install writes `show_keyboard_layout_osd=false` only when that key is missing.

## Dropped vs home

| Home path | Action |
|-----------|--------|
| `~/cm_sh.sh` | Published as `import-gnome-shortcuts.sh` |
| `~/intel-lpmd-cosmic.md` | Copied |
| `~/tpm-keyring-setup.sh` | Published as `tpm-keyring-setup.sh` (home path is a symlink) |
| `~/.config/cosmic/.../Shortcuts/v1/custom` | Snapshot under `shortcuts/custom` |
| `~/opt/cosmic-switch-less-*` | Documented only (large upstream binary) |
