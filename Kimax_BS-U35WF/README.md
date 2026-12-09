# Kimax_BS-U35WF

Host-side **full OpenWrt backup** for the Kimax BS-U35WF (board `kimax,u35wf`). Not auto-installed — run after review.

## Layout

| File | Purpose |
|------|---------|
| `backup.sh` | SSH into the router, build wipe-restore archive, optionally pull locally |
| `README.md` | This file |

## Usage

```bash
chmod +x ~/dotfiles/Kimax_BS-U35WF/backup.sh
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
| `-r` / `--remote-base` | On-router parent (needs free space; USB recommended) |
| `-o` / `--local-dir` | Where to pull the `.tgz` |
| `--no-pull` | Leave archive only on the router |
| `--no-keep-remote` | Delete remote dir+tgz after a successful pull |

## What the archive includes

- Official `sysupgrade -b` tarball (LuCI / `sysupgrade -r`)
- Package lists, full UCI, overlay `etc` + custom scripts (`sync`, `sync-wh`, `ssh-dog`, …)
- Dropbear + `/root/.ssh` keys, `passwd`/`shadow`, cron, exports, init customs
- `RESTORE.md` with post-wipe steps

**Not** included: USB payload (`/mnt/sda1/nfs`, `wh`, logs) — that lives on the disk and survives a flash if the drive stays attached.

## Caveats

1. Needs working **SSH key** auth to the router (`BatchMode=yes`); password prompts will fail the script.
2. Overlay flash is small — always write the backup to **USB** (`/mnt/sda1`) unless you know otherwise.
3. Wi‑Fi PSK and SSH private keys are inside the archive; treat `~/backups/openwrt-backup-*.tgz` as secret.
4. Staged raw copies under `_staged/openwrt/u35wf/` are inspect-only; this package is the runnable backup tool.

## Restore

See `RESTORE.md` inside a generated backup directory (also summarized after each run).
