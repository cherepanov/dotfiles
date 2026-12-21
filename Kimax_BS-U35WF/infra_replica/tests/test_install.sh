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
UART_HOST_USB=/media/ac/KIMAX
INFRA_STAGING=/tmp/should-not-ship
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|/mnt/sda1/nfs|split=0 log=/mnt/sda1/a.log lock=/var/run/a.lock"
ENABLE_SSH_DOG=0
INSTALL_CRON=1
INSTALL_EXPORTS=1
EXPORTS_LINE="/mnt/sda1 192.168.2.0/24(rw)"
SSH_KEY=/root/.ssh/id_rsa
CRON_FOLDERS_ROOT=/mnt/sda1/nfs
EOF

set +e
(cd "$work" && INFRA_STAGING="$work/.staging" ./install.sh pack) >"$TEST_TMP/pack.out" 2>&1
ec=$?
set -e
assert_eq "pack_exit" "0" "$ec"
assert_file "pack_staging_files" "$work/.staging/files/usr/bin/sync-job"
assert_file "pack_staging_remote" "$work/.staging/install-remote.sh"
assert_file "pack_staging_env" "$work/.staging/infra_replica.env"
assert_file "pack_tgz" "$work/infra_replica.tgz"
assert_grep "pack_env_has_jobs" "SYNC_JOBS=" "$work/.staging/infra_replica.env"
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
if grep -qE '^UART_HOST_USB=' "$work/.staging/infra_replica.env"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL pack_strips_UART_HOST_USB\n'
else
	PASS=$((PASS + 1))
	printf '  PASS pack_strips_UART_HOST_USB\n'
fi
if grep -qE '^INFRA_STAGING=' "$work/.staging/infra_replica.env"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL pack_strips_INFRA_STAGING\n'
else
	PASS=$((PASS + 1))
	printf '  PASS pack_strips_INFRA_STAGING\n'
fi
assert_file "pack_backoff_lib" "$work/.staging/files/usr/lib/infra_replica/backoff.sh"
assert_file "pack_common_lib" "$work/.staging/files/usr/lib/infra_replica/common.sh"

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
assert_file "remote_sync_job" "$root/usr/bin/sync-job"
assert_file "remote_imperial" "$root/usr/bin/imperial_march_hdd.sh"
assert_file "remote_jobs_lib" "$root/usr/lib/infra_replica/jobs.sh"
assert_file "remote_ssh_dog" "$root/usr/bin/ssh-dog"
assert_file "remote_nfs_wd" "$root/usr/bin/nfs-watchdog.sh"
assert_file "remote_env" "$root/etc/infra_replica.env"
assert_file "remote_backoff" "$root/usr/lib/infra_replica/backoff.sh"
assert_file "remote_common" "$root/usr/lib/infra_replica/common.sh"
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
assert_grep "remote_cron_pipeline" "sync-job --pipeline" "$root/etc/crontabs/root"
# exactly one sync-job cron line
_cron_n=$(grep -c 'sync-job' "$root/etc/crontabs/root" || true)
assert_eq "remote_cron_one_line" "1" "$_cron_n"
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

# --- install.sh falls back to tar when rsync path is not viable ---
assert_grep "install_tar_fallback" "rsync unavailable|tar czf" "$work/install.sh"
assert_grep "install_checks_remote_rsync" "command -v rsync" "$work/install.sh"

# --- setup-wh-host.sh present + bash -n ---
assert_file "setup_wh_host_script" "$PKG_DIR/setup-wh-host.sh"
set +e
bash -n "$PKG_DIR/setup-wh-host.sh"
ec=$?
set -e
assert_eq "setup_wh_host_syntax" "0" "$ec"
assert_grep "setup_wh_host_nologin" "nologin" "$PKG_DIR/setup-wh-host.sh"
assert_grep "setup_wh_host_authorized" "authorized_keys" "$PKG_DIR/setup-wh-host.sh"
assert_grep "setup_wh_host_fetch_as_sudo_user" "invoker known_hosts" "$PKG_DIR/setup-wh-host.sh"
assert_grep "setup_wh_host_fetch_runuser" "runuser -u" "$PKG_DIR/setup-wh-host.sh"
assert_grep "setup_wh_host_ssh_scrub" "ACL scrub: SSH private keys" "$PKG_DIR/setup-wh-host.sh"
assert_grep "setup_wh_host_ssh_pem" "name '\\*\\.pem'" "$PKG_DIR/setup-wh-host.sh"
assert_file "secrets_backup_script" "$PKG_DIR/wh-host/secrets-backup.sh"
assert_file "secrets_restore_script" "$PKG_DIR/wh-host/secrets-restore.sh"
assert_file "secrets_backup_list" "$PKG_DIR/wh-host/secrets-backup.list"
assert_file "etc_secrets_backup_script" "$PKG_DIR/wh-host/etc-secrets-backup.sh"
assert_file "etc_secrets_backup_list" "$PKG_DIR/wh-host/etc-secrets-backup.list"
assert_file "sync_log_grep_script" "$PKG_DIR/sync-log-grep.sh"
set +e
bash -n "$PKG_DIR/sync-log-grep.sh"
ec=$?
set -e
assert_eq "sync_log_grep_syntax" "0" "$ec"
assert_grep "sync_log_grep_hdd_logs" "rsync_sync_wh.log" "$PKG_DIR/sync-log-grep.sh"
set +e
bash -n "$PKG_DIR/wh-host/secrets-backup.sh"
ec=$?
set -e
assert_eq "secrets_backup_syntax" "0" "$ec"
set +e
bash -n "$PKG_DIR/wh-host/secrets-restore.sh"
ec=$?
set -e
assert_eq "secrets_restore_syntax" "0" "$ec"
set +e
bash -n "$PKG_DIR/wh-host/etc-secrets-backup.sh"
ec=$?
set -e
assert_eq "etc_secrets_backup_syntax" "0" "$ec"
assert_grep "setup_wh_host_secrets_cron" "infra_replica-secrets-backup" "$PKG_DIR/setup-wh-host.sh"
assert_grep "setup_wh_host_etc_secrets_cron" "infra_replica-etc-secrets-backup" "$PKG_DIR/setup-wh-host.sh"
assert_grep "secrets_backup_tar_T" "tar -C" "$PKG_DIR/wh-host/secrets-backup.sh"
assert_grep "secrets_backup_incremental" "secrets.snar" "$PKG_DIR/wh-host/secrets-backup.sh"
assert_grep "secrets_backup_tar_warn_ok" "tar_ec" "$PKG_DIR/wh-host/secrets-backup.sh"
assert_grep "setup_wh_host_secrets_restore" "secrets-restore.sh" "$PKG_DIR/setup-wh-host.sh"
assert_grep "etc_secrets_backup_tar_T" "tar -C /etc" "$PKG_DIR/wh-host/etc-secrets-backup.sh"
assert_grep "env_wh_home_yandex_excl" "yandex-browser" "$PKG_DIR/.env.example"
assert_grep "env_wh_etc_shadow_excl" "shadow" "$PKG_DIR/.env.example"
assert_file "mount_hdd_script" "$PKG_DIR/files/usr/bin/mount-hdd.sh"
assert_file "mount_hdd_init" "$PKG_DIR/files/etc/init.d/mount-hdd"
set +e
sh -n "$PKG_DIR/files/usr/bin/mount-hdd.sh"
ec=$?
set -e
assert_eq "mount_hdd_syntax" "0" "$ec"
assert_grep "mount_hdd_xfs_check" "xfs_repair -n" "$PKG_DIR/files/usr/bin/mount-hdd.sh"
assert_grep "mount_hdd_mount_first" "log replay if dirty" "$PKG_DIR/files/usr/bin/mount-hdd.sh"
assert_grep "install_mount_hdd" "mount-hdd" "$PKG_DIR/install-remote.sh"
assert_grep "env_xfs_fsck" "xfs-fsck" "$PKG_DIR/.env.example"

# smoke: incremental tar + restore
_sb_home=$TEST_TMP/sb_home
mkdir -p "$_sb_home/.ssh" "$_sb_home/.config"
printf 'secret-key\n' >"$_sb_home/.ssh/id_ed25519"
printf '.ssh/id_ed25519\n' >"$_sb_home/.config/secrets-backup.list"
HOME="$_sb_home" "$PKG_DIR/wh-host/secrets-backup.sh" >"$TEST_TMP/sb.out" 2>&1
_l0=$(ls -1 "$_sb_home"/Backups/secrets/secrets-L0-*.tar.gz 2>/dev/null | head -1)
assert_file "secrets_backup_l0" "$_l0"
assert_file "secrets_backup_snar" "$_sb_home/Backups/secrets/secrets.snar"
tar -tzf "$_l0" | grep -q 'id_ed25519'
assert_eq "secrets_backup_tar_lists_key" "0" "$?"
printf 'secret-key-v2\n' >"$_sb_home/.ssh/id_ed25519"
HOME="$_sb_home" "$PKG_DIR/wh-host/secrets-backup.sh" >"$TEST_TMP/sb2.out" 2>&1
_inc=$(ls -1 "$_sb_home"/Backups/secrets/secrets-inc-*.tar.gz 2>/dev/null | head -1)
assert_file "secrets_backup_inc" "$_inc"
mkdir -p "$_sb_home/etc_src"
printf 'root-secret\n' >"$_sb_home/etc_src/shadow"
tar -C "$_sb_home/etc_src" -czf "$_sb_home/Backups/secrets/etc-secrets.tar.gz" shadow
HOME="$_sb_home" "$PKG_DIR/wh-host/secrets-restore.sh" \
	"$_sb_home/Backups/secrets" "$_sb_home/restored" >"$TEST_TMP/sr.out" 2>&1
assert_eq "secrets_restore_key" "secret-key-v2" "$(cat "$_sb_home/restored/.ssh/id_ed25519")"
assert_eq "secrets_restore_etc" "root-secret" "$(cat "$_sb_home/restored/etc/shadow")"

summary test_install
