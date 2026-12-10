#!/usr/bin/env bash
# Full OpenWrt config backup for Kimax BS-U35WF (kimax,u35wf).
# Run on a machine that can SSH to the router. Requires: ssh, scp, tar.
set -euo pipefail

SCRIPT_PATH=$(readlink -f "${BASH_SOURCE[0]}")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")

# --- defaults (override via env or flags) ---
HOST="${OPENWRT_HOST:-root@192.168.2.36}"
REMOTE_BASE="${OPENWRT_REMOTE_BASE:-/mnt/sda1}"
LOCAL_DIR="${OPENWRT_LOCAL_DIR:-${HOME}/backups}"
PULL=1
KEEP_REMOTE=1

usage() {
	cat <<EOF
Usage: $(basename "$SCRIPT_PATH") [options]

  Full wipe-restore backup of Kimax BS-U35WF OpenWrt config + customs.
  Writes on-router under REMOTE_BASE and optionally pulls a .tgz locally.

Options:
  -H, --host HOST       SSH target (default: ${HOST})
  -r, --remote-base DIR On-router parent dir (default: ${REMOTE_BASE})
  -o, --local-dir DIR   Local pull directory (default: ${LOCAL_DIR})
  --no-pull             Leave archive only on the router
  --no-keep-remote      Delete remote dir+tgz after a successful pull
  -h, --help            Show this help

Env: OPENWRT_HOST, OPENWRT_REMOTE_BASE, OPENWRT_LOCAL_DIR
EOF
}

while [ $# -gt 0 ]; do
	case $1 in
	-H | --host)
		HOST=$2
		shift 2
		;;
	-r | --remote-base)
		REMOTE_BASE=$2
		shift 2
		;;
	-o | --local-dir)
		LOCAL_DIR=$2
		shift 2
		;;
	--no-pull)
		PULL=0
		shift
		;;
	--no-keep-remote)
		KEEP_REMOTE=0
		shift
		;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		echo "Unknown option: $1" >&2
		usage >&2
		exit 1
		;;
	esac
done

need_cmd() {
	command -v "$1" >/dev/null 2>&1 || {
		echo "missing command: $1" >&2
		exit 1
	}
}

need_cmd ssh
need_cmd scp
need_cmd tar

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST")

echo "==> probing ${HOST}"
"${SSH[@]}" 'cat /tmp/sysinfo/board_name; cat /etc/openwrt_release' >/tmp/openwrt-probe.$$
BOARD=$(head -1 /tmp/openwrt-probe.$$)
grep -q "DISTRIB_ID='OpenWrt'" /tmp/openwrt-probe.$$ || {
	echo "target does not look like OpenWrt" >&2
	rm -f /tmp/openwrt-probe.$$
	exit 1
}
rm -f /tmp/openwrt-probe.$$
echo "    board: ${BOARD}"

# Remote work runs under ash (no bash on OpenWrt).
# shellcheck disable=SC2087
REMOTE_OUT=$("${SSH[@]}" "sh -s" <<REMOTE
set -e
STAMP=\$(date +%Y%m%d-%H%M%S)
BDIR="${REMOTE_BASE}/openwrt-backup-\${STAMP}"
mkdir -p "\$BDIR/sysupgrade" "\$BDIR/packages" "\$BDIR/overlay-etc" \
	"\$BDIR/custom" "\$BDIR/uci" "\$BDIR/ssh/root" "\$BDIR/ssh/dropbear" "\$BDIR/meta"

{
	echo "board: \$(cat /tmp/sysinfo/board_name 2>/dev/null)"
	echo "model: \$(cat /tmp/sysinfo/model 2>/dev/null)"
	cat /etc/openwrt_release
	echo "---"
	uname -a
	echo "---"
	date -u
	echo "---"
	ip -4 addr
	echo "---"
	df -h
	echo "---"
	mount
} > "\$BDIR/meta/system.txt"

sysupgrade -b "\$BDIR/sysupgrade/backup-\${STAMP}.tar.gz"

opkg list-installed > "\$BDIR/packages/list-installed.txt"
opkg list-installed | awk '{print \$1}' > "\$BDIR/packages/names.txt"
ls /overlay/upper/usr/lib/opkg/info/*.control 2>/dev/null \
	| sed 's|.*/||;s|\.control\$||' | sort -u > "\$BDIR/packages/overlay-packages.txt" || true

cp /etc/config/* "\$BDIR/uci/" 2>/dev/null || true
uci export > "\$BDIR/uci/uci-export.txt" 2>/dev/null || true

cd /overlay/upper
tar -czf "\$BDIR/overlay-etc/overlay-upper-etc-usrbin.tgz" etc usr/bin root www 2>/dev/null \
	|| tar -czf "\$BDIR/overlay-etc/overlay-upper-etc-usrbin.tgz" etc

for f in \\
	/usr/bin/sync /usr/bin/sync-wh /usr/bin/nfs-watchdog.sh /usr/bin/ssh-dog \\
	/usr/bin/ssh-watchdog.sh \\
	/etc/init.d/ssh-watch /etc/init.d/ssh-watchdog /etc/init.d/nfsd /etc/init.d/nfs-watchdog \\
	/etc/hotplug.d/usb/20-mjpg-streamer \\
	/etc/exports /etc/crontabs/root /etc/rc.local /etc/sysupgrade.conf \\
	/root/88.sh
do
	[ -e "\$f" ] || continue
	dest="\$BDIR/custom\$(dirname "\$f")"
	mkdir -p "\$dest"
	cp -a "\$f" "\$dest/"
done

if [ -d /overlay/upper/usr/bin ]; then
	for f in /overlay/upper/usr/bin/*; do
		[ -f "\$f" ] || continue
		rel="\${f#/overlay/upper}"
		# customs only: shell scripts + known names (skip opkg binaries)
		case "\$rel" in
		*/sync|*/sync-wh|*/nfs-watchdog.sh|*/ssh-dog|*/ssh-watchdog.sh) ;;
		*)
			head -1 "\$rel" 2>/dev/null | grep -q '^#!' || continue
			;;
		esac
		dest="\$BDIR/custom\$(dirname "\$rel")"
		mkdir -p "\$dest"
		cp -a "\$rel" "\$dest/" 2>/dev/null || true
	done
fi

cp -a /root/.ssh/. "\$BDIR/ssh/root/" 2>/dev/null || true
cp -a /etc/dropbear/. "\$BDIR/ssh/dropbear/" 2>/dev/null || true
cp -a /etc/passwd /etc/shadow /etc/group "\$BDIR/ssh/" 2>/dev/null || true

ls /etc/rc.d/ > "\$BDIR/meta/rc.d.txt"
ls -la /etc/init.d/ > "\$BDIR/meta/init.d.txt"
crontab -l > "\$BDIR/meta/crontab.txt" 2>/dev/null || true

cat > "\$BDIR/RESTORE.md" << 'EOF'
# OpenWrt restore after full wipe — Kimax BS-U35WF

Device: kimax,u35wf (Kimax BS-U35WF / U35WF)
Firmware baseline: OpenWrt 24.10.x (ramips/mt7620)

## Contents

| Path | Purpose |
|------|---------|
| \`sysupgrade/backup-*.tar.gz\` | Official OpenWrt config (\`sysupgrade -r\` / LuCI restore) |
| \`packages/\` | Installed package lists |
| \`uci/\` | Raw \`/etc/config/*\` + \`uci export\` |
| \`overlay-etc/\` | Overlay etc + usr/bin + root + www |
| \`custom/\` | Explicit custom scripts / init / cron / exports |
| \`ssh/\` | Dropbear host keys, authorized_keys, root SSH keys, passwd/shadow |
| \`meta/\` | Board, IPs, mounts, services snapshot |

USB data under \`/mnt/sda1\` (e.g. nfs/, wh/) is **not** in this archive.

## Restore order

1. Flash OpenWrt 24.10.x for \`ramips/mt7620\` / Kimax U35WF (first boot often 192.168.1.1).
2. Restore config:
   \`\`\`sh
   scp sysupgrade/backup-*.tar.gz root@192.168.1.1:/tmp/
   ssh root@192.168.1.1 'sysupgrade -r /tmp/backup-XXXX.tar.gz && reboot'
   \`\`\`
   After restore, expect STA ~192.168.2.36 and/or LAN 192.168.2.37.
3. Reinstall packages (\`opkg update\` then install from \`packages/list-installed.txt\` /
   \`overlay-packages.txt\`). Typical customs:
   block-mount, kmod-fs-xfs, kmod-usb-storage, nfs-kernel-server, rsync,
   mjpg-streamer*, luci-ssl, prometheus-node-exporter-lua*, sshpass, nano, mc.
4. Copy customs not covered by sysupgrade (\`sync-wh\`, \`ssh-dog\`, keys):
   \`\`\`sh
   scp custom/usr/bin/sync-wh custom/usr/bin/ssh-dog root@ROUTER:/usr/bin/
   scp -r ssh/root/. root@ROUTER:/root/.ssh/
   chmod 700 /root/.ssh && chmod 600 /root/.ssh/*
   \`\`\`
5. \`block mount\`; enable/start nfsd + mjpg-streamer; check \`crontab -l\`.

## Notes

- \`/etc/init.d/ssh-watchdog\` may reference missing \`ssh-watchdog.sh\`; live script is often \`/usr/bin/ssh-dog\`.
- fstab UUID for \`/mnt/sda1\` was \`13d37964-d4ee-4c65-ba91-9b058d01769a\` on the reference box.
EOF

( cd "\$BDIR" && find . -type f | sort > "\$BDIR/meta/MANIFEST.txt" )
tar -C "${REMOTE_BASE}" -czf "${REMOTE_BASE}/openwrt-backup-\${STAMP}.tgz" "openwrt-backup-\${STAMP}"
ls -lh "${REMOTE_BASE}/openwrt-backup-\${STAMP}.tgz" >&2
printf '%s\n' "\$STAMP"
REMOTE
)

STAMP=$(echo "$REMOTE_OUT" | tail -1)
REMOTE_DIR="${REMOTE_BASE}/openwrt-backup-${STAMP}"
REMOTE_TGZ="${REMOTE_BASE}/openwrt-backup-${STAMP}.tgz"

echo "==> remote archive: ${REMOTE_TGZ}"

if [ "$PULL" -eq 1 ]; then
	mkdir -p "$LOCAL_DIR"
	LOCAL_TGZ="${LOCAL_DIR}/openwrt-backup-${STAMP}.tgz"
	echo "==> pulling to ${LOCAL_TGZ}"
	scp -o BatchMode=yes -o ConnectTimeout=15 "${HOST}:${REMOTE_TGZ}" "$LOCAL_TGZ"
	echo "==> extracting under ${LOCAL_DIR}/openwrt-backup-${STAMP}"
	tar -xzf "$LOCAL_TGZ" -C "$LOCAL_DIR"
	if [ "$KEEP_REMOTE" -eq 0 ]; then
		echo "==> removing remote copy"
		"${SSH[@]}" "rm -rf '${REMOTE_DIR}' '${REMOTE_TGZ}'"
	fi
	echo "done: ${LOCAL_TGZ}"
	echo "      ${LOCAL_DIR}/openwrt-backup-${STAMP}/"
	echo "      see RESTORE.md inside"
else
	echo "done (remote only): ${REMOTE_TGZ}"
	echo "                    ${REMOTE_DIR}/"
fi
