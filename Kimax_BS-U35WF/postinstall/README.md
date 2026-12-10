# postinstall — SNAPSHOT / 25.12+ bring-up

Replayable fixes after a stock `sysupgrade` on Kimax U35WF (apk images).

## What it fixes

| Step | Why |
|------|-----|
| busybox `/usr/bin/sync` | Custom sync breaks next `sysupgrade` |
| `network.lan.metric=100`, `wwan.metric=10` | Same `/24` on `br-lan`+STA; without metrics L3 looks dead |
| Distinct `br-lan` MAC | Avoid ARP clash with STA |
| wan zone `input=ACCEPT` + `wwan` | SSH to STA IP |
| `kmod-fs-xfs` + `exportfs` | USB XFS not in stock image |
| fstab UUID mount | `/mnt/sda1` auto-mount |
| Copy self → `/etc/kimax/` + USB | Survive / re-run after next flash |

## On the router (after first boot + STA up)

```sh
sh /mnt/sda1/kimax-postinstall.sh
# or freshly pushed:
sh /tmp/kimax-postinstall.sh
```

## From the laptop

```bash
# need SSH to .36 (or .37 if eth cabled). scp uses -O.
~/dotfiles/Kimax_BS-U35WF/postinstall/apply.sh -H root@192.168.2.36
```

Chicken-egg: if L3 is dead after flash, UART once:

```sh
export PATH=/sbin:/bin:/usr/sbin:/usr/bin
ip route del 192.168.2.0/24 dev br-lan 2>/dev/null
# then apply.sh, or wget the script and sh it
```

Offline XFS: drop matching `kmod-fs-*.apk` into `/mnt/sda1/apk-cache/` (same kernel build).

## Not covered

`infra_replica` (NFS/sync-wh/ssh-dog) — run `infra_replica/install.sh` after this.
