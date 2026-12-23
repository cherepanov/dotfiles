# AGENTS.md

Patched `cosmic-osd` and `cosmic-settings` for this machine. Pins, install, and the overlay list live in `README.md` and `osd/EVENTS.md`.

## Check every change

After editing a patch or a working tree under `${XDG_CACHE_HOME:-$HOME/.cache}/cosmic-de/`:

1. Regenerate the matching patch from the tree that was edited.
   - `osd/patches/fingerprint-polkit.patch`: `src/components/polkit_dialog.rs`
   - `osd/patches/osd-visibility.patch`: `src/components/app.rs`, `src/components/osd_indicator.rs`, `src/config.rs`
   - `settings/patches/osd-visibility-settings.patch`: the Settings page, module list, and English strings
2. Compile the non-test binary and run that package's tests:
   - `make -C osd build`
   - `make -C settings build`
3. Keep the previous warning set. A new compiler warning, a failed test, or a patch that does not apply is an unfinished change. `cargo test` compiles `#[cfg(test)]` code, so a helper used only by tests can still warn in `cargo build`.

`make prepare` resets the cache checkout and reapplies `patches/`. Write the patch before `prepare`.

Done when the touched package builds and tests with no new warnings, and the published patch matches the tree that was checked.

## Review gate

Leave the tree dirty. Commit, push, open a pull request, or install to `~/.local/bin` only when asked.

When a fix has more than one reasonable behavior, show the options and wait for a choice before editing.

## Working copies

Cache checkouts and build output stay under `${XDG_CACHE_HOME:-$HOME/.cache}/cosmic-de/`. The published files in this directory are the patches, READMEs, and config samples.

Format only the files the change touches. The crates pin their own `rust-toolchain.toml`.

## OSD visibility

Use `osd/EVENTS.md` when a new `cosmic-osd` event appears. `cosmic-osd` and Settings share key names only. A missing key stays shown. Identify numbers, polkit, and the confirm dialogs stay always on.
