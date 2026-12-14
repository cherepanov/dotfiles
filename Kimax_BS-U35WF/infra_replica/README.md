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
| `setup-wh-host.sh` | On **wh2** (LAN host): enable `backup` shell, Kimax key, ACL for `/home` |
| `files/usr/bin/` | `sync-job`, `sync-nfs`, `sync-wh`, `ssh-dog`, `nfs-watchdog.sh` |
| `files/usr/lib/infra_replica/` | `common.sh`, `backoff.sh`, `env.sh` |
| `files/etc/` | init.d, exports, cron fragment |
| `ALGORITHM.md` | Behavior baseline before refactor |
| `tests/` | Shell characterization (`./tests/run.sh`) |

## Install (Kimax)

```bash
cd ~/dotfiles/Kimax_BS-U35WF/infra_replica
cp -n .env.example .env
chmod +x install.sh
./install.sh              # auto: SSH, else UART
# ./install.sh ssh|uart|pack
```

**SSH:** staging → `/tmp/infra_replica`, run `install-remote.sh`.

**UART:** builds `infra_replica.tgz`; put on Kimax USB as `/mnt/sda1/infra_replica.tgz` (or `UART_HOST_USB`), then `./install.sh uart`.

## Setup wh2 host (for `sync-wh`)

Run **on the LAN machine** that owns `WH_BACKUP_DIRS` (default `/home /etc /opt`), e.g. `192.168.2.73`:

```bash
cd ~/dotfiles/Kimax_BS-U35WF/infra_replica
sudo ./setup-wh-host.sh
# optional:
#   OPENWRT_HOST=root@192.168.2.36 ACL_HOME_DIR=/home/ac sudo -E ./setup-wh-host.sh
#   KIMAX_PUBKEY_FILE=/path/to/id_rsa.pub sudo -E ./setup-wh-host.sh
```

Steps the script performs:

1. Ensure user `backup` (`WH_REMOTE_USER`) exists.
2. Replace `nologin`/`false` shell with `/bin/bash` (required for SSH + rsync).
3. Fetch Kimax `/root/.ssh/id_rsa.pub` (or use `KIMAX_PUBKEY_FILE`) into `~backup/.ssh/authorized_keys`.
4. ACL: grant `backup` read/traverse on another home (default first `/home/*` ≠ backup, e.g. `/home/ac`).
5. Print permission checks and directory listings as `backup`.

Then from the Kimax: `/usr/bin/sync-wh` (or wait for cron @22).

## What gets installed

| Piece | Default |
|-------|---------|
| `/usr/bin/sync-job` | Run `SYNC_JOBS` rows (`ssh`/`nfs` proto + opts) |
| `/usr/bin/sync-nfs` | Job `arch` → USB (`ARCH_*` or `SYNC_JOBS`) — **not** named `sync` |
| `/usr/bin/sync-wh` | Jobs `wh_*` → USB (`WH_*` or `SYNC_JOBS`) |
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

1. **sync-wh → backup@WH_REMOTE_HOST** needs a real shell + rsync; use `setup-wh-host.sh` if you see `This account is currently not available` (`nologin`). AP client isolation also blocks STA↔STA SSH.
2. **`WH_RSYNC_TIMEOUT` / `ARCH_RSYNC_TIMEOUT`**: `0` = no limit (default). A small value (e.g. 300) SIGTERMs large trees mid-transfer (rsync exit 20).
3. Never reinstall a custom script as `/usr/bin/sync`.
4. Watchdogs off by default; NFS server needs kernel packages.
5. `.env` may contain passwords — keep local.

Router wipe-restore archive is separate: `../backup/`.
