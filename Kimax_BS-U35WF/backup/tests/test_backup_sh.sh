#!/usr/bin/env bash
# Characterization: backup.sh host paths.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_backup_sh ---\n'

# --- help / unknown ---
fake_state_init
set +e
"$BACKUP_SH" --help >"$TEST_TMP/help.txt" 2>&1
ec=$?
set -e
assert_eq "help_exit" "0" "$ec"
assert_grep "help_text" "Usage:" "$TEST_TMP/help.txt"

set +e
"$BACKUP_SH" --nope >/dev/null 2>&1
ec=$?
set -e
assert_eq "unknown_flag_exit" "1" "$ec"

# --- probe rejects non-OpenWrt ---
fake_state_init
fake_set ssh_mode not_openwrt
set +e
"$BACKUP_SH" -H root@192.168.2.99 -r /mnt/sda1 -o "$TEST_TMP/local" >/dev/null 2>&1
ec=$?
set -e
assert_eq "probe_not_openwrt" "1" "$ec"

# --- happy path: pull + keep remote ---
fake_state_init
stamp=20260101-120000
fake_set backup_stamp "$stamp"
fake_set remote_base /mnt/sda1
fake_set ssh_mode ok
set +e
"$BACKUP_SH" -H root@192.168.2.99 -r /mnt/sda1 -o "$TEST_TMP/local" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "pull_keep_exit" "0" "$ec"
assert_file "local_tgz" "$TEST_TMP/local/openwrt-backup-${stamp}.tgz"
assert_file "local_extract" "$TEST_TMP/local/openwrt-backup-${stamp}/RESTORE.md"
assert_file "remote_kept_tgz" "$FAKE_STATE/fs/mnt/sda1/openwrt-backup-${stamp}.tgz"
assert_file "remote_kept_dir" "$FAKE_STATE/fs/mnt/sda1/openwrt-backup-${stamp}/RESTORE.md"

# --- --no-pull ---
fake_state_init
stamp=20260101-130000
fake_set backup_stamp "$stamp"
fake_set remote_base /mnt/sda1
set +e
"$BACKUP_SH" -H root@192.168.2.99 -r /mnt/sda1 -o "$TEST_TMP/local" --no-pull >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "no_pull_exit" "0" "$ec"
assert_file "no_pull_remote_tgz" "$FAKE_STATE/fs/mnt/sda1/openwrt-backup-${stamp}.tgz"
assert_not_file "no_pull_no_local" "$TEST_TMP/local/openwrt-backup-${stamp}.tgz"
assert_grep "no_pull_msg" "remote only" "$TEST_TMP/out.txt"

# --- pull + --no-keep-remote ---
fake_state_init
stamp=20260101-140000
fake_set backup_stamp "$stamp"
fake_set remote_base /mnt/sda1
set +e
"$BACKUP_SH" -H root@192.168.2.99 -r /mnt/sda1 -o "$TEST_TMP/local" --no-keep-remote >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "no_keep_exit" "0" "$ec"
assert_file "no_keep_local" "$TEST_TMP/local/openwrt-backup-${stamp}.tgz"
assert_not_file "no_keep_remote_tgz_gone" "$FAKE_STATE/fs/mnt/sda1/openwrt-backup-${stamp}.tgz"
assert_not_file "no_keep_remote_dir_gone" "$FAKE_STATE/fs/mnt/sda1/openwrt-backup-${stamp}/RESTORE.md"

summary test_backup_sh
