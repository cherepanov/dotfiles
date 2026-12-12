# AGENTS.md — Kimax BS-U35WF

Board `kimax,u35wf` (OpenWrt / ramips mt7620). Host-side tools live here; nothing auto-installs — human reviews then runs.

## Before OpenWrt work

1. **Load** `SKILL.md` (and `FIRMWARE.md` as needed) before flash, recover, measure, or debug.
2. **Update** in the same session: field facts → `FIRMWARE.md`; workflow changes → `SKILL.md`. Keep package `ALGORITHM.md` / README in sync when install or backup behaviour changes.

## Layout (agent map)

| Path | Role |
|------|------|
| `SKILL.md` / `FIRMWARE.md` | Flash / recover / verify skill + living field notes |
| `backup/` | Wipe-restore archive (`backup.sh` + `ALGORITHM.md` + `tests/`) |
| `infra_replica/` | LAN sync/watchdog/NFS ground install (`install.sh`, `setup-wh-host.sh` for backup@wh2, on-device bins, `common.sh`) |
| `postinstall/` | 25.12+/SNAPSHOT bring-up after stock flash |
| `tests/run.sh` | Both characterization suites |
| `tests-backup` → `backup/tests` | Backup suite entry |
| `tests-infra_replica` → `infra_replica/tests` | infra_replica suite entry |

Package READMEs and `*/ALGORITHM.md` are the behaviour baselines — update them when intentional behaviour changes.

## Hard rules learned here

- **Never** leave a custom script at `/usr/bin/sync`. Always busybox (`ln -sf /bin/busybox /usr/bin/sync`). Historical rsync wrapper named `sync` breaks `sysupgrade`.
- On-device shell is **ash** (BusyBox). Prefer portable constructs; characterization runs under `dash` when available. No top-level `local`. Capture pipeline status **before** `tee` (ash has no `PIPESTATUS`).
- **infra_replica** shared helpers live in `files/usr/lib/infra_replica/common.sh` (+ `backoff.sh`). Extend there instead of copying helpers into bins. Tests export `INFRA_LIB` to that tree. Bins must fail fast if those files are missing. Do not edit host `lib/` — see `infra_replica/lib/README.md`.
- Device env is `/etc/infra_replica.env` (mode 600). Host-only keys (`OPENWRT_HOST`, all `UART_*`, `INFRA_STAGING`, `INFRA_ENV_FILE`) must not ship in the packed env.
- Sync job names: `/usr/bin/sync-nfs`, `/usr/bin/sync-wh`. Lock identity and `--kill-existing` stay scoped to `SYNC_NAME` / `SYNC_PS_ERE` (never sibling sync or bare busybox `sync`). PID filters use field equality, not `grep -v $$`.

## Change loop

1. Prefer **test first** for behaviour fixes: red characterization under `backup/tests` or `infra_replica/tests`, then minimal code, then green.
2. **After every change** in this tree, run the affected suite (or both):

```bash
# touched backup/ →
./backup/tests/run.sh

# touched infra_replica/ →
./infra_replica/tests/run.sh

# unsure / cross-cutting →
./tests/run.sh
```

3. Done when the suite is green and any intentional behaviour delta is reflected in the matching `ALGORITHM.md` (and README/skill notes if the workflow moved).

## Git

Commit only when the user asks. Leave the tree dirty for human review; do not symlink or push unless asked.
