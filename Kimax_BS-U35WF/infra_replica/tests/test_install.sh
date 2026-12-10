#!/usr/bin/env bash
# Characterization: install.sh pack + install-remote into INFRA_ROOT.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_install ---\n'

# --- pack builds staging + tgz; strips host-only keys from device env ---
fake_state_init
work=$TEST_TMP/infra_work
mkdir -p "$work"
# use a throwaway copy of the package so we don't dirty the real .env/.staging
cp -a "$PKG_DIR/files" "$work/files"
cp -a "$PKG_DIR/install-remote.sh" "$work/install-remote.sh"
cp -a "$PKG_DIR/install.sh" "$work/install.sh"
cp -a "$PKG_DIR/.env.example" "$work/.env.example"
cat >"$work/.env" <<EOF
OPENWRT_HOST=root@192.168.2.99
UART_DEVICE=/dev/ttyUSB9
UART_BAUD=57600
UART_USB_TGZ=/mnt/sda1/infra_replica.tgz
ARCH_REMOTE_HOST=192.168.2.88
WH_REMOTE_HOST=192.168.2.73
ENABLE_SSH_DOG=0
INSTALL_CRON=1
INSTALL_EXPORTS=1
EXPORTS_LINE="/mnt/sda1 192.168.2.0/24(rw)"
SSH_KEY=/root/.ssh/id_rsa
EOF

set +e
(cd "$work" && INFRA_STAGING="$work/.staging" ./install.sh pack) >"$TEST_TMP/pack.out" 2>&1
ec=$?
set -e
assert_eq "pack_exit" "0" "$ec"
assert_file "pack_staging_files" "$work/.staging/files/usr/bin/sync-nfs"
assert_file "pack_staging_remote" "$work/.staging/install-remote.sh"
assert_file "pack_staging_env" "$work/.staging/infra_replica.env"
assert_file "pack_tgz" "$work/infra_replica.tgz"
assert_grep "pack_env_has_arch" "ARCH_REMOTE_HOST=192.168.2.88" "$work/.staging/infra_replica.env"
# host-only keys must not appear as assignments
if grep -qE '^OPENWRT_HOST=' "$work/.staging/infra_replica.env"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL pack_strips_OPENWRT_HOST\n'
else
	PASS=$((PASS + 1))
	printf '  PASS pack_strips_OPENWRT_HOST\n'
fi
if grep -qE '^UART_DEVICE=' "$work/.staging/infra_replica.env"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL pack_strips_UART_DEVICE\n'
else
	PASS=$((PASS + 1))
	printf '  PASS pack_strips_UART_DEVICE\n'
fi

# --- install-remote into fake root ---
root=$TEST_TMP/root
mkdir -p "$root/usr/bin" "$root/bin"
# non-symlink sync to exercise move-aside
echo '#!/bin/sh' >"$root/usr/bin/sync"
echo 'fake-rsync-sync' >>"$root/usr/bin/sync"
chmod +x "$root/usr/bin/sync"
# prior cron noise
mkdir -p "$root/etc/crontabs"
echo '0 1 * * * /usr/bin/sync' >"$root/etc/crontabs/root"
echo '0 2 * * * echo keepme' >>"$root/etc/crontabs/root"

set +e
STAGING="$work/.staging" INFRA_ROOT="$root" dash "$work/install-remote.sh" >"$TEST_TMP/remote.out" 2>&1
ec=$?
set -e
assert_eq "remote_install_exit" "0" "$ec"
assert_file "remote_sync_nfs" "$root/usr/bin/sync-nfs"
assert_file "remote_sync_wh" "$root/usr/bin/sync-wh"
assert_file "remote_ssh_dog" "$root/usr/bin/ssh-dog"
assert_file "remote_nfs_wd" "$root/usr/bin/nfs-watchdog.sh"
assert_file "remote_env" "$root/etc/infra_replica.env"
assert_file "remote_exports" "$root/etc/exports"
assert_file "remote_init_ssh" "$root/etc/init.d/ssh-dog"
# sync must be symlink now
if [ -L "$root/usr/bin/sync" ]; then
	PASS=$((PASS + 1))
	printf '  PASS remote_sync_is_symlink\n'
else
	FAIL=$((FAIL + 1))
	printf '  FAIL remote_sync_is_symlink\n'
fi
assert_grep "remote_cron_nfs" "sync-nfs" "$root/etc/crontabs/root"
assert_grep "remote_cron_wh" "sync-wh" "$root/etc/crontabs/root"
assert_grep "remote_cron_kept" "keepme" "$root/etc/crontabs/root"
# old /usr/bin/sync cron line dropped
if grep -qE '/usr/bin/sync$' "$root/etc/crontabs/root"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL remote_cron_dropped_old_sync\n'
else
	PASS=$((PASS + 1))
	printf '  PASS remote_cron_dropped_old_sync\n'
fi

# --- missing staging fails ---
set +e
STAGING="$TEST_TMP/missing" INFRA_ROOT="$root" dash "$INSTALL_REMOTE" >"$TEST_TMP/miss.out" 2>&1
ec=$?
set -e
assert_eq "remote_missing_staging" "1" "$ec"

summary test_install
