# Kimax_BS-U35WF

Host-side tools and firmware skill for the Kimax BS-U35WF (board `kimax,u35wf`). Not auto-installed — run after review.

## Layout

| Path | Purpose |
|------|---------|
| `backup/` | OpenWrt wipe-restore archive (`backup.sh` + algorithm + tests) |
| `backup.sh` | Symlink → `backup/backup.sh` |
| `BACKUP_ALGORITHM.md` | Symlink → `backup/ALGORITHM.md` |
| `infra_replica/` | Ground install of LAN sync/watchdog/NFS onto the Kimax |
| `postinstall/` | Replayable 25.12+/SNAPSHOT bring-up (`postinstall.sh` + `apply.sh`) |
| `tests/run.sh` | Run **both** characterization suites |
| `tests-backup` | Symlink → `backup/tests` |
| `tests-infra_replica` | Symlink → `infra_replica/tests` |
| `AGENTS.md` | Agent instructions for this package |
| `SKILL.md` | Agent skill: flash / recover / verify |
| `FIRMWARE.md` | Living field notes |
| `README.md` | This file |

Agents: follow `AGENTS.md` (load `SKILL.md` before OpenWrt work; run tests after each change).

## Router backup

```bash
~/dotfiles/Kimax_BS-U35WF/backup.sh
# details: backup/README.md
~/dotfiles/Kimax_BS-U35WF/backup/tests/run.sh
```

## Postinstall (after stock 25.12+ / SNAPSHOT flash)

```bash
# on router (USB or /etc/kimax), or from laptop once SSH works:
~/dotfiles/Kimax_BS-U35WF/postinstall/apply.sh -H root@192.168.2.37
# details: postinstall/README.md
```

## LAN infra (sync from LAN hosts → Kimax USB)

```bash
cd ~/dotfiles/Kimax_BS-U35WF/infra_replica
cp -n .env.example .env
./install.sh          # SSH, else UART
# on wh2 (backup@ host), once:
sudo ./setup-wh-host.sh
# details: infra_replica/README.md + ALGORITHM.md
./tests/run.sh
```

## All tests

```bash
~/dotfiles/Kimax_BS-U35WF/tests/run.sh
```
