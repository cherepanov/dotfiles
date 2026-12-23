# feat: make overlay OSD visibility configurable

Repo: [pop-os/cosmic-osd](https://github.com/pop-os/cosmic-osd)
Branch: [`cherepanov/cosmic-osd:configurable-osd`](https://github.com/cherepanov/cosmic-osd/tree/configurable-osd)
Base: `master` at `c8d86ac`
Companion: [cosmic-settings Desktop → On-screen display](https://github.com/cherepanov/cosmic-settings/tree/configurable-osd)

Addresses https://github.com/pop-os/cosmic-epoch/issues/3853

## Summary

`cosmic-osd` shows a pill for every keyboard-layout change, and for volume, brightness, and the other overlay events. There is no config key to hide one of those pills. People who switch layouts a lot asked for a way to turn the layout OSD off and keep volume and brightness.

This PR adds one `com.system76.CosmicOsd` bool per overlay, plus a master `show_overlays` key. A missing key keeps today's behavior and shows the pill. `false` on an overlay key hides that overlay. `show_overlays=false` hides every overlay pill and leaves the per-overlay keys as stored. Identify-display numbers, the polkit dialog, and the logout, restart, shutdown, firmware, and headphone confirms stay on.

The Settings UI for these keys is a separate PR against `cosmic-settings`. Until that lands, the keys can be written by hand.

## Shared key list

`cosmic-osd` and `cosmic-settings` are separate crates. This PR does not add a shared config crate. The contract between them is the key names in the table below.

Inside this repo, `Params` is the event list. `Params::visibility_key()` is the only map from a pill to a key, and the match is exhaustive, so a new `Params` variant fails to compile until it gets a key or an explicit always-on mapping. `DisplayBrightness` and `DisplayBrightnessExact` share `show_brightness_osd`.

Settings keeps its own `Overlay` list and the same key strings. Labels stay in Settings. A missing key still means shown, so a new overlay that lands here before the Settings page grows a toggle stays visible. Each repo's tests catch a forgotten key inside that repo. They do not catch a Settings page that omitted a key this daemon already reads. A later shared crate could own the enum and the key names if that drift becomes a problem.

## Config

Namespace `com.system76.CosmicOsd`, version 1. Each key is one RON bool:

```text
${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/<key>
```

| Key | Overlay |
|-----|---------|
| `show_overlays` | Master switch for every overlay pill below |
| `show_keyboard_layout_osd` | Keyboard layout name |
| `show_volume_osd` | Speaker volume / mute |
| `show_source_volume_osd` | Microphone volume / mute |
| `show_brightness_osd` | Display brightness, both coarse and exact forms |
| `show_keyboard_brightness_osd` | Keyboard backlight |
| `show_airplane_mode_osd` | Airplane mode |
| `show_touchpad_osd` | Touchpad toggle |
| `show_display_toggle_osd` | Display-mode toggle |

A missing key, or `true`, shows the overlay. `false` hides it. A present file that is not a RON bool hides that overlay and logs the bad key. If the config object itself cannot be opened, the overlay stays shown and the error is logged. The next event of that kind re-reads the file, so the daemon can keep running.

A pill is shown when `show_overlays` allows overlays and that pill's own key allows it. Missing `show_overlays` is the same as `true`. Turning the master off does not rewrite the per-overlay files.

To hide only the layout pill:

```bash
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1"
printf 'false\n' > "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/show_keyboard_layout_osd"
```

To hide every overlay pill and leave identify numbers, polkit, and the confirm dialogs:

```bash
printf 'false\n' > "${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/show_overlays"
```

## What this change does

`src/config.rs` gets `overlay_enabled(key)`. It is true only when both `show_overlays` and that overlay key allow the pill. A missing key stays shown. A present key that is not a RON bool hides that overlay.

`Params::visibility_key()` maps each overlay to its key. `DisplayNumber` has no key, so identify numbers stay shown. `Params::enabled()` is true when there is no key, and otherwise follows `overlay_enabled`.

`App::create_indicator` returns right away when `params.enabled()` is false. A hidden overlay leaves a pill that is already on screen alone.

`Msg::Display` used to build the display-toggle surface itself and skip `create_indicator`. It now goes through `create_indicator`, so that pill uses the same visibility check and the same replace path as the other overlays.

These surfaces stay on:

- identify-display numbers
- polkit dialog
- log out, restart, shut down, restart to firmware
- headphone / headset device-type confirm

Hiding `show_volume_osd` hides the speaker pill. The volume-change sound still plays. `show_overlays=false` does the same for every overlay pill.

## Tests

`cargo test` on this branch:

- `config::tests::missing_key_defaults_to_shown`
- `config::tests::show_overlays_false_hides_every_overlay_key`
- `config::tests::false_hides_only_that_key`
- `config::tests::invalid_key_hides_that_overlay`
- `components::osd_indicator::tests::visibility_keys_cover_toggleable_osds`

The last test fails to compile if a new `Params` variant is added without a visibility key or an explicit always-on mapping.

## Related issues and earlier work

| Link | Relation |
|------|----------|
| [cosmic-epoch#3853](https://github.com/pop-os/cosmic-epoch/issues/3853) | Open request for an option to disable the keyboard-layout OSD and keep volume and brightness. This PR is the `cosmic-osd` half. The issue asks for a setting. The Settings page is the companion PR. |
| [cosmic-osd#146](https://github.com/pop-os/cosmic-osd/issues/146) | Closed request for a layout-switch OSD. That OSD later landed. |
| [cosmic-osd#220](https://github.com/pop-os/cosmic-osd/pull/220) | Merged layout-change OSD from `aee6ee9`. The pill is unconditional today. |
| [cosmic-osd#226](https://github.com/pop-os/cosmic-osd/pull/226) | Earlier PR that added only `show_keyboard_layout_osd`. Closed because LLM-generated changes were no longer accepted. |
| [cosmic-settings#2191](https://github.com/pop-os/cosmic-settings/pull/2191) | Closed companion of #226. It put a single layout toggle on Keyboard → Input Sources. mmstick asked for UX approval before deciding the feature was necessary. |
| [cosmic-osd#252](https://github.com/pop-os/cosmic-osd/issues/252) | Layout OSD covers text while typing. Asked for a shorter or configurable timeout, and for a way to disable the layout OSD. Closed as a duplicate of cosmic-settings#1708, which is about the layout-switch hotkey. The reporter said that close was a mistake. This PR covers the disable half. |
| [cosmic-osd#181](https://github.com/pop-os/cosmic-osd/issues/181) | Open request for OSD placement that leaves subtitles readable. These keys can hide the volume and brightness pills. Placement stays where it is. |
| [cosmic-osd#22](https://github.com/pop-os/cosmic-osd/issues/22) | Open request to show OSDs only for media keys or hotkeys, since Settings and applets already give feedback. Per-overlay keys are a different control. |
| [cosmic-osd#202](https://github.com/pop-os/cosmic-osd/issues/202) | Open complaint about the volume-change pop sound. That sound is unchanged. |
| [cosmic-epoch#3899](https://github.com/pop-os/cosmic-epoch/issues/3899) | Open report that layout switching broke after the layout OSD landed, and that the pill covers the input field. This PR can hide the pill. Layout switching itself is unchanged. |
| [cosmic-settings#1708](https://github.com/pop-os/cosmic-settings/issues/1708) | Open request to configure the layout-switch hotkey. Separate from the OSD. |
| [cosmic-applets#462](https://github.com/pop-os/cosmic-applets/issues/462) | A comment on #3853 suggested putting layout-OSD controls on the Input Sources applet. That issue itself is a general applet-settings request. The companion Settings PR puts the toggles on a Desktop page. |

## Left alone

The shared 3 second OSD timer, OSD placement, the volume-change sound, and the always-on surfaces listed above. `cosmic-osd` keeps running when overlays are hidden. The Settings page in the companion PR has no timeout or placement control either.

## Branch note

The remote branch still points at `a8fe4f1`, which has the per-overlay keys only. The master `show_overlays` key is in the local working tree until that change is committed and pushed.

## Companion Settings PR

`cosmic-settings` needs its own change to write these keys from **Desktop → On-screen display**. The two PRs share key names only. Neither crate depends on the other, and this change does not introduce a shared crate for the overlay list.
