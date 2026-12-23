# cosmic-osd events

`cosmic-osd` is the COSMIC session process for overlay pills, confirm dialogs, and the polkit prompt. This inventory matches pop-os/cosmic-osd `c8d86ac` plus the patches in `osd/patches/`. The installed PPA build is still `3d8f746`.

The process is started by `cosmic-session`. CLI subcommands talk to the already running instance.

## Visibility keys

Patched `cosmic-osd` reads bools from:

```text
${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/<key>
```

Each file is one RON bool. A missing key stays shown. `false` hides that overlay. A present file that is not a RON bool hides that overlay and logs an error. A watch keeps the keys in memory. If the watch is down, or a key has not been read yet, the next event of that kind re-reads the file.

`show_overlays` is the master switch for every overlay pill. Missing or `true` keeps the per-overlay keys in charge. `false` hides every pill that has a `show_*_osd` key. The per-overlay files stay as stored, so turning the master back on restores the previous mix. Leave `cosmic-osd` running. That process also draws identify numbers, polkit, and the confirm dialogs.

Patched COSMIC Settings shows these keys under **Desktop → On-screen display**. That page is in `settings/patches/osd-visibility-settings.patch`. **Show overlays** is the first toggler and writes `show_overlays`.

## Overlay pills

These are the transient bottom-of-screen indicators. Patched `cosmic-osd` gates each one in `create_indicator`. A pill is shown when `show_overlays` allows it and that pill's own key allows it.

| Event | What appears | Typical trigger | First sample | Config key |
|-------|----------------|-----------------|--------------|------------|
| Keyboard layout | Keyboard icon + layout name | Layout group change (`Super+Space`, Caps, Input Sources applet) | Ignored; OSD starts on the next change | `show_keyboard_layout_osd` |
| Speaker volume | Volume icon, percent, bar | Sink volume or mute change | Ignored | `show_volume_osd` |
| Mic volume | Mic icon, percent, bar | Source volume or mute change | Ignored | `show_source_volume_osd` |
| Display brightness | Brightness icon, percent, bar | Brightness up/down, or Settings slider | Ignored | `show_brightness_osd` |
| Keyboard backlight | Keyboard brightness icon, percent, bar | Keyboard brightness change | Ignored | `show_keyboard_brightness_osd` |
| Airplane mode | Airplane on/off icon | Airplane mode toggle | Ignored | `show_airplane_mode_osd` |
| Touchpad | Touchpad on/off icon | `cosmic-osd touchpad` (stock shortcut / Settings) | Always shown on toggle | `show_touchpad_osd` |
| Display toggle | Laptop or external-display icon | `cosmic-osd display` (stock `DisplayToggle` shortcut) | Always shown after the mode switch | `show_display_toggle_osd` |

Display brightness uses two internal forms: coarse panels (`max <= 20`) show 5% steps, finer panels show the exact percent. Both use `show_brightness_osd`.

Speaker volume also plays `audio-volume-change` through PipeWire, throttled to 125 ms. Hiding `show_volume_osd` or `show_overlays` leaves that sound in place. The sound setting is separate (`com.system76.CosmicAudio` in later COSMIC; stock 1.12 always plays it).

A disabled overlay does not replace a pill that is already on screen.

## Always-on surfaces

These stay visible even when `show_overlays` is `false` or every overlay key is `false`.

| Event | What appears | Typical trigger | CLI |
|-------|----------------|-----------------|-----|
| Identify displays | Number on each output, top of screen | `cosmic-osd identify-displays`, or a display disconnect | `identify-displays` |
| Dismiss identify numbers | Clears those numbers | `cosmic-osd dismiss-display-identifiers` | `dismiss-display-identifiers` |
| Log out | Confirm dialog, 60 s countdown | Power menu / `LogOut` shortcut | `log-out` |
| Restart | Confirm dialog, 60 s countdown | Power menu | `restart` |
| Shut down | Confirm dialog, 60 s countdown, Restart button | Power menu / `PowerOff` shortcut | `shutdown` |
| Restart to firmware | Confirm dialog, 60 s countdown | Firmware setup action | `enter-bios` |
| Headphones / headset | Device-type confirm dialog | Audio daemon when a jack needs a profile choice | `confirm-headphones --device <id>` |
| Polkit | Password / fingerprint dialog | Any polkit request in the session | none; session polkit agent |

Identify numbers use a separate surface per display. A disconnect re-runs identify unless the numbers were already dismissed.

Power and headphone dialogs share one confirm surface. A second request replaces the first. Confirm runs the action; Cancel closes the dialog. The countdown fires the action at zero.

Patched polkit shows the PAM finger prompt and match errors. That dialog is documented by `fingerprint-polkit.patch`.

## CLI map

| Command | Surface |
|---------|---------|
| `cosmic-osd` | Start the session daemon |
| `cosmic-osd display` | Display-toggle pill |
| `cosmic-osd touchpad` | Touchpad pill, after writing `input_touchpad_override` |
| `cosmic-osd identify-displays` | Identify numbers |
| `cosmic-osd dismiss-display-identifiers` | Dismiss identify numbers |
| `cosmic-osd log-out` | Log-out confirm |
| `cosmic-osd restart` | Restart confirm |
| `cosmic-osd shutdown` | Shut-down confirm |
| `cosmic-osd enter-bios` | Firmware confirm |
| `cosmic-osd confirm-headphones --device <id>` | Headphones confirm |

Brightness, volume, layout, airplane, and keyboard backlight have no CLI. They arrive from settings-daemon, audio, Wayland keyboard layout, rfkill, and UPower.

## Not drawn by cosmic-osd

Desktop notifications, the panel Input Sources label, the audio applet, and the on-screen keyboard are other processes. `cosmic-notifications` owns app notifications and Do Not Disturb.

## When a new event appears

Pin `cosmic-osd` to the commit the patches were rebased onto, and pin `cosmic-settings` to the commit that matches the installed PPA. Rebase `osd/patches/` and `settings/patches/`. The osd `Params::visibility_key` match and the Settings `Overlay` matches fail to compile if a case is missing.

Then classify the surface:

1. **Overlay pill.** Give it a `show_*_osd` key. In osd, map the new `Params` variant, or reuse a key when two variants are the same event (coarse and exact brightness share `show_brightness_osd`). Route the pill through `create_indicator`. `Params::enabled()` already ANDs that key with `show_overlays`. Extend `visibility_keys_cover_toggleable_osds`. In Settings, add an `Overlay` variant, key, label, `ALL` entry, named slab description, English ftl string, and extend `overlay_keys_cover_toggleable_osds`. Add a row to the overlay table above.
2. **Dialog, identify numbers, or polkit.** Leave it always-on. Add a row to the always-on table. Do not add a Settings toggle.

Run `make test` in `osd/` and `settings/`, then rebuild and reinstall both binaries. A missing key still means shown, so an overlay that lands before its Settings toggle stays visible.

If upstream Settings later grows its own OSD page, drop the Settings patch.
