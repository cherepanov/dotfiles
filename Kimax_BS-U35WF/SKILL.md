---
name: kimax-u35wf-openwrt
description: >-
  Flash, recover, and speed-check OpenWrt on Kimax BS-U35WF (kimax,u35wf /
  ramips mt7620). Use when upgrading or recovering this NAS, UART/sysupgrade
  work, Wi-Fi STA vs eth access, or measuring USB/Wi-Fi throughput on it.
---

# Kimax U35WF OpenWrt

Board `kimax,u35wf`. STA Wi-Fi is the usual uplink; eth is 100 M. USB XFS holds backups and firmware. Prefer facts in [FIRMWARE.md](FIRMWARE.md); update that file when reality changes.

## Before any flash

1. Run `./backup.sh -H root@192.168.2.37` (or `.36` if that SSH path works; script lives in `backup/`, parent symlink). Keep the `.tgz` on USB **and** `~/backups/`.
2. Stage on `/mnt/sda1/`: target `*-kimax_u35wf-squashfs-sysupgrade.bin`, matching `initramfs-kernel.bin`, and a known-good rollback image (last green).
3. Verify SHA256 against downloads.openwrt.org `sha256sums`.
4. Confirm `/sbin/mtd` exists and `/usr/bin/sync` is busybox (not the custom rsync wrapper). Fix before `sysupgrade` or stage2 aborts / hangs.
5. Prefer `sysupgrade` **with** config (`-v` image, no `-n`) unless the user wants a wipe.

## Access map

| Path | IP | Notes |
|------|-----|--------|
| Wi-Fi STA (`phy0-sta0` / `wwan`) | often `.36` DHCP | Primary uplink; wan-zone may block inbound SSH |
| Eth `br-lan` | static `.37` | Needs `option type 'bridge'` on the device section or br-lan never appears |
| UART | 57600 8N1 `/dev/ttyUSB0` | Recovery shell when L3 is dead |

Same MAC on eth+STA on one subnet breaks ARP; give `br-lan`/`eth0` a distinct local MAC if both must stay up. SSH from this laptop to `.36` often needs eth→AP→STA or wan input ACCEPT; AP client isolation blocks STA↔STA TCP.

## Flash / verify

1. `sysupgrade -v /mnt/sda1/<sysupgrade.bin>` over SSH if up; else UART.
2. Watch UART for `Writing from` → `Upgrade completed` → `Linux version …` matching the target (not the previous kernel).
3. First boot may rebuild jffs2 for ~1 min; wait for `wwan` / Wi-Fi before declaring failure.
4. Success = expected `/etc/openwrt_release`, SSH (usually `.37`), STA associated, USB mounted if XFS kmod present.
5. Failure / no L3 after several minutes → UART rollback with the staged green image (keep config if overlay still sane).

## Recovery (offline after bad image)

1. UART login. Fix PATH: `export PATH=/sbin:/bin:/usr/sbin:/usr/bin`.
2. If `mtd: not found`, restore `mtd` (+ `libubox` as needed) from a host-built bundle. Stock image may lack `base64` applet — use Lua `mime.unb64` or host-side decode.
3. Rename custom `/usr/bin/sync` out of the way; `ln -sf /bin/busybox /usr/bin/sync`.
4. `sysupgrade` from USB image. If USB unmounted mid-upgrade, image must already be under `/tmp` or remount first.
5. After return to green: restore `/etc/dropbear/authorized_keys` from backup if root key is placeholder `your_public_key_here`.

## Post-flash gotchas (25.12+)

- Run **`postinstall/postinstall.sh`** (or `postinstall/apply.sh` from the laptop) after stock flash — metrics, XFS, fstab, sync, wan input. Idempotent; see `postinstall/README.md`.
- Package manager is **apk**, not opkg. Host `scp` needs `-O` (no sftp-server).
- Stock image may lack `kmod-fs-xfs` — install `.apk` (+ `kmod-fs-exportfs`) then `mount -t xfs` / `block mount`.
- Dual connected route: `lan` + `wwan` on the same `/24` makes L3 look dead (traffic prefers `br-lan`). Prefer `network.lan.metric=100` / `wwan.metric=10` (what postinstall sets).
- `fw4 restart` after `nft flush ruleset` can error on missing table — `fw4`/`/etc/init.d/firewall restart` once table is gone; re-check `nft list ruleset`.

## Speed check

Same 256 MiB method as [FIRMWARE.md](FIRMWARE.md) § Speeds. Record new rows there when remeasuring.

## Maintain this skill

When a flash, recovery, or measurement finds a new fact, a better approach, or an outdated claim: edit `FIRMWARE.md` (and this file if the workflow changed) in the same session. Keep `backup.sh` / README in sync only if install or backup behaviour changed.
