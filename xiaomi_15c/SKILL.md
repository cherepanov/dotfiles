---
name: xiaomi-15c-postflash-setup
description: >-
  Post-flash HyperOS setup for Redmi 15C (dew / 25078RA3EY): check host tools,
  ADB identity, debloat ads/RU carrier junk, install Simple Launcher + Fossify
  Clock from F-Droid, snapshot packages. Use when reinstalling Redmi 15C
  firmware, repeating dew debloat, or restoring the known app set under
  dotfiles/xiaomi_15c.
---

# Redmi 15C post-flash setup

Device: **Redmi 15C** · model `25078RA3EY` · codename **`dew`** · ROM family HyperOS RU (`dew_ru`).  
Root of this package: `dotfiles/xiaomi_15c` (scripts + lists).

**Hard rules:** do not flash/unlock unless the user asks; never remove packages in `lists/keep.txt` (esp. `ru.gosuslugi.goskey`); prefer `pm uninstall -k --user 0` (reversible); on `Failure [-1000]` disable instead.

## Cycle (run in order)

| Phase | Agent does | Done when |
|-------|------------|-----------|
| **A Host** | `scripts/check-host.sh` | `RESULT: host looks ready` |
| **B Device** | USB debugging on; `scripts/check-device.sh` | model/device match `25078RA3EY` / `dew` |
| **C Ads** | Remind user of MSA revoke + ad toggles + **Install via USB** | User confirms or skips |
| **D Debloat** | `scripts/debloat.sh` (or `--dry-run` first) | `RESULT: debloat OK` |
| **E F-Droid** | `scripts/install-fdroid-apks.sh` | packages present, or APKs in Downloads if restricted |
| **F Verify** | `scripts/snapshot-apps.sh` + `check-device.sh --desired` | desired apps OK; lists refreshed |

Orchestrator: `scripts/setup.sh` (same order).

## Lists (source of truth)

| File | Purpose |
|------|---------|
| `lists/debloat.txt` | Remove for user 0 |
| `lists/disable.txt` | Disable when uninstall blocked |
| `lists/keep.txt` | Never touch |
| `lists/desired-user-apps.txt` | Must be present after setup |
| `lists/fdroid-apks.tsv` | F-Droid APK URL + sha256 |
| `lists/snapshot-after-debloat.md` | Human snapshot from first session |
| `lists/packages-*.txt` | Machine snapshots (`snapshot-apps.sh`) |

Edit the list files when the desired set changes; do not hardcode packages in the skill.

## Manual HyperOS ads (C)

1. Settings → **Authorization & revocation** → revoke **msa**
2. Privacy → **Ad services** → off personalized ads
3. Security / Themes / Downloads / File Manager → off recommendations / show ads
4. **Private DNS** (blocks Xiaomi ad CDN: `ad.xiaomi.com`, `ssp.ad.xiaomi.com`, …):  
   Settings → Connection & sharing → Private DNS → **Private DNS provider hostname** → `dns.adguard-dns.com`  
   (ADB cannot set this on HyperOS without `WRITE_SECURE_SETTINGS`.)
5. Developer options → **Install via USB** (Xiaomi blocks `adb install` without this)

Leftover in-app ads after MSA removal usually come from Themes / Security / File Manager SDKs — DNS block + their in-app toggles matter more than more package deletes.

## Restore a removed package

```bash
adb shell cmd package install-existing PACKAGE
```

## Agent behaviour

1. Start at earliest incomplete phase; re-run check scripts instead of trusting chat history.
2. Print each script’s `RESULT:` line before moving on.
3. If install exits 2 (`USER_RESTRICTED`), tell user to enable Install via USB or tap the APK under Downloads, then re-run E.
4. After a successful full run, refresh snapshots with `snapshot-apps.sh`.

## Optional skill discovery

Symlink for agents (human does this after review):

```bash
ln -sfn "${HOME}/dotfiles/xiaomi_15c" "${HOME}/.agents/skills/xiaomi-15c-postflash-setup"
```
