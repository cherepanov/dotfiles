# infra_replica algorithms (characterization baseline)

Source of truth for LAN-resource sync install + on-device scripts before refactor. Shell tests under `tests/` must stay green when logic moves; update this doc in the same change when behavior changes intentionally.

Router wipe-restore archive: `../backup/ALGORITHM.md`.

---

## 0. Host install — `install.sh` / `install-remote.sh`

**Role:** From a LAN host, push sync/watchdog/NFS bits onto the Kimax (ground install after wipe/flash).

### `install.sh` (host)

```
load .env (copy from .env.example if missing)
build_staging:
  copy files/ + install-remote.sh → .staging/
  write infra_replica.env (strip OPENWRT_HOST / UART_* host-only keys)
  tar → infra_replica.tgz
mode:
  pack  → stop
  ssh   → rsync/scp staging to /tmp/infra_replica; ash install-remote.sh
  uart  → optional copy tgz to UART_HOST_USB; serial cmds extract $UART_USB_TGZ + install
  auto  → ssh if reachable else uart
```

### `install-remote.sh` (on Kimax)

Optional `INFRA_ROOT=` prefix (tests only; empty on device). When set: skip apk/opkg and service enable/start.

```
require STAGING/files + STAGING/infra_replica.env
force $INFRA_ROOT/usr/bin/sync → busybox (never leave rsync wrapper named sync)
install bins: sync-nfs sync-wh ssh-dog nfs-watchdog.sh
install init.d: ssh-dog nfs-watchdog [nfsd]
cp env → /etc/infra_replica.env (mode 600)
optional: /etc/exports from EXPORTS_LINE or files/etc/exports
optional: apk/opkg INFRA_APK_PACKAGES
merge cron (folders @16, sync-nfs @18, sync-wh @22) unless INSTALL_CRON=0
enable/start watchdogs/nfsd when ENABLE_*=1
```

| Case | Result |
|------|--------|
| missing staging/env | exit 1 |
| pack | `.staging/` + `infra_replica.tgz` only |
| SSH unreachable + auto | fall back to UART path |

---

## 1. `sync-nfs` — arch store → USB (on Kimax)

**Install name:** `/usr/bin/sync-nfs` (must never replace busybox `/usr/bin/sync`).

**Env file:** `/etc/infra_replica.env` (`INFRA_ENV`), vars `ARCH_*`, `SSH_KEY`.

### CLI

`--force` | `--dry-run` | `--kill-existing` | `--help` | unknown → exit 1

### Main sequence

```
trap cleanup INT TERM
parse flags
if --kill-existing: kill_existing_syncs (rsync@$HOST, tee*rsync_sync, sync|nfs.sync; rm lock; sleep 2)
if !force && !kill-existing && check_sync_running: exit 1
check_prerequisites or exit 1
create_lock (echo $$)
if dry-run: rsync -avzn …   ### BUG: uses `local` at top-level → ash/dash exit 2
else: perform_sync (rsync -avz --delete --partial-dir=.rsync-partial …)
remove_lock
exit: 0 if sync_result∈{0,24}; else sync_result
```

**Pipe exit bug:** `rsync … | tee …` then `$?` is **tee’s** status. Without `set -o pipefail`, rsync 23/24 never reaches `sync_result`.

### `check_sync_running` (return 0 = blocked)

1. Lock file + `/proc/$pid` + (`comm` matches `sync` OR cmdline matches `$NFS_SOURCE` — **unset today**) → running; else stale lock removed
2. Else if lock PID dead: drop lock only if age > `MAX_LOCK_AGE` (young dead lock **kept**)
3. Else `ps` finds `rsync.*$REMOTE_HOST` → rewrite lock to that PID, running
4. Else `ps` finds `sync-nfs|nfs.sync` (not self) → running
5. Else not running

### Prerequisites

SSH key exists → SSH echo ok → remote `test -d $REMOTE_PATH` → `mkdir -p $LOCAL_TARGET` → warn if `df` avail &lt; 1GiB

---

## 2. `sync-wh` — host dirs → USB (on Kimax)

Same CLI/lock/kill/force skeleton as `sync-nfs`. Differences:

| | sync-nfs | sync-wh |
|--|----------|---------|
| Env prefix | `ARCH_*` + path | `WH_*`, `WH_BACKUP_DIRS` |
| Remote unit | one `$REMOTE_PATH` | each dir in `BACKUP_DIRS` → `$LOCAL_TARGET/$(basename)` |
| rsync extras | — | `--ignore-errors`; post-pass delete local files from `Permission denied` lines |
| exit code | `$?` after `rsync\|tee` (tee wins) | after `tee` + `rm` temp — **rsync status discarded** |
| dry-run | single `-avzn` (**top-level `local` bug**) | per-dir `-avzn` (**works**); still tee-pipeline `$?` |
| prereq dirs | one remote path | every `BACKUP_DIRS` entry must `test -d` |
| running-sync ps | `sync-nfs\|nfs.sync` | `sync-wh` |

---

## 3. Test map

| Suite | Covers |
|-------|--------|
| `tests/test_install.sh` | pack staging, env strip, tgz; install-remote into fake root |
| `tests/test_sync_nfs.sh` | CLI, prereq, lock, force, kill-existing, pipe bug, dry-run bug |
| `tests/test_sync_wh.sh` | multi-dir, permission cleanup, dry-run ok |
| `tests/run.sh` | runs this package |

Fakes: `tests/lib.sh` — stub `ssh`/`rsync`/`ps`/`df`/`sleep` + fake root for install-remote.
