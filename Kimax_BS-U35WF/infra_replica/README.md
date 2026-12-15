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
| `setup-wh-host.sh` | On **wh2** (LAN host): enable `backup` shell, Kimax key, ACL for `/home` |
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

Then on Kimax: `/usr/bin/sync-job --pipeline` (or cron @18).

## What gets installed

| Piece | Default |
|-------|---------|
| `/usr/bin/sync-job` | Run `SYNC_JOBS` (`ssh` / `nfs` proto + opts; `ssh_retries`/`ssh_backoff` on SSH drop) |
| `/usr/bin/ssh-dog` | Optional (`ENABLE_SSH_DOG=1`) |
| `/usr/bin/nfs-watchdog.sh` | Optional (`ENABLE_NFS_WATCHDOG=1`) |
| `/etc/infra_replica.env` | From `.env` (host-only UART/SSH keys stripped) |
| cron | `sync-job --pipeline` @18 (folders → arch → wh_*) |
| `/usr/bin/imperial_march_hdd.sh` | HDD seek melody — add `march` to `SYNC_PIPELINE` to enable |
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
5. `.env` may contain passwords — keep local.

Router wipe-restore archive is separate: `../backup/`.
