# Kimax U35WF — firmware field notes

Living notes from real flash/recovery/speed work. Prefer updating this file over inventing new procedure.

## Hardware / roles

- Board: `kimax,u35wf` (Blueendless Kimax BS-U35WF), MediaTek **MT7620**, 16 MiB SPI flash, **128 MiB** RAM (U-Boot), 1× 100 M eth, SoC Wi‑Fi 2.4 GHz (`rt2800soc`).
- Typical use: **Wi‑Fi STA** to home AP (`wwan` DHCP → often `.36`), eth **`br-lan` 192.168.2.37/24**, USB 3.5″ disk XFS at `/mnt/sda1` (~3.6 T).
- UART: **57600 8N1**, device often `/dev/ttyUSB0`.

## Images

| Kind | Name pattern |
|------|----------------|
| Sysupgrade | `openwrt-<ver>-ramips-mt7620-kimax_u35wf-squashfs-sysupgrade.bin` |
| Initramfs | `openwrt-<ver>-ramips-mt7620-kimax_u35wf-initramfs-kernel.bin` |

Index: `https://downloads.openwrt.org/releases/<ver>/targets/ramips/mt7620/` (also SNAPSHOT under `/snapshots/…`).

Always keep last-green sysupgrade on USB beside the candidate. ASU (attended sysupgrade) images are larger and carry extra packages; stock release images need package reinstall (apk/opkg) after flash.

## Version experience (field)

| Track | Kernel (seen) | Outcome |
|-------|----------------|---------|
| 24.10.2 | 6.6.93 | Stable baseline; Wi‑Fi SCP ~9↓ / 21↑ Mbps |
| 24.10.5 | 6.6.119 | Good upgrade-with-config; USB faster; Wi‑Fi SCP ~unchanged |
| SNAPSHOT r39060-8e9e284c88 (2026-12-09) | **6.18.66** | Boots + STA associates; stock L3/USB broken until `postinstall/` (lan metric 100, wwan 10, `kmod-fs-xfs`); after script: WAN + USB OK |
| 25.12.6 | 6.12.112 | Boots with config; apk; needs XFS kmod + bridge/type/route fixes |

Do not treat SNAPSHOT as casual on this board without UART + rollback image staged (keep green image on laptop too — USB may be unreadable until XFS kmod is installed).

## Hard failure modes

1. **`/usr/bin/sync` custom script** — shadows busybox; sysupgrade stage2 can fail or behave oddly. Move aside; link busybox.
2. **`mtd` missing** — sysupgrade aborts (`mtd: not found`). Common on broken/partial SNAPSHOT roots. Restore binary (+ libubox) via UART; `base64` applet may be absent → Lua `require"mime".unb64`.
3. **`br-lan` NO_DEVICE** — UCI device must include `option type 'bridge'` (and `ports 'eth0'`). Without it, eth stays down after boot even though `network.lan` looks correct.
4. **Dual connected route on one subnet** — `lan` `.37` on `br-lan` + `wwan` `.36` on `phy0-sta0` both install `192.168.2.0/24`. Kernel often prefers `br-lan` (NO-CARRIER or wrong L2) → **100% ping loss** to gateway/LAN despite STA associated. Fix: drop `network.lan` from that subnet, or `ip route del 192.168.2.0/24 dev br-lan` (+ optionally `ip link set br-lan down`) for tests; force default via STA in `rc.local` if DHCP route flaps.
5. **Same MAC on `phy0-sta0` and `br-lan`** — ARP chaos on one L2. Set a local-admin MAC on eth/`br-lan` if both addresses stay on `192.168.2.0/24`.
6. **Wan-zone STA** — `wwan` in firewall `wan` with `input=REJECT` blocks inbound SSH to `.36` while ping may still work. Management over `.37` (lan) or temporarily ACCEPT wan input / flush nft for tests. AP **client isolation** also blocks laptop↔STA SSH even when wan input is ACCEPT.
7. **`authorized_keys`** — `/root/.ssh/authorized_keys` may be placeholder `your_public_key_here`; real keys live in `/etc/dropbear/authorized_keys`. Restore from backup after host-key regen.
8. **jffs2 first boot** — “overlay not fully initialized” + long erase is normal once; wait before rollback. Stock image also lacks **`kmod-fs-xfs`** (+ `kmod-fs-exportfs`) — USB UUID mount in fstab silently fails until those `.apk`s are installed (kmods path under `releases/<ver>/targets/ramips/mt7620/kmods/<ver-hash>/`).
9. **`backup.sh` + apk** — on 25.12+/SNAPSHOT, `sysupgrade -b` may call missing `opkg`; use apk package list or a backup path that tolerates no opkg. Host `scp` needs `-O` (no sftp-server on stock images).

## Backup / rollback

- Tool: `./backup.sh` in this package (USB + `~/backups/`).
- Rollback: UART or SSH `sysupgrade -v /mnt/sda1/<green>-kimax_u35wf-squashfs-sysupgrade.bin` (keep config unless overlay is trash).
- Green images used in-session: ASU `openwrt-24.10.5-091ab26953dd-…`, stock `openwrt-24.10.5-ramips-…`, `openwrt-25.12.6-ramips-…`.

## Speeds (256 MiB)

| Test | Method | 24.10.2 | 24.10.5 | 25.12.6 | SNAPSHOT r39060 |
|------|--------|---------|---------|---------|-----------------|
| USB write | dd+fsync | 6.2 MB/s | 16.0 MB/s | 23.3 MB/s | 19.2 MB/s |
| USB read | dd drop_caches | 6.2 MB/s | 17.1 MB/s | 21.3 MB/s | 17.9 MB/s |
| Wi‑Fi ↓ | SCP | 9.2 Mbps | 9.7 Mbps | — | 12.2 Mbps |
| Wi‑Fi ↑ | SCP | 21.4 Mbps | 22.0 Mbps | — | 18.3 Mbps |
| Wi‑Fi ↓ | HTTP | — | — | ~40–42 Mbps | — |
| Eth ↓ | HTTP | — | — | ~52 Mbps | — |
| Eth ↕ | SSH pipe | — | — | ~28–30 Mbps | — |

PHY often reports 150–270 MBit/s; application throughput is far lower (CPU, SSH, 100 M eth, STA path). Append new rows; note method when it differs.

## Useful commands

```bash
# backup (from laptop)
./backup.sh -H root@192.168.2.37

# UART raw (57600)
# python/termios or picocom /dev/ttyUSB0 -b 57600

# on router: sanity before sysupgrade
type mtd; type sync; ls -la /usr/bin/sync /sbin/mtd
ls -lh /mnt/sda1/openwrt-*-kimax_u35wf-squashfs-sysupgrade.bin

sysupgrade -v /mnt/sda1/openwrt-<ver>-ramips-mt7620-kimax_u35wf-squashfs-sysupgrade.bin
```
