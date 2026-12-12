# infra_replica algorithms (characterization baseline)

Source of truth for LAN-resource sync install + on-device scripts. Shell tests under `tests/` must stay green when logic moves; update this doc in the same change when behavior changes intentionally.

Router wipe-restore archive: `../backup/ALGORITHM.md`.

---

## 0a. wh2 host prep — `setup-wh-host.sh`

**Role:** On the LAN machine that `sync-wh` pulls from (`WH_REMOTE_HOST`, user `backup`), enable SSH+rsync access for the Kimax.

```
require root
ensure user WH_REMOTE_USER (default backup)
if shell ∈ {nologin, false}: usermod -s /bin/bash
fetch Kimax id_rsa.pub (OPENWRT_HOST) or KIMAX_PUBKEY_FILE → ~backup/.ssh/authorized_keys
optional setfacl -m u:backup:rx on ACL_HOME_DIR (default first /home/* ≠ backup)
print ls of /home /etc /opt as backup
```

| Case | Result |
|------|--------|
| `nologin` left in place | Kimax SSH: “This account is currently not available” |
| no ACL on `/home/ac` | rsync `/home` skips or errors on that tree |

## 0. Host install — `install.sh` / `install-remote.sh`

**Role:** From a LAN host, push sync/watchdog/NFS bits onto the Kimax (ground install after wipe/flash).

### `install.sh` (host)

```
load .env (copy from .env.example if missing)
build_staging:
  copy files/ + install-remote.sh → .staging/
  write infra_replica.env (strip OPENWRT_HOST= / UART_* / INFRA_STAGING= / INFRA_ENV_FILE=)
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
install lib: usr/lib/infra_replica/{env,common,backoff}.sh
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
if --kill-existing: kill_existing_syncs (rsync@$HOST, tee*rsync_sync, sync-nfs|nfs.sync only; rm lock; sleep 2)
if !force && !kill-existing && check_sync_running: exit 1
check_prerequisites or exit 1
create_lock (echo $$)
if dry-run: run_with_timeout RSYNC_TIMEOUT rsync -avzn … (no top-level `local`)
else: perform_sync (run_with_timeout RSYNC_TIMEOUT rsync -avz --delete --partial-dir=.rsync-partial …)
remove_lock
exit: 0 if sync_result∈{0,24}; else sync_result
```

**Exit status:** rsync writes to a temp file first; `$?` is captured **before** `tee -a LOG` so tee cannot swallow 23/etc. Exit 24 (vanished) still treated as success.

**Excludes:** `--exclude-from=/tmp/rsync_exclude_nfs_$$` (never quoted `--exclude='…'` argv).

### `check_sync_running` (return 0 = blocked)

1. Lock file + `/proc/$pid` + (`comm` == `SYNC_NAME` OR cmdline has `SYNC_NAME` OR nonempty `$NFS_SOURCE`) → running; else stale lock removed (bare busybox `sync` does **not** count)
2. Else if lock PID dead: drop lock (any age)
3. Else `ps` finds `rsync.*$REMOTE_HOST` (PID field ≠ `$$`) → rewrite lock to that PID, running
4. Else `ps` finds `SYNC_PS_ERE` with PID field ≠ `$$` → running
5. Else not running

`create_lock` uses noclobber (`set -C`); `--force` removes the lock file first. Bins refuse to start if `$INFRA_LIB/common.sh` (watchdogs also need `backoff.sh`) is missing.

### Cleanup

`list_child_pids`: `pgrep -P` when present, else `/proc/*/status` PPid walk.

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
| exit code | rsync status before tee | same (per-dir; nonzero → overall fail except 23/24) |
| `*_RSYNC_TIMEOUT` | per transfer; **0 = no limit** (default) | same; 300s was killing multi-GB `/home` |
| dry-run | single `-avzn` | per-dir `-avzn` |
| kill-existing | `sync-nfs\|nfs.sync` only | `sync-wh` only |
| prereq dirs | one remote path | every `BACKUP_DIRS` entry must `test -d` |
| running-sync ps | `sync-nfs\|nfs.sync` | `sync-wh` |

---

## 3. Watchdogs

`files/usr/lib/infra_replica/backoff.sh` → `in_backoff FAILURES LAST_FAILURE NOW MAX BACKOFF` (0 = skip attempt).

Both `ssh-dog` and `nfs-watchdog.sh` stamp `LAST_FAILURE` on failure and call `in_backoff` (never clock backoff from `LAST_SUCCESS=0`).

`ssh-dog` auth: `SSHPASS=… sshpass -e` (password not on argv).

---

## 4. Shared lib — `files/usr/lib/infra_replica/common.sh`

Sourced by sync-nfs, sync-wh, ssh-dog, nfs-watchdog (`INFRA_LIB` override for tests).

| Helper | Role |
|--------|------|
| `run_with_timeout` | timeout(1) or bg+kill fallback; **0 = run with no limit** |
| `list_child_pids` | `/proc/*/status` PPid walk |
| `log_message` / `create_lock` / `remove_lock` | sync logging + lock |
| `build_exclude_args` | `--exclude-from=` file from `EXCLUDE_PATTERNS` |
| `run_logged` | timeout+cmd → temp → tee; status before tee |
| `check_sync_running` / `kill_existing_syncs` | parameterized via `SYNC_NAME` / `SYNC_PS_ERE` / `SYNC_TEE_ERE` |
| `sync_check_ssh_and_target` | key + SSH probe + mkdir + low-disk warn |
| `sync_interrupt_cleanup` / `sync_exit_status` | trap + final exit mapping |

`backoff.sh` remains separate (`in_backoff`).

## 5. Test map

| Suite | Covers |
|-------|--------|
| `tests/test_install.sh` | pack staging, env strip, tgz, common+backoff lib; install-remote fake root |
| `tests/test_sync_nfs.sh` | CLI, prereq, lock, force, kill scope, excludes, timeout wrap, exit codes, dry-run |
| `tests/test_sync_wh.sh` | multi-dir, permission cleanup, exit codes, dry-run |
| `tests/test_common.sh` | common.sh load, excludes, timeout, exit 24 |
| `tests/test_backoff.sh` | `in_backoff` window / cold-start |
| `tests/test_list_child_pids.sh` | `list_child_pids` from common.sh |
| `tests/test_ssh_dog.sh` | sshpass -e, LAST_FAILURE wiring |
| `tests/run.sh` | runs this package |

Fakes: `tests/lib.sh` — stub `ssh`/`rsync`/`ps`/`df`/`sleep`/`timeout`; exports `INFRA_LIB` for on-device scripts.
