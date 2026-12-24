---
name: pinecil-firmware
description: Detects a Pinecil, reads installed IronOS, looks up the latest GitHub release, and walks through a V1 or V2 flash. Use when a Pinecil or smart soldering iron is connected, or the user asks about Pinecil firmware, IronOS version, firmware updates, or flashing the iron.
---

# Pinecil firmware

Check installed IronOS, compare it to the live GitHub latest, and assist the flash. Query GitHub every run. Keep firmware and tools in `~/pinecil-firmware`. Source: `~/dotfiles/skills/pinecil-firmware` (symlink into `~/.agents/skills` via `make -C ~/dotfiles/skills link-pinecil-firmware`).

## Hard rules

- Power the iron from **USB-C only**. The DC barrel jack stays unplugged for the whole update.
- Flash only after the user confirms the target tag.
- Pinecil V2 takes `Pinecilv2_*.bin` via Blisp. Pinecil V1 takes `Pinecil_*.dfu` via `dfu-util`.
- Recommend the latest **stable** tag. Offer a pre-release only if the user asks.

## Cycle

| Phase | Agent does | Done when |
|-------|------------|-----------|
| **A Status** | `python3 ~/.agents/skills/pinecil-firmware/scripts/status.py` | JSON has `releases.latest_stable` and either `installed` or a clear miss reason |
| **B Report** | Tell installed vs latest stable, model, and whether an update exists | User has the version pair |
| **C Prepare** | After the user asks to install: `python3 ~/.agents/skills/pinecil-firmware/scripts/prepare.py --model v1\|v2` | JSON `image` exists; V2 also has `blisp` |
| **D Flash mode** | Ask the user to hold `-`, plug USB-C, keep holding ~10–15 s until the screen is black. Re-run `status.py`. | V2: `usb.v2_flash_usb`; V1: `usb.v1_dfu` |
| **E Flash** | Run the `flash` command from prepare JSON | Flasher reports success |
| **F Verify** | Unplug, power normally, re-run `status.py`. If BLE is off, ask the user to hold `-` ~2 s and read the screen | Installed tag matches the flashed tag |

Start at the earliest incomplete phase. Re-run `status.py` instead of trusting chat memory.

## Model

- BLE name `Pinecil-…` or UUID `9eae1000-9d0d-48c5-aa55-33e27f9bc533` → **V2**
- DFU `28e9:0189` → **V1**
- Normal IronOS does **not** enumerate as USB data. Failed USB descriptors in normal mode are expected.
- If BLE is silent, ask the user to hold `-` for the on-screen version, and to confirm V1 (blue grip) vs V2 (green grip).

## If status misses the iron

Load [references/troubleshoot.md](references/troubleshoot.md). For flash commands and file names, use [references/flash.md](references/flash.md).

## Scripts

```text
scripts/status.py    # installed + latest; --self-check; --latest-only; --address MAC
scripts/prepare.py   # download firmware + flasher for v1 or v2
```
