# Router backup algorithm (characterization baseline)

Source of truth for `backup/backup.sh` before refactor. Shell tests under `backup/tests/` must stay green when logic moves; update this doc in the same change when behavior changes intentionally.

Parent link: `Kimax_BS-U35WF/BACKUP_ALGORITHM.md` → this file.

---

## `backup.sh` — OpenWrt wipe-restore archive (host → Kimax)

**Role:** SSH to the router, build a dated tree + `.tgz` under `REMOTE_BASE`, optionally pull/extract locally.

### Inputs

| Source | Variables / flags |
|--------|-------------------|
| Env | `OPENWRT_HOST`, `OPENWRT_REMOTE_BASE`, `OPENWRT_LOCAL_DIR` |
| Flags | `-H/--host`, `-r/--remote-base`, `-o/--local-dir`, `--no-pull`, `--no-keep-remote`, `-h/--help` |
| Defaults | `root@192.168.2.36`, `/mnt/sda1`, `${HOME}/backups`, pull=1, keep_remote=1 |

### Host flow

```
parse flags
need ssh, scp, tar
SSH probe: board_name + /etc/openwrt_release
  └─ fail unless DISTRIB_ID='OpenWrt'
remote ash job (heredoc via ssh sh -s) → prints STAMP on stdout (last line)
if PULL:
  scp remote .tgz → LOCAL_DIR
  tar extract beside it
  if !KEEP_REMOTE: ssh rm remote dir + tgz
else:
  print remote-only paths
```

### Remote job (ash, `set -e`)

1. `STAMP=YYYYMMDD-HHMMSS`, `BDIR=$REMOTE_BASE/openwrt-backup-$STAMP`
2. mkdir: `sysupgrade`, `packages`, `overlay-etc`, `custom`, `uci`, `ssh/{root,dropbear}`, `meta`
3. `meta/system.txt` — board, model, release, uname, date -u, ip -4, df, mount
4. `sysupgrade -b` → `sysupgrade/backup-$STAMP.tar.gz`
5. packages: `opkg list-installed` (+ names), overlay control names (best-effort)
6. UCI: copy `/etc/config/*`, `uci export`
7. overlay tarball of `etc usr/bin root www` (fallback: `etc` only)
8. **Explicit custom copy** if present: historical sync scripts, init.d, hotplug, exports, crontab, rc.local, sysupgrade.conf, `/root/88.sh`
9. **Overlay usr/bin sweep:** known names always; other files only if shebang
10. SSH material: `/root/.ssh`, `/etc/dropbear`, passwd/shadow/group
11. meta: rc.d, init.d listing, crontab -l
12. write `RESTORE.md`
13. `meta/MANIFEST.txt` = sorted `find` of tree
14. `tar -C REMOTE_BASE -czf …/$STAMP.tgz openwrt-backup-$STAMP`
15. print `STAMP`

**Not archived:** USB payload (`/mnt/sda1/nfs`, `wh`, logs).

### Exit / edge cases

| Case | Result |
|------|--------|
| unknown flag | usage, exit 1 |
| `--help` | usage, exit 0 |
| missing ssh/scp/tar | exit 1 |
| probe not OpenWrt | exit 1 |
| remote `set -e` failure | SSH non-zero → host aborts (`set -e`) |
| `--no-pull` | leave remote; no scp |
| pull + `--no-keep-remote` | delete remote dir+tgz after scp |
| pull + keep (default) | remote retained |

---

## Test map

| Suite | Covers |
|-------|--------|
| `tests/test_backup_sh.sh` | flags, probe fail/pass, pull / no-pull / no-keep-remote |
| `tests/run.sh` | runs this package |

Fakes: `tests/lib.sh` — stub `ssh`/`scp` controlled by `$TEST_TMP/fake_state`.

LAN sync/install characterization lives in `../infra_replica/ALGORITHM.md` + `../infra_replica/tests/`.
