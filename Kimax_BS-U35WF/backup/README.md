# backup — Kimax OpenWrt wipe-restore archive

Host-side tool: SSH into the Kimax, build a dated config tree + `.tgz`, optionally pull locally. Not auto-installed — run after review.

Parent symlinks: `../backup.sh`, `../BACKUP_ALGORITHM.md`, `../tests-backup`.

## Layout

| Path | Role |
|------|------|
| `backup.sh` | Runnable host script |
| `ALGORITHM.md` | Behavior baseline before refactor |
| `tests/` | Shell characterization (`./tests/run.sh`) |
| `README.md` | This file |

## Usage

```bash
chmod +x ~/dotfiles/Kimax_BS-U35WF/backup/backup.sh
# or via parent link:
~/dotfiles/Kimax_BS-U35WF/backup.sh
```

Defaults: `root@192.168.2.36`, remote parent `/mnt/sda1`, local pull `~/backups/`.

```bash
OPENWRT_HOST=root@192.168.2.36 \
OPENWRT_LOCAL_DIR=~/backups \
~/dotfiles/Kimax_BS-U35WF/backup.sh --host root@192.168.2.36
```

| Flag | Meaning |
|------|---------|
| `-H` / `--host` | SSH target |
| `-r` / `--remote-base` | On-router parent (USB recommended) |
| `-o` / `--local-dir` | Where to pull the `.tgz` |
| `--no-pull` | Leave archive only on the router |
| `--no-keep-remote` | Delete remote dir+tgz after a successful pull |

## What the archive includes

- Official `sysupgrade -b` tarball (LuCI / `sysupgrade -r`)
- Package lists, full UCI, overlay `etc` + custom scripts
- Dropbear + `/root/.ssh` keys, `passwd`/`shadow`, cron, exports, init customs
- `RESTORE.md` with post-wipe steps

**Not** included: USB payload (`/mnt/sda1/nfs`, `wh`, logs).

## Tests

```bash
~/dotfiles/Kimax_BS-U35WF/backup/tests/run.sh
```

## Caveats

1. Needs working **SSH key** auth (`BatchMode=yes`).
2. Write the backup to **USB** (`/mnt/sda1`) unless you know otherwise.
3. Treat `~/backups/openwrt-backup-*.tgz` as secret (PSK + keys inside).

LAN pull/sync install is a separate package: `../infra_replica/`.
