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
install bins: sync-job sync-nfs sync-wh ssh-dog nfs-watchdog.sh
install lib: usr/lib/infra_replica/{env,common,jobs,backoff}.sh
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

## 1. Jobs — `sync-job` / `sync-nfs` / `sync-wh`

**Job line:** `id|proto|endpoint|remote|local|opt=val…` in `SYNC_JOBS` (or synthesized from `ARCH_*` / `WH_*`).

| proto | endpoint | transfer |
|-------|----------|----------|
| `ssh` | `user@host` | rsync over SSH (`SYNC_TRANSPORT=ssh`) |
| `nfs` | `host:/export` | rsync from local mount (`mountpoint=`, optional `mount=1`) |
| other | — | hard fail that job |

**opts:** `split=` `max_files=` `timeout=` `log=` `lock=` `perm_scrub=` `ignore_errors=` `mount=` `mountpoint=` `nfs_opts=` `key=` — unknown keys warn and are ignored (extension point).

- `sync-job [ids…]` — run listed jobs (default: all `SYNC_JOBS`, else legacy arch+wh_*).
- `sync-nfs` — job id `arch` (cron @18).
- `sync-wh` — job ids `wh_*` (cron @22); hard failures normalized to exit 1.

## 1b. `sync-nfs` — arch store → USB (on Kimax)

**Install name:** `/usr/bin/sync-nfs` (must never replace busybox `/usr/bin/sync`).

**Env file:** `/etc/infra_replica.env` (`INFRA_ENV`), vars `ARCH_*` / `SYNC_JOBS`, `SSH_KEY`.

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
if dry-run: sync_remote_tree (SYNC_DRY_RUN=1)
else: perform_sync → sync_remote_tree (file-count / OOM auto-split)
remove_lock
exit: 0 if sync_result∈{0,24}; else sync_result
```

**Auto-split (`sync_remote_tree` in common.sh):** if remote regular-file count &gt; `SYNC_MAX_FILES` / `ARCH_SYNC_MAX_FILES` (default **20000**), or rsync exits **12/137** with `SYNC_SPLIT_ON_OOM=1`, list immediate child dirs and recurse; then rsync files at this level (`--exclude='*/'`); prune local orphans not on remote. Depth capped by `SYNC_SPLIT_MAX_DEPTH` (default 8). Remote SSH redirects **`</dev/null`** (Dropbear ignores `-n`) so the dirlist `while read` is not drained. Child dir basenames matching `EXCLUDE_PATTERNS` (e.g. `download/`) are skipped so split cannot bypass excludes. Split temps are **`local`** so a nested split cannot clobber the parent’s `_parent_local` (siblings must not land under the previous child).

**Logging:** rsync uses `--stats` only (no `--progress`). Before SSH prereq, `rotate_sync_log` renames `LOG_FILE` to `LOG_FILE.YYYYMMDD_HHMMSS` when mtime ≥ `SYNC_LOG_MAX_AGE_DAYS` (default **2**), and deletes older rotated copies past the same age.

**Compression:** keep `-z` with `--skip-compress=$SYNC_SKIP_COMPRESS` (`/`-separated). Default list is media/archives (mp3/mp4/jpg/mkv/zip/…); text still compresses. Empty `SYNC_SKIP_COMPRESS` omits the flag.

**Caches:** before each rsync chunk (`rsync_tree_once` / `rsync_level_files` / each `sync-wh` dir), `sync_drop_caches` runs `sync` + `echo 3 > /proc/sys/vm/drop_caches` when `SYNC_DROP_CACHES=1` (default).

**Exit status:** rsync writes to a temp file first; `$?` is captured **before** `tee -a LOG` so tee cannot swallow 23/etc. Exit 24 (vanished) still treated as success.

**Excludes:** `--exclude-from=/tmp/rsync_exclude_nfs_$$` (never quoted `--exclude='…'` argv).

### `check_sync_running` (return 0 = blocked)

1. Lock file + `/proc/$pid` + (`comm` == `SYNC_NAME` OR cmdline has `SYNC_NAME` OR nonempty `$NFS_SOURCE`) → running; else stale lock removed (bare busybox `sync` does **not** count)
2. Else if lock PID dead: drop lock (any age)
3. Else `ps` finds rsync with **both** `$REMOTE_USER@$REMOTE_HOST` and `$LOCAL_TARGET` (PID field ≠ `$$`) → rewrite lock to that PID, running
4. Else `ps` finds `SYNC_PS_ERE` with PID field ≠ `$$` → running
5. Else not running

`kill_existing_syncs` uses the same rsync filter (spares unrelated rsync on the same host).

`create_lock` uses noclobber (`set -C`); `--force` removes the lock file first. Bins refuse to start if `$INFRA_LIB/common.sh` (watchdogs also need `backoff.sh`) is missing.

SSH host keys: `-y` (Dropbear) + `StrictHostKeyChecking=$SSH_STRICT_HOSTKEY` (default `accept-new`).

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
| rsync extras | — | `--ignore-errors`; post-pass delete local files from `Permission denied` lines via `sync_wh_denied_local_path` (rejects `..` / off-target) |
| exit code | rsync status before tee | same (per-dir; nonzero → overall fail except 23/24) |
| `*_RSYNC_TIMEOUT` | per transfer; **0 = no limit** (default) | same; 300s was killing multi-GB `/home` |
| dry-run | single `-avzn` | per-dir `-avzn` |
| kill-existing | `sync-nfs\|nfs.sync` only | `sync-wh` only |
| prereq dirs | one remote path; `sync_path_is_safe` | every `BACKUP_DIRS` entry safe + `test -d` |
| excludes | `ARCH_EXCLUDE_PATTERNS` | `WH_EXCLUDE_PATTERNS` incl. Cursor/Code/browser caches + Trash |
| running-sync ps | `sync-nfs\|nfs.sync` | `sync-wh` |

---

## 3. Watchdogs

`files/usr/lib/infra_replica/backoff.sh` → `in_backoff FAILURES LAST_FAILURE NOW MAX BACKOFF` (0 = skip attempt).

Both stamp `LAST_FAILURE` only on the real probe failure (NFS mount fail / SSH auth fail) and call `in_backoff` (never clock backoff from `LAST_SUCCESS=0`). Network or port-down waits without incrementing failures.

`nfs-watchdog.sh` uses `mountpoint_is_mounted` (exact `/proc/mounts` field 2; `INFRA_MOUNTS_FILE` override for tests) — never substring `mount | grep`.

`ssh-dog` auth: `SSHPASS=… sshpass -e` (password not on argv). `SSH_DOG_SSH_PASSWORD` required (no bin default). Test hooks: `INFRA_WATCHDOG_ONCE=1`, `INFRA_WATCHDOG_MAX_ITERS=N`.

---

## 4. Shared lib — `files/usr/lib/infra_replica/common.sh`

Sourced by sync-nfs, sync-wh, ssh-dog, nfs-watchdog (`INFRA_LIB` override for tests).

| Helper | Role |
|--------|------|
| `run_with_timeout` | timeout(1) or bg+kill fallback; **0 = run with no limit** |
| `list_child_pids` | `/proc/*/status` PPid walk |
| `log_message` / `rotate_sync_log` / `create_lock` / `remove_lock` | sync logging + age-based rotate + lock |
| `build_exclude_args` | `--exclude-from=` file from `EXCLUDE_PATTERNS` |
| `run_logged` | timeout+cmd → temp → tee; status before tee |
| `filter_our_rsync_ps` | rsync rows with `$REMOTE_USER@$REMOTE_HOST` + `$LOCAL_TARGET` |
| `check_sync_running` / `kill_existing_syncs` | parameterized via `SYNC_NAME` / `SYNC_PS_ERE` / `SYNC_TEE_ERE` |
| `sync_check_ssh_and_target` | key + SSH probe + mkdir + low-disk warn |
| `sync_path_is_safe` / `sync_wh_denied_local_path` | reject quotes/`..`; safe perm-denied cleanup |
| `mountpoint_is_mounted` | exact mountpoint match |
| `sync_remote_tree` / `remote_file_count` | auto-split large trees (max files / OOM) |
| `sync_interrupt_cleanup` / `sync_exit_status` | trap + final exit mapping |

`backoff.sh` remains separate (`in_backoff`).

## 5. Test map

| Suite | Covers |
|-------|--------|
| `tests/test_install.sh` | pack staging, env strip, tgz, common+backoff lib; install-remote fake root |
| `tests/test_sync_nfs.sh` | CLI, prereq, lock, force, kill scope, unsafe path, excludes, timeout, exit codes, dry-run, auto-split / OOM split |
| `tests/test_sync_wh.sh` | multi-dir, permission cleanup + `..` escape, unsafe dirs, exit codes, dry-run |
| `tests/test_common.sh` | common.sh load, excludes, timeout, exit 24, mount exact, path safe, rsync filter |
| `tests/test_backoff.sh` | `in_backoff` window / cold-start |
| `tests/test_list_child_pids.sh` | `list_child_pids` from common.sh |
| `tests/test_ssh_dog.sh` | sshpass -e, empty pw, ping≠backoff, nfs mount exact, LAST_FAILURE wiring |
| `tests/run.sh` | runs this package |

Fakes: `tests/lib.sh` — stub `ssh`/`rsync`/`ps`/`df`/`sleep`/`timeout`; exports `INFRA_LIB` for on-device scripts.
