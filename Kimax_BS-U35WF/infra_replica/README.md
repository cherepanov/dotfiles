# infra_replica

Ground install of Kimax **LAN resource** sync helpers: pull arch store + wh2 dirs onto USB, optional ssh-dog / nfs-watchdog / NFS export. Variables in `.env` (device: `/etc/infra_replica.env`).

Not auto-installed — review, then run `install.sh`. Characterization baseline: `ALGORITHM.md` + `tests/`.

Parent link: `../tests-infra_replica` → `tests/`.

## Layout

| Path | Role |
|------|------|
| `.env.example` | Known-good values (copy → `.env`) |
| `.env` | Local overrides (gitignored) |
| `install.sh` | Host: pack + SSH install, UART/USB fallback |
| `install-remote.sh` | Runs on the Kimax (`INFRA_ROOT=` for tests) |
| `files/usr/bin/` | `sync-nfs`, `sync-wh`, `ssh-dog`, `nfs-watchdog.sh` |
| `files/etc/` | init.d, exports, cron fragment |
| `ALGORITHM.md` | Behavior baseline before refactor |
| `tests/` | Shell characterization (`./tests/run.sh`) |

## Install

```bash
cd ~/dotfiles/Kimax_BS-U35WF/infra_replica
cp -n .env.example .env
chmod +x install.sh
./install.sh              # auto: SSH, else UART
# ./install.sh ssh|uart|pack
```

**SSH:** staging → `/tmp/infra_replica`, run `install-remote.sh`.

**UART:** builds `infra_replica.tgz`; put on Kimax USB as `/mnt/sda1/infra_replica.tgz` (or `UART_HOST_USB`), then `./install.sh uart`.

## What gets installed

| Piece | Default |
|-------|---------|
| `/usr/bin/sync-nfs` | Arch store → USB (`ARCH_*`) — **not** named `sync` |
| `/usr/bin/sync-wh` | wh2 dirs → USB (`WH_*`) |
| `/usr/bin/ssh-dog` | Optional (`ENABLE_SSH_DOG=1`) |
| `/usr/bin/nfs-watchdog.sh` | Optional (`ENABLE_NFS_WATCHDOG=1`) |
| `/etc/infra_replica.env` | From `.env` (host-only UART/SSH keys stripped) |
| cron | folders @16, sync-nfs @18, sync-wh @22 |
| `/usr/bin/sync` | Forced symlink to busybox |

## Tests

```bash
./tests/run.sh
```

## Caveats

1. **sync-wh → backup@WH_REMOTE_HOST** needs a real shell + rsync; `nologin` / AP isolation fail the job.
2. Never reinstall a custom script as `/usr/bin/sync`.
3. Watchdogs off by default; NFS server needs kernel packages.
4. `.env` may contain passwords — keep local.

Router wipe-restore archive is separate: `../backup/`.
