#!/bin/sh
# Wait for USB HDD, mount /mnt/sda1. XFS log replay on mount handles normal "dirty".
# Only if mount fails: xfs_repair -n, then xfs_repair, then remount.
# Env: HDD_DEVICE HDD_UUID HDD_MOUNT HDD_WAIT_SEC HDD_REPAIR_ZERO_LOG
set -e

ENV_FILE="${INFRA_ENV:-/etc/infra_replica.env}"
[ -f "$ENV_FILE" ] && . "$ENV_FILE"

DEV="${HDD_DEVICE:-/dev/sda1}"
UUID="${HDD_UUID:-13d37964-d4ee-4c65-ba91-9b058d01769a}"
MP="${HDD_MOUNT:-/mnt/sda1}"
WAIT="${HDD_WAIT_SEC:-90}"
ZERO_LOG="${HDD_REPAIR_ZERO_LOG:-0}"

log() {
	_msg=$*
	logger -t mount-hdd "$_msg" 2>/dev/null || true
	echo "mount-hdd: $_msg"
}

mounted_here() {
	grep -q " $MP " /proc/mounts 2>/dev/null
}

wait_device() {
	_i=0
	while [ "$_i" -lt "$WAIT" ]; do
		[ -b "$DEV" ] && return 0
		sleep 1
		_i=$((_i + 1))
	done
	return 1
}

ensure_xfs() {
	if ! grep -q '^xfs ' /proc/modules 2>/dev/null; then
		modprobe xfs 2>/dev/null || true
	fi
}

do_mount() {
	mkdir -p "$MP"
	if command -v block >/dev/null 2>&1; then
		# Ensure fstab entry can mount even if temporarily disabled — try device node.
		:
	fi
	if [ -n "$UUID" ]; then
		mount -t xfs -U "$UUID" "$MP" 2>/dev/null && return 0
	fi
	mount -t xfs "$DEV" "$MP" 2>/dev/null
}

repair() {
	if ! command -v xfs_repair >/dev/null 2>&1; then
		log "xfs_repair missing — cannot repair"
		return 1
	fi
	_out=/tmp/mount-hdd-xfs.n
	log "mount failed — checking $DEV (xfs_repair -n)"
	if xfs_repair -n "$DEV" >"$_out" 2>&1; then
		log "check reported clean; retry mount only"
		return 0
	fi
	log "dirty/errors — repairing (log $_out)"
	if xfs_repair "$DEV" >>"$_out" 2>&1; then
		log "repair ok"
		return 0
	fi
	if [ "$ZERO_LOG" = 1 ]; then
		log "repair failed — xfs_repair -L (last resort)"
		xfs_repair -L "$DEV" >>"$_out" 2>&1 || {
			log "ERROR: xfs_repair -L failed"
			return 1
		}
		log "zero-log repair ok"
		return 0
	fi
	log "ERROR: repair failed (set HDD_REPAIR_ZERO_LOG=1 for -L)"
	return 1
}

main() {
	if mounted_here; then
		log "already mounted $MP"
		exit 0
	fi
	log "waiting for $DEV (up to ${WAIT}s)"
	if ! wait_device; then
		log "ERROR: $DEV not present after ${WAIT}s"
		exit 1
	fi
	ensure_xfs

	# Prefer mount first: XFS replays dirty log in seconds (safe). Full xfs_repair
	# on multi-TB can block boot for hours — only if mount fails.
	log "mounting $DEV → $MP (log replay if dirty)"
	if do_mount; then
		log "mounted ok"
		df -h "$MP" 2>/dev/null | logger -t mount-hdd 2>/dev/null || true
		exit 0
	fi

	log "mount failed — unmount leftovers, then repair"
	umount "$MP" 2>/dev/null || true
	umount "$DEV" 2>/dev/null || true
	repair || exit 1
	log "remounting after repair"
	if do_mount; then
		log "mounted ok after repair"
		exit 0
	fi
	log "ERROR: mount failed after repair"
	exit 1
}

main "$@"
