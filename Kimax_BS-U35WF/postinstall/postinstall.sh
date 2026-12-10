#!/bin/sh
# Kimax U35WF - post-sysupgrade bring-up (25.12+ / SNAPSHOT, apk).
# Idempotent. Run ON the router after first boot (ash/busybox).
# Fixes: busybox sync, dual lan+wwan route metrics, XFS USB, wan SSH input.
set -e
export PATH=/sbin:/bin:/usr/sbin:/usr/bin

LAN_IP="${LAN_IP:-192.168.2.37}"
LAN_MASK="${LAN_MASK:-255.255.255.0}"
LAN_METRIC="${LAN_METRIC:-100}"
WWAN_METRIC="${WWAN_METRIC:-10}"
BR_MAC="${BR_MAC:-22:1a:8e:b6:cd:bc}"
USB_UUID="${USB_UUID:-13d37964-d4ee-4c65-ba91-9b058d01769a}"
USB_MNT="${USB_MNT:-/mnt/sda1}"
APK_CACHE="${APK_CACHE:-$USB_MNT/apk-cache}"
SELF_DST="${SELF_DST:-/etc/kimax/postinstall.sh}"

log() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# --- sync must be busybox (custom sync breaks sysupgrade stage2) ---
fix_sync() {
	if [ -e /usr/bin/sync ] && [ ! -L /usr/bin/sync ]; then
		log "==> moving non-symlink /usr/bin/sync aside"
		mv /usr/bin/sync "/usr/bin/sync.rsync.bak.$$"
	fi
	ln -sfn /bin/busybox /usr/bin/sync
}

# --- immediate L3 so apk/wget work before netifd reload ---
# Dual connected 192.168.2.0/24 (br-lan + phy0-sta0): give STA the lower metric.
# Keep br-lan route (higher metric) so eth .37 still works when cabled.
runtime_prefer_sta() {
	log "==> runtime: STA metric $WWAN_METRIC, lan metric $LAN_METRIC"
	if ip link show phy0-sta0 >/dev/null 2>&1; then
		ip route replace 192.168.2.0/24 dev phy0-sta0 metric "$WWAN_METRIC" 2>/dev/null || true
	fi
	if ip link show br-lan >/dev/null 2>&1; then
		ip route replace 192.168.2.0/24 dev br-lan metric "$LAN_METRIC" 2>/dev/null || true
	fi
}

# --- durable UCI: metrics + bridge MAC + firewall wan input ---
fix_network_uci() {
	log "==> UCI network / firewall"
	command -v uci >/dev/null || die "uci missing"

	# br-lan device: bridge + distinct MAC (avoid STA MAC clash)
	dev=
	for s in $(uci -q show network | sed -n "s/^\(network\.[^=]*\)\.name='br-lan'$/\1/p"); do
		dev=$s
		break
	done
	if [ -n "$dev" ]; then
		uci -q set "$dev.type=bridge"
		uci -q set "$dev.ports=eth0"
		uci -q set "$dev.macaddr=$BR_MAC"
	else
		uci -q add network device >/dev/null
		uci -q set network.@device[-1].name='br-lan'
		uci -q set network.@device[-1].type='bridge'
		uci -q set network.@device[-1].ports='eth0'
		uci -q set network.@device[-1].macaddr="$BR_MAC"
	fi

	uci -q set network.lan=interface
	uci -q set network.lan.device='br-lan'
	uci -q set network.lan.proto='static'
	uci -q set network.lan.ipaddr="$LAN_IP"
	uci -q set network.lan.netmask="$LAN_MASK"
	uci -q set network.lan.metric="$LAN_METRIC"
	uci -q delete network.lan.gateway 2>/dev/null || true

	uci -q set network.wwan=interface
	uci -q set network.wwan.proto='dhcp'
	uci -q set network.wwan.metric="$WWAN_METRIC"

	# wan zone must include wwan; allow inbound SSH/mgmt on STA
	wz=
	for s in $(uci -q show firewall | sed -n "s/^\(firewall\.[^=]*\)\.name='wan'$/\1/p"); do
		wz=$s
		break
	done
	if [ -n "$wz" ]; then
		uci -q delete "$wz.network" 2>/dev/null || true
		uci -q add_list "$wz.network=wan"
		uci -q add_list "$wz.network=wan6"
		uci -q add_list "$wz.network=wwan"
		uci -q set "$wz.input=ACCEPT"
		uci -q set "$wz.output=ACCEPT"
	fi

	uci commit network
	uci commit firewall
}

reload_net() {
	log "==> reload network + firewall"
	/etc/init.d/network reload 2>/dev/null || true
	# give STA a moment after reload
	i=0
	while [ "$i" -lt 30 ]; do
		if ip -4 addr show phy0-sta0 2>/dev/null | grep -q 'inet '; then
			break
		fi
		i=$((i + 1))
		sleep 1
	done
	runtime_prefer_sta
	/etc/init.d/firewall reload 2>/dev/null || true
}

# --- XFS kmods (stock image lacks them) ---
install_xfs() {
	if lsmod 2>/dev/null | grep -q '^xfs '; then
		log "==> xfs already loaded"
		return 0
	fi
	log "==> install kmod-fs-xfs (+ exportfs)"
	if command -v apk >/dev/null 2>&1; then
		# Prefer online feeds (SNAPSHOT ABI changes often).
		if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 3 8.8.8.8 >/dev/null 2>&1; then
			apk update 2>/dev/null || true
			apk add kmod-fs-exportfs kmod-fs-xfs || apk add --allow-untrusted kmod-fs-exportfs kmod-fs-xfs
		elif [ -d "$APK_CACHE" ]; then
			# Offline: same-build .apk files dropped on USB
			set -- "$APK_CACHE"/kmod-fs-exportfs*.apk "$APK_CACHE"/kmod-fs-xfs*.apk
			[ -f "$1" ] && [ -f "$2" ] || die "no network and no apks in $APK_CACHE"
			apk add --allow-untrusted "$1" "$2"
		else
			die "cannot install xfs: no WAN and no $APK_CACHE"
		fi
	elif command -v opkg >/dev/null 2>&1; then
		opkg update 2>/dev/null || true
		opkg install kmod-fs-exportfs kmod-fs-xfs
	else
		die "no apk/opkg"
	fi
	# ensure modules loaded
	kmodloader 2>/dev/null || true
	lsmod | grep -q '^xfs ' || die "xfs module not loaded"
}

# --- fstab + mount USB ---
fix_fstab_mount() {
	log "==> fstab + mount $USB_MNT"
	mkdir -p "$USB_MNT"
	if ! uci -q show fstab | grep -q "$USB_UUID"; then
		uci -q set fstab.global=global
		uci -q set fstab.global.anon_swap='0'
		uci -q set fstab.global.anon_mount='0'
		uci -q set fstab.global.auto_swap='1'
		uci -q set fstab.global.auto_mount='1'
		uci -q set fstab.global.delay_root='5'
		uci add fstab mount >/dev/null
		uci -q set fstab.@mount[-1].target="$USB_MNT"
		uci -q set fstab.@mount[-1].uuid="$USB_UUID"
		uci -q set fstab.@mount[-1].enabled='1'
		uci commit fstab
	else
		# ensure enabled
		for s in $(uci -q show fstab | sed -n "s/^\(fstab\.[^=]*\)\.uuid='$USB_UUID'$/\1/p"); do
			uci -q set "$s.enabled=1"
			uci -q set "$s.target=$USB_MNT"
		done
		uci commit fstab
	fi
	block mount 2>/dev/null || true
	if ! mount | grep -q " on $USB_MNT "; then
		[ -b /dev/sda1 ] || die "/dev/sda1 missing"
		mount -t xfs /dev/sda1 "$USB_MNT" || die "xfs mount failed"
	fi
}

# --- persist this script for next flash / manual re-run ---
persist_self() {
	log "==> persist postinstall under /etc/kimax"
	mkdir -p /etc/kimax
	if [ -f "$0" ] && [ "$0" != "$SELF_DST" ]; then
		cp -a "$0" "$SELF_DST" 2>/dev/null || cat "$0" >"$SELF_DST"
		chmod 755 "$SELF_DST"
	fi
	# also keep a copy on USB when mounted
	if mount | grep -q " on $USB_MNT "; then
		cp -a "$SELF_DST" "$USB_MNT/kimax-postinstall.sh" 2>/dev/null || true
		chmod 755 "$USB_MNT/kimax-postinstall.sh" 2>/dev/null || true
	fi
	if [ -f /etc/sysupgrade.conf ] && ! grep -q '^/etc/kimax/' /etc/sysupgrade.conf 2>/dev/null; then
		printf '\n# kimax postinstall\n/etc/kimax/\n' >>/etc/sysupgrade.conf
	fi
}

# --- one runnable check ---
self_check() {
	log "==> self-check"
	[ -L /usr/bin/sync ] || die "sync not symlink"
	readlink /usr/bin/sync | grep -q busybox || die "sync not busybox"
	lsmod | grep -q '^xfs ' || die "xfs not loaded"
	mount | grep -q " on $USB_MNT " || die "$USB_MNT not mounted"
	metric_lan=$(uci -q get network.lan.metric || true)
	[ "$metric_lan" = "$LAN_METRIC" ] || die "lan.metric want $LAN_METRIC got $metric_lan"
	ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1 || ping -c 1 -W 3 8.8.8.8 >/dev/null 2>&1 ||
		die "no WAN ping (STA up?)"
	log "OK: sync=busybox xfs=loaded usb=$USB_MNT wan=up lan.metric=$metric_lan"
}

main() {
	log "==> kimax postinstall $(date -u 2>/dev/null || true)"
	fix_sync
	runtime_prefer_sta
	fix_network_uci
	reload_net
	install_xfs
	fix_fstab_mount
	persist_self
	self_check
}

main "$@"
