---
name: es15-firmware
description: Detects a Miniware ES15 or ES15S screwdriver, looks up the latest official firmware, and walks through a DFU reflash. Use when an ES15/ES15S is connected, or the user asks about ES15 firmware, Sver, DFU, or flashing the screwdriver.
---

# ES15 firmware

Identify the connected Miniware screwdriver, compare installed APP firmware to the live official latest, and assist the DFU flash. Query the vendor download URLs every run. Keep firmware in `~/es15-firmware`. Source: `~/dotfiles/skills/es15-firmware`. Scripts below use that path; after install they also live at `~/.agents/skills/es15-firmware`.

## Hard rules

- Match the FAT label. ES15 and ES15S take different HEX files.
- Copy a `.hex` onto the `*_DFU` disk. The `*_APP` disk is config-only.
- Flash only after the user confirms the target version.
- Read `Sver` from the OLED for the APP version. `Hver` is hardware.

## Cycle

| Phase | Agent does | Done when |
|-------|------------|-----------|
| **A Status** | `python3 ~/dotfiles/skills/es15-firmware/scripts/status.py` | JSON has `model`, `mode`, and `latest` or a clear miss |
| **B Installed** | If `mode` is `app` or the tool is unplugged: ask the user to wake it, long-press **SET**, page to **Sver** | User reports `Sver` |
| **C Report** | Tell model, `Sver` vs latest, and whether an update exists | User has the version pair |
| **D Prepare** | After the user asks to install: `python3 ~/dotfiles/skills/es15-firmware/scripts/prepare.py --model es15\|es15s` | JSON `image` exists |
| **E Flash mode** | Ask the user to unplug, wait for a dark screen, hold **SET**, plug USB-C, keep holding until the screen shows **DFU**. Re-run `status.py`. | `mode` is `dfu` |
| **F Flash** | `python3 ~/dotfiles/skills/es15-firmware/scripts/flash.py --image <json image>` | JSON `result` is `RDY` |
| **G Verify** | Ask the user to unplug, wake with **RUN**, read **Sver** again | `Sver` matches the flashed version |

Start at the earliest incomplete phase. Re-run `status.py` instead of trusting chat memory.

Pass `--sver` to `status.py` once the user reads the OLED, so `vs_latest` can be computed.

## Model

- Label `ES15_APP` or `ES15_DFU` → **ES15**. Firmware zips: `ES15APPV*.zip`. HEX identity: `This is ES15 APP`.
- Label `ES15S_APP` or `ES15S_DFU` → **ES15S**. Firmware zips: `ES15SAPPV*.zip`. HEX identity: `This is ES15S APP`. ES15S `Sver` may carry an `S` suffix (`1.71S`).
- USB `0483:5720` appears in both APP and DFU. Trust the FAT label.
- APP disk holds `CONFIG.TXT` (settings). `Mode=…3-Safe` on ES15 means APP ≥ 1.09; confirm the exact version from OLED `Sver`.

## If status misses the tool

Load [references/troubleshoot.md](references/troubleshoot.md). For DFU entry, Linux mount, and `.ERR` retries, use [references/flash.md](references/flash.md). The short posted notice is [NOTICE.md](NOTICE.md).

## Scripts

```text
scripts/status.py    # model, APP/DFU mode, latest official zip; --sver; --latest-only; --self-check
scripts/prepare.py   # download + verify latest HEX for es15 or es15s
scripts/flash.py     # msdos DFU copy; retries .ERR without deleting it; waits for .RDY
```
