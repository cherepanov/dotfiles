#!/bin/ash
# Runs ON the Kimax. Staging tree: $STAGING (default /tmp/infra_replica)
# Optional INFRA_ROOT= prefix for characterization tests (empty on device).
set -e
STAGING="${STAGING:-/tmp/infra_replica}"
ENV_SRC="${STAGING}/infra_replica.env"
FILES="${STAGING}/files"
R="${INFRA_ROOT:-}"

[ -d "$FILES" ] || {
	echo "missing staging files at $FILES" >&2
	exit 1
}
[ -f "$ENV_SRC" ] || {
	echo "missing $ENV_SRC" >&2
	exit 1
}

. "$ENV_SRC"

echo "==> install infra_replica from $STAGING"

# Never leave a custom script at /usr/bin/sync (breaks sysupgrade)
if [ -f "$R/usr/bin/sync" ] && [ ! -L "$R/usr/bin/sync" ]; then
	echo "moving non-symlink /usr/bin/sync aside"
	mv "$R/usr/bin/sync" "$R/usr/bin/sync.rsync.bak.$$"
fi
mkdir -p "$R/bin" "$R/usr/bin"
# Prefer real busybox if present under prefix; else leave a marker symlink target
if [ -e "$R/bin/busybox" ] || [ -e /bin/busybox ]; then
	bb=/bin/busybox
	[ -e "$R/bin/busybox" ] && bb="$R/bin/busybox"
	ln -sfn "$bb" "$R/usr/bin/sync"
else
	# test root without busybox: still ensure sync is a symlink named marker
	ln -sfn /bin/busybox "$R/usr/bin/sync"
fi

mkdir -p "$R/usr/bin" "$R/usr/lib/infra_replica" "$R/etc/init.d" "$R/etc/crontabs"
cp -a "$FILES/usr/bin/." "$R/usr/bin/"
cp -a "$FILES/usr/lib/infra_replica/." "$R/usr/lib/infra_replica/"
# drop retired wrappers if present from older installs
rm -f "$R/usr/bin/sync-nfs" "$R/usr/bin/sync-wh"
chmod 755 "$R/usr/bin/sync-job" "$R/usr/bin/imperial_march_hdd.sh" "$R/usr/bin/ssh-dog" \
	"$R/usr/bin/nfs-watchdog.sh" "$R/usr/bin/mount-hdd.sh"
cp -a "$FILES/etc/init.d/ssh-dog" "$R/etc/init.d/ssh-dog"
cp -a "$FILES/etc/init.d/nfs-watchdog" "$R/etc/init.d/nfs-watchdog"
cp -a "$FILES/etc/init.d/mount-hdd" "$R/etc/init.d/mount-hdd"
chmod 755 "$R/etc/init.d/ssh-dog" "$R/etc/init.d/nfs-watchdog" "$R/etc/init.d/mount-hdd"
# staging rsync can preserve non-root uid from host
if [ -z "$R" ]; then
	chown root:root "$R/usr/bin/mount-hdd.sh" "$R/etc/init.d/mount-hdd" 2>/dev/null || \
		chown root:root /usr/bin/mount-hdd.sh /etc/init.d/mount-hdd 2>/dev/null || true
fi
[ -f "$FILES/etc/init.d/nfsd" ] && cp -a "$FILES/etc/init.d/nfsd" "$R/etc/init.d/nfsd" && chmod 755 "$R/etc/init.d/nfsd"

cp "$ENV_SRC" "$R/etc/infra_replica.env"
chmod 600 "$R/etc/infra_replica.env"

if [ "${INSTALL_EXPORTS:-1}" = 1 ] && [ -n "${EXPORTS_LINE:-}" ]; then
	printf '%s\n' "$EXPORTS_LINE" >"$R/etc/exports"
elif [ "${INSTALL_EXPORTS:-1}" = 1 ] && [ -f "$FILES/etc/exports" ]; then
	cp "$FILES/etc/exports" "$R/etc/exports"
fi

# packages (apk on 25.12+, opkg on 24.10) — skipped when INFRA_ROOT set (tests)
install_pkgs() {
	[ -z "$R" ] || return 0
	[ -n "${INFRA_APK_PACKAGES:-}" ] || return 0
	if command -v apk >/dev/null 2>&1; then
		apk add --allow-untrusted $INFRA_APK_PACKAGES 2>/dev/null || apk add $INFRA_APK_PACKAGES || true
	elif command -v opkg >/dev/null 2>&1; then
		opkg update 2>/dev/null || true
		opkg install $INFRA_APK_PACKAGES || true
	else
		echo "no apk/opkg; skip packages: $INFRA_APK_PACKAGES" >&2
	fi
}
install_pkgs

merge_cron() {
	[ "${INSTALL_CRON:-1}" = 1 ] || return 0
	frag="$FILES/etc/crontabs/infra_replica.fragment"
	[ -f "$frag" ] || return 0
	mkdir -p "$R/etc/crontabs"
	touch "$R/etc/crontabs/root"
	grep -vE '/usr/bin/sync-nfs|/usr/bin/sync-wh|/usr/bin/sync-job|/usr/bin/sync$|folders\.txt|infra_replica' "$R/etc/crontabs/root" >/tmp/crontab.root.new || true
	h18="${CRON_PIPELINE_HOUR:-${CRON_SYNC_ARCH_HOUR:-${CRON_SYNC_NFS_HOUR:-18}}}"
	{
		cat /tmp/crontab.root.new
		echo "0 ${h18} * * * /usr/bin/sync-job --pipeline"
	} >"$R/etc/crontabs/root"
	chmod 600 "$R/etc/crontabs/root"
	[ -z "$R" ] && /etc/init.d/cron restart 2>/dev/null || true
}
merge_cron

if [ -z "$R" ] && [ "${ENABLE_SSH_DOG:-0}" = 1 ]; then
	/etc/init.d/ssh-dog enable 2>/dev/null || true
	/etc/init.d/ssh-dog restart 2>/dev/null || /etc/init.d/ssh-dog start || true
fi
if [ -z "$R" ] && [ "${ENABLE_NFS_WATCHDOG:-0}" = 1 ]; then
	/etc/init.d/nfs-watchdog enable 2>/dev/null || true
	/etc/init.d/nfs-watchdog restart 2>/dev/null || /etc/init.d/nfs-watchdog start || true
fi
if [ -z "$R" ] && [ "${ENABLE_NFSD:-0}" = 1 ] && [ -x /etc/init.d/nfsd ]; then
	/etc/init.d/nfsd enable 2>/dev/null || true
	/etc/init.d/nfsd restart 2>/dev/null || true
fi
# USB HDD: always enable; start now so deploy remounts without reboot
if [ -z "$R" ] && [ "${ENABLE_MOUNT_HDD:-1}" = 1 ] && [ -x /etc/init.d/mount-hdd ]; then
	/etc/init.d/mount-hdd enable 2>/dev/null || true
	/etc/init.d/mount-hdd start 2>/dev/null || /usr/bin/mount-hdd.sh || true
fi

echo "==> done"
echo "    env: ${R}/etc/infra_replica.env"
echo "    bins: sync-job ssh-dog nfs-watchdog.sh mount-hdd.sh"
[ -z "$R" ] && command -v rsync >/dev/null && rsync --version | head -1 || true
ls -la "$R/usr/bin/sync"
