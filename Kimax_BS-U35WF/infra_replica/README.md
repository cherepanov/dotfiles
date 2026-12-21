# infra_replica

Ground install of Kimax **LAN resource** sync helpers: pull arch store + wh2 dirs onto USB via `sync-job` (`SYNC_JOBS`), optional ssh-dog / nfs-watchdog / NFS export. Variables in `.env` (device: `/etc/infra_replica.env`).

Not auto-installed — review, then run `install.sh`. Characterization baseline: `ALGORITHM.md` + `tests/`.

Parent link: `../tests-infra_replica` → `tests/`.

## Layout

| Path | Role |
|------|------|
| `.env.example` | Known-good values (copy → `.env`) |
| `.env` | Local overrides (gitignored) |
| `install.sh` | Host: pack + SSH install, UART/USB fallback |
| `install-remote.sh` | Runs on the Kimax (`INFRA_ROOT=` for tests) |
| `setup-wh-host.sh` | On **wh2** (LAN host): enable `backup` shell, Kimax key, ACL for `/home`, user cron secrets tar |
| `wh-host/` | Host-only: incremental `secrets-backup.sh` + `.list` + `secrets-restore.sh`; `etc-secrets-backup.sh` + `.list` (root cron) |
| `sync-log-grep.sh` | Host: SSH-grep HDD pipeline/arch/wh logs for `WARNING:` / `ERROR:` |
| `files/usr/bin/` | `sync-job`, `ssh-dog`, `nfs-watchdog.sh` |
| `files/usr/lib/infra_replica/` | `common.sh`, `jobs.sh`, `backoff.sh`, `env.sh` |
| `files/etc/` | init.d, exports, cron fragment |
| `ALGORITHM.md` | Behavior baseline |
| `tests/` | Shell characterization (`./tests/run.sh`) |

## Install (Kimax)

```bash
cd ~/dotfiles/Kimax_BS-U35WF/infra_replica
cp -n .env.example .env
chmod +x install.sh
./install.sh              # auto: SSH, else UART
# ./install.sh ssh|uart|pack
```

## Setup wh2 host (for `wh_*` jobs)

Run **on the LAN machine** that `SYNC_JOBS` pulls (e.g. `backup@192.168.2.73`):

```bash
sudo ./setup-wh-host.sh
```

Then on Kimax: `/usr/bin/sync-job --pipeline` (or cron @18). Last-run warns/errors: `./sync-log-grep.sh` (reads `OPENWRT_HOST` from `.env`; slices logs from the latest pipeline/job start).

## What gets installed

| Piece | Default |
|-------|---------|
| `/usr/bin/sync-job` | Run `SYNC_JOBS` (`ssh` / `nfs` proto + opts; `ssh_retries`/`ssh_backoff` on SSH drop) |
| `/usr/bin/ssh-dog` | Optional (`ENABLE_SSH_DOG=1`) |
| `/usr/bin/nfs-watchdog.sh` | Optional (`ENABLE_NFS_WATCHDOG=1`) |
| `/etc/infra_replica.env` | From `.env` (host-only UART/SSH keys stripped) |
| cron | `sync-job --pipeline` @18 (folders → arch → wh_*) |
| `/usr/bin/imperial_march_hdd.sh` | HDD seek melody — add `march` to `SYNC_PIPELINE` to enable |
| `/usr/bin/mount-hdd.sh` + `init.d/mount-hdd` | Boot: wait for USB disk, mount (XFS log replay); repair only if mount fails. `sync-job` also calls this if `/mnt/sda1` missing, then aborts if still unmounted. |
| `/usr/bin/sync` | Forced symlink to busybox |

## Tests

```bash
./tests/run.sh
```

## Caveats

1. **wh_* → backup@host** needs a real shell + rsync; use `setup-wh-host.sh` if you see `nologin`. AP client isolation also blocks STA↔STA SSH.
2. Job `timeout=0` = no limit. A small value SIGTERMs large trees mid-transfer.
3. Never reinstall a custom script as `/usr/bin/sync`.
4. Watchdogs off by default; NFS server needs kernel packages.
5. `.env` may contain passwords / Telegram bot token — keep local.
6. **Telegram fail notify:** `TG_NOTIFY=1` plus `TG_BOT_TOKEN` + `TG_CHAT_ID` in `.env`. On hard sync/pipeline fail, device POSTs via `uclient-fetch` to Bot API. Needs WAN to `api.telegram.org` (Kimax WAN may block it).
7. **SSH private keys** stay mode `600` (no `backup` ACL); `wh_home` excludes `*/.ssh/id_*` / `*.pem`. `setup-wh-host.sh` installs a **user cron** that runs `~/.local/bin/secrets-backup.sh`: GNU incremental tar of `~/.config/secrets-backup.list` → `~/Backups/secrets/secrets-L0-YYYY-MM-DD_HHMMSS.tar.gz` then `secrets-inc-YYYY-MM-DD_HHMMSS.tar.gz` (snapshot `secrets.snar`, mode `640`). Restore: `~/.local/bin/secrets-restore.sh` unpacks L0 + later `inc` archives (and `etc-secrets.tar.gz` → `etc/`) into `~/Backups/secrets-restored`. Legacy `secrets.tar.gz` still unpacks. Edit the list for extra paths; re-running setup keeps an existing list. Override schedule with `SECRETS_BACKUP_CRON='0 4 * * *'`.
8. **Caches / `.local` / `.grok` / browser+IDE trees:** `wh_home` skips `.local/`, `.grok/`, `.cache`, package caches, `*/.config/{Claude,Cursor,Code,google-chrome,google-chrome-beta,yandex-browser,JetBrains,simulator}/`, `*/.air/`, `snap/`. Those (plus `.ssh`) are packed by the user-cron secrets tar instead — **large** (Cursor/chrome can be tens of GB). Multi-segment excludes need a `*/` prefix when remote root is `/home`.
9. **`/etc` secrets:** `wh_etc` excludes `shadow*`, `gshadow*`, `netplan/`, `ssh/ssh_host_*`, `sudoers.d/`, cups ssl/printers, `credstore*`. Root cron `etc-secrets-backup.sh` (`ETC_SECRETS_BACKUP_CRON`, default `20 3 * * *`) tars the list → `~/Backups/secrets/etc-secrets.tar.gz` for `wh_home`.
10. **Hung SSH:** `idle_timeout=300` (rsync `--timeout`) + Dropbear `-K 30` on `--rsh` (`SSH_DROPBEAR_KEEPALIVE=0` to disable). Exit 30/255 → `ssh_retries`. No OpenSSH `ServerAlive*`.

Router wipe-restore archive is separate: `../backup/`.
