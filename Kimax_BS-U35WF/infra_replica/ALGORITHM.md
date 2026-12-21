# infra_replica algorithms (characterization baseline)

Source of truth for LAN-resource sync install + on-device scripts. Shell tests under `tests/` must stay green when logic moves; update this doc in the same change when behavior changes intentionally.

Router wipe-restore archive: `../backup/ALGORITHM.md`.

---

## 0a. wh2 host prep — `setup-wh-host.sh`

**Role:** On the LAN machine that `wh_*` jobs pull from (`backup@host`), enable SSH+rsync access for the Kimax.

```
require root
ensure user WH_REMOTE_USER (default backup) — still used by setup-wh-host.sh only
if shell ∈ {nologin, false}: usermod -s /bin/bash
fetch Kimax id_rsa.pub (OPENWRT_HOST) as SUDO_USER when set, else root ssh; or KIMAX_PUBKEY_FILE → ~backup/.ssh/authorized_keys
optional setfacl -m u:backup:rx on ACL_HOME_DIR (+ default inherit)
ACL scrub: each ACL_HOME/**/.ssh — drop default ACL, keep u:backup:rx; strip ACL + chmod 600 on id_* (!*.pub) and *.pem
secrets-backup: install wh-host/secrets-backup.sh + secrets-restore.sh + list for SUDO_USER (else ACL_HOME owner); user crontab → incremental tar -g secrets.snar -T list → ~/Backups/secrets/secrets-L0|inc-YYYY-MM-DD_HHMMSS.tar.gz (tar exit 1 = live-file warnings, keep archive)
etc-secrets-backup: install wh-host/etc-secrets-backup.sh + list; root crontab → tar -C /etc -T list → $owner/Backups/secrets/etc-secrets.tar.gz
print ls of /home /etc /opt as backup
```

`wh_home` excludes live SSH private keys and backup@-unreadable trees (browsers/IDE/`.grok`/`.air`/`snap`); user-cron incremental `secrets-L0|inc-*.tar.gz` packs them. `secrets-restore.sh` replays L0 then `inc` archives with stamp ≥ L0, and unpacks `etc-secrets.tar.gz` into `etc/`. `wh_etc` excludes root-only secrets; root-cron `etc-secrets.tar.gz` packs those. Archives land under `Backups/secrets/` for `wh_home`.

---

## 0. Host install — `install.sh` / `install-remote.sh`

```
load .env
build_staging → infra_replica.tgz
ssh|uart|auto install
on device: install sync-job, ssh-dog, nfs-watchdog; rm sync-nfs/sync-wh if present
cron: sync-job --pipeline @18
```

---

## 1. Jobs — `sync-job`

**Config:** `SYNC_JOBS` in `/etc/infra_replica.env` only (no `ARCH_*` / `WH_*` sync vars).

**Line:** `id|proto|endpoint|remote|local|opt=val…`

| proto | endpoint | transfer |
|-------|----------|----------|
| `ssh` | `user@host` | rsync over SSH (`SYNC_TRANSPORT=ssh`) |
| `nfs` | `host:/export` | rsync from local mount (`mountpoint=`, optional `mount=1`) |
| other | — | hard fail |

**opts:** `split=` `max_files=` `excludes=` (comma-separated) `excludes_file=` `timeout=` `idle_timeout=` `log=` `lock=` `match_local=` `perm_scrub=` `ignore_errors=` `mount=` `mountpoint=` `nfs_opts=` `key=` `ssh_timeout=` `ssh_retries=` `ssh_backoff=` — unknown keys warn and are ignored.

**Idle / black-hole SSH:** `idle_timeout=N` → rsync `--timeout=N` (I/O idle). Exit `30` is transport-dead. Rsync `--rsh` adds Dropbear `-K 30` by default (`SSH_DROPBEAR_KEEPALIVE`; 0=off) — not OpenSSH `ServerAlive*`.

**SSH dead retry:** `sync_transport_dead` — exit `255`, `30`, or `12` when SSH probe fails. Before OOM-split, if transport is dead, return that exit (no split). Split child loop aborts siblings on transport-dead. Outer `ssh_retries` / `ssh_backoff`: budget `backoff * attempt` (default 60) — cool 10s (capped by budget), then poll SSH every 5s until up or budget spent, then retry. Exit `12` with SSH still up → OOM-split as before. `perm_scrub` uses the **last attempt’s** rsync log only.

**CLI:** `sync-job [--force] [--dry-run] [--kill-existing] [--pipeline] [job_id…]`  
- `--pipeline` → run `SYNC_PIPELINE` tokens in order:  
  - `march` / `imperial` → optional one-pass HDD seek melody (`imperial_march_hdd.sh`, `IMPERIAL_DEVICE`); off unless listed  
  - `folders` → partial-dir scan  
  - else → `SYNC_JOBS` id  
- Empty ids (no `--pipeline`) → every id in `SYNC_JOBS`.

**Auto-split** (`sync_remote_tree`): file count &gt; `max_files` / OOM 12/137; `</dev/null` on remote SSH; excluded child basenames skipped; temps are `local`.

**Cron:** one line `0 ${CRON_PIPELINE_HOUR:-18} * * * /usr/bin/sync-job --pipeline`.  
Default `SYNC_PIPELINE="folders arch wh_home wh_etc wh_opt"` (no `march`).

---

## 2. Watchdogs / HDD

Unchanged: `ssh-dog`, `nfs-watchdog` (`NFS_*` / `MOUNT_POINT` for client mount used by `proto=nfs`).

**mount-hdd** (`START=15`, after `fstab`): wait for `HDD_DEVICE` → `modprobe xfs` → **try mount first** (XFS log replay; fast) → only if mount fails: `xfs_repair -n` then `xfs_repair` (optional `-L` if `HDD_REPAIR_ZERO_LOG=1`) → remount. Do not run full repair before every mount (multi-TB can block boot). `ENABLE_MOUNT_HDD=1`. Needs `xfs-fsck`.

**sync-job start:** `ensure_sync_hdd_mount` — if `HDD_MOUNT` (default `/mnt/sda1`) not in `/proc/mounts`, run `mount-hdd.sh`; still missing → exit 1. `SKIP_HDD_MOUNT_CHECK=1` to skip.

---

## 3. Shared lib — `common.sh` + `jobs.sh`

| Helper | Role |
|--------|------|
| `SYNC_TRANSPORT=ssh\|local` | remote SSH vs local NFS-mount rsync |
| `sync_remote_tree` | auto-split |
| `sync_job_*` / `sync_via_ssh` / `sync_via_nfs` | job table |
| `notify_sync_fail` | on hard fail (`sync_exit_status` ≠0/24): Telegram `sendMessage` if `TG_NOTIFY=1` and both secrets set; `uclient-fetch`/`wget`; never changes exit |

**Telegram** (`.env` → `/etc/infra_replica.env`): `TG_NOTIFY=0|1`, `TG_BOT_TOKEN`, `TG_CHAT_ID`. Off unless `TG_NOTIFY=1`. Needs WAN to `api.telegram.org`.
