# feat(desktop): add on-screen display toggles

Repo: [pop-os/cosmic-settings](https://github.com/pop-os/cosmic-settings)
Branch: [`cherepanov/cosmic-settings:configurable-osd`](https://github.com/cherepanov/cosmic-settings/tree/configurable-osd)
Base: `master` at `fd13326`
Companion: [cosmic-osd overlay visibility keys](https://github.com/cherepanov/cosmic-osd/tree/configurable-osd)

Addresses https://github.com/pop-os/cosmic-epoch/issues/3853

## Summary

[cosmic-epoch#3853](https://github.com/pop-os/cosmic-epoch/issues/3853) asks for a setting that turns off the keyboard-layout OSD and leaves volume and brightness. COSMIC Settings has no page for those popups today.

This PR adds **Desktop → On-screen display**, after Wallpaper and Appearance, and before Panel and Dock. The page writes the same `com.system76.CosmicOsd` keys that the companion `cosmic-osd` PR reads, including the master `show_overlays` key. A missing key stays on, which matches current `cosmic-osd` behavior.

Stock `cosmic-osd` ignores these files. The page needs the companion `cosmic-osd` change.

## Shared key list

`cosmic-settings` and `cosmic-osd` are separate crates. This PR does not add a shared config crate. The contract between them is the key names in the table below.

This page owns `Overlay`, `Overlay::ALL`, and the Fluent labels. `cosmic-osd` owns `Params` and maps each pill to the same key strings. The two lists are kept in step by hand. A missing key still means shown, so an overlay that lands in `cosmic-osd` before this page grows a toggle stays visible. The tests here catch a forgotten key, label, or search string inside this page. They do not read `cosmic-osd`, so a toggle omitted here will not fail this crate's tests. A later shared crate could own the enum and the key names if that drift becomes a problem.

## UI

One section. **Show overlays** is first and writes `show_overlays`. The eight overlay togglers follow:

| Label | Key |
|-------|-----|
| Show overlays | `show_overlays` |
| Keyboard layout | `show_keyboard_layout_osd` |
| Speaker volume | `show_volume_osd` |
| Microphone volume | `show_source_volume_osd` |
| Display brightness | `show_brightness_osd` |
| Keyboard backlight | `show_keyboard_brightness_osd` |
| Airplane mode | `show_airplane_mode_osd` |
| Touchpad | `show_touchpad_osd` |
| Display toggle | `show_display_toggle_osd` |

Turning **Show overlays** off writes `false` to `show_overlays` and leaves the eight overlay keys as stored. Turning it back on restores the previous mix. The overlay togglers stay editable while the master is off, so the stored mix can still be changed.

Identify-display numbers, polkit, and the logout, restart, shutdown, firmware, and headphone dialogs have no toggle. Those surfaces stay on in `cosmic-osd`.

English strings are in `i18n/en/cosmic_settings.ftl`. Other languages can follow through Weblate. The toggler labels are also section search descriptions, so Settings search can find them.

## Config behavior

Same files `cosmic-osd` reads, namespace `com.system76.CosmicOsd`, version 1:

```text
${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1/<key>
```

A missing key leaves the toggler on. `true` is on, `false` is off. A present file that is not a RON bool shows as off, same rule as `cosmic-osd`.

Toggling writes the bool, then reloads every key from disk. If the write fails, the reload keeps the previous on-screen state. `on_enter` reloads too. While the page is open, a config watch reloads the togglers after an external key change.

## Code

The new page is `cosmic-settings/src/pages/desktop/on_screen_display.rs`. The Desktop subpage list inserts it after Appearance. `pages::Message::OnScreenDisplay` and the app match arm send toggles to the page.

`Overlay::ALL` is the one list of overlays. Key, label, and named slab description all come from that list. The page watches `com.system76.CosmicOsd` while it is open, so a key edited by hand reloads the togglers.

## Tests

`cargo test -p cosmic-settings on_screen_display` on this branch:

- `overlay_keys_cover_toggleable_osds`
- `missing_key_defaults_to_shown`
- `master_toggle_writes_show_overlays_and_keeps_overlay_keys`
- `false_and_invalid_hide`
- `toggle_writes_key_and_reloads`
- `failed_write_keeps_previous_shown`
- `reload_picks_up_an_external_key_change`
- `overlay_labels_are_searchable`

## Related issues and earlier work

| Link | Relation |
|------|----------|
| [cosmic-epoch#3853](https://github.com/pop-os/cosmic-epoch/issues/3853) | Open request for a layout-OSD setting. This PR is the Settings half. The issue example was a single "Show keyboard layout change OSD" checkbox. This page also covers the other overlay pills, since each one is the same kind of popup. |
| [cosmic-settings#2191](https://github.com/pop-os/cosmic-settings/pull/2191) | Earlier PR that added only the layout toggle, on Keyboard → Input Sources. mmstick said the change needed UX approval. Closed because LLM-generated changes were no longer accepted. |
| [cosmic-osd#226](https://github.com/pop-os/cosmic-osd/pull/226) | Closed companion of #2191. It taught `cosmic-osd` to read `show_keyboard_layout_osd`. |
| [cosmic-osd#220](https://github.com/pop-os/cosmic-osd/pull/220) | Merged layout OSD that #3853 wants to make optional. |
| [cosmic-osd#252](https://github.com/pop-os/cosmic-osd/issues/252) | Layout OSD covers typed text. Asked for disable and/or a configurable timeout. Closed as a duplicate of #1708. This page provides the disable control once the companion `cosmic-osd` PR is installed. |
| [cosmic-osd#181](https://github.com/pop-os/cosmic-osd/issues/181) | OSD covers subtitles. These toggles can hide a pill. Placement stays where it is. |
| [cosmic-osd#22](https://github.com/pop-os/cosmic-osd/issues/22) | Show OSDs only for media keys. Different proposal. |
| [cosmic-epoch#3899](https://github.com/pop-os/cosmic-epoch/issues/3899) | Layout OSD covers the input field, plus a layout-switch bug. This page can hide the layout pill. Switching itself is unchanged. |
| [cosmic-settings#1708](https://github.com/pop-os/cosmic-settings/issues/1708) | Layout-switch hotkey setting. Separate page, separate problem. |
| [cosmic-settings#1017](https://github.com/pop-os/cosmic-settings/issues/1017) | Toggle for system sounds. Volume OSD visibility is separate from the volume-change sound. |
| [cosmic-applets#462](https://github.com/pop-os/cosmic-applets/issues/462) | Mentioned on #3853 as a possible home for layout-OSD controls. This PR uses Desktop in Settings instead. |

mmstick's note on #2191 still applies. Desktop placement, the master switch, and the eight overlay togglers are a UX choice, and they need review.

## Branch note

The remote branch still points at `45a250e`, one commit on `fd13326`, with the eight overlay togglers only. The master **Show overlays** toggler is in the local working tree until that change is committed and pushed.

Current `pop-os/cosmic-settings` `master` is two commits ahead of `fd13326`: `61ed68e` (`fix(appearance): custom accent preservation`) and `9589c08` (`fix(startup_apps): view became empty after adding app`). `cosmic-settings/src/app.rs` changed in that range, so the branch should be rebased before the PR is opened.

## Left alone

OSD drawing stays in `cosmic-osd`. Timeout, size, and position stay as they are. Identify numbers, polkit, and the power and headphone dialogs get no toggles. The only new translation is English.

## Companion cosmic-osd PR

The Settings page only writes config. `cosmic-osd` has to read those keys and skip the matching overlay. Until that companion change is installed, flipping a toggler has no visible effect. The two PRs share key names only. Neither crate depends on the other, and this change does not introduce a shared crate for the overlay list.
