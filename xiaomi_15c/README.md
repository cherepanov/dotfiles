# Redmi 15C (`dew`) post-flash setup

Repeatable host checks, debloat, and F-Droid installs after a HyperOS reinstall.  
Agent skill: [SKILL.md](SKILL.md).

## Quick start

```bash
cd ~/dotfiles/xiaomi_15c
./scripts/check-host.sh
# phone: USB debugging + authorize PC
./scripts/check-device.sh
./scripts/setup.sh                 # or: debloat / install separately
./scripts/check-device.sh --desired
```

Dry run debloat only:

```bash
./scripts/debloat.sh --dry-run
```

## Scripts

| Script | Role |
|--------|------|
| `scripts/check-host.sh` | adb / curl / sha256sum (+ optional fastboot, aapt) |
| `scripts/check-device.sh` | ADB up, model `25078RA3EY`, codename `dew`; `--desired` checks app list |
| `scripts/debloat.sh` | uninstall `lists/debloat.txt`, disable `lists/disable.txt`, honor `keep.txt` |
| `scripts/install-fdroid-apks.sh` | fetch+verify+install from `lists/fdroid-apks.tsv` |
| `scripts/snapshot-apps.sh` | rewrite `lists/packages-*.txt` from the phone |
| `scripts/setup.sh` | A→F orchestrator |

## App lists

- **Desired (keep/install):** `lists/desired-user-apps.txt`
- **Debloat:** `lists/debloat.txt` + `lists/disable.txt`
- **Never remove:** `lists/keep.txt` (includes Госключ / T-Bank / Yandex Key)
- **Session snapshot:** `lists/snapshot-after-debloat.md`

Cached APKs live under `apk/` (gitignored); re-download via `install-fdroid-apks.sh --download-only`.

## Caveats

- HyperOS often needs **Install via USB** or manual tap of APKs in Downloads.
- `com.miui.weather2` uninstall fails with `-1000` → disable.
- Simple Launcher F-Droid build is archived (5.1.1); Fossify Clock is maintained.
- This package does **not** flash stock firmware; flash with Mi Flash / fastboot yourself, then run setup.
