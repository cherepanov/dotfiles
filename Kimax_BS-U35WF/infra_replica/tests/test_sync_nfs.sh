#!/usr/bin/env bash
# Characterization: sync-nfs paths.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_sync_nfs ---\n'
ENVF=

setup() {
	fake_state_init
	ENVF=$TEST_TMP/nfs.env
	write_sync_nfs_env "$ENVF"
	: >"$FAKE_STATE/ps_lines"
	fake_set rsync_exit 0
	fake_set ssh_fail 0
	fake_set ssh_test_d_fail 0
	fake_set df_avail 2000000
}

# --- help / unknown ---
setup
set +e
run_sync_nfs "$ENVF" --help >"$TEST_TMP/help.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_help_exit" "0" "$ec"
assert_grep "nfs_help_usage" "Usage:" "$TEST_TMP/help.txt"

setup
set +e
run_sync_nfs "$ENVF" --bogus >/dev/null 2>&1
ec=$?
set -e
assert_eq "nfs_unknown_exit" "1" "$ec"

# --- missing SSH key ---
setup
bad=$TEST_TMP/nfs_bad.env
write_sync_nfs_env "$bad"
sed -i 's|^SSH_KEY=.*|SSH_KEY=/no/such/key|' "$bad"
set +e
run_sync_nfs "$bad" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_missing_key" "1" "$ec"
assert_grep "nfs_missing_key_msg" "SSH key not found" "$TEST_TMP/out.txt"

# --- SSH connect fail ---
setup
fake_set ssh_fail 1
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_ssh_fail" "1" "$ec"
assert_grep "nfs_ssh_fail_msg" "Cannot connect" "$TEST_TMP/out.txt"

# --- remote path inaccessible ---
setup
fake_set ssh_test_d_fail 1
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_path_fail" "1" "$ec"
assert_grep "nfs_path_fail_msg" "not accessible" "$TEST_TMP/out.txt"

# --- low disk warning still succeeds ---
setup
fake_set df_avail 1000
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_low_disk_ok" "0" "$ec"
assert_grep "nfs_low_disk_warn" "Low disk space" "$TEST_TMP/out.txt"

# --- success path ---
setup
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_success" "0" "$ec"
assert_grep "nfs_success_msg" "Sync completed successfully" "$TEST_TMP/out.txt"
assert_not_file "nfs_lock_cleared" "$TEST_TMP/lock_nfs"
assert_file "nfs_rsync_logged" "$FAKE_STATE/rsync_argv.log"
assert_grep "nfs_rsync_delete" "delete" "$FAKE_STATE/rsync_argv.log"

# --- rsync non-zero ignored today (no pipefail: $? is tee) ---
setup
fake_set rsync_exit 24
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_exit_24_swallowed" "0" "$ec"
assert_grep "nfs_exit_24_says_ok" "Sync completed successfully" "$TEST_TMP/out.txt"

setup
fake_set rsync_exit 23
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_exit_23_swallowed" "0" "$ec"
assert_grep "nfs_exit_23_says_ok" "Sync completed successfully" "$TEST_TMP/out.txt"

# --- lock: live PID with comm sync blocks ---
setup
start_sync_comm_blocker
blocker=$BLOCKER_PID
echo "$blocker" >"$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$blocker" 2>/dev/null || true
wait "$blocker" 2>/dev/null || true
assert_eq "nfs_lock_live_blocks" "1" "$ec"
assert_grep "nfs_lock_live_msg" "already in progress" "$TEST_TMP/out.txt"

# --- lock: --force overrides live lock ---
setup
start_sync_comm_blocker
blocker=$BLOCKER_PID
echo "$blocker" >"$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" --force >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$blocker" 2>/dev/null || true
wait "$blocker" 2>/dev/null || true
assert_eq "nfs_force_overrides" "0" "$ec"

# --- lock: dead PID + old lock removed, proceeds ---
setup
echo 999999 >"$TEST_TMP/lock_nfs"
touch -d "1970-01-02 00:00:00" "$TEST_TMP/lock_nfs" 2>/dev/null || touch -t 197001020000 "$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_stale_old_lock_ok" "0" "$ec"
assert_grep "nfs_stale_old_msg" "too old|Stale lock|Starting SSH rsync" "$TEST_TMP/out.txt"

# --- lock: dead PID + young lock: age check does not remove; may still proceed via ps ---
setup
echo 999999 >"$TEST_TMP/lock_nfs"
# mtime now — age < MAX; no /proc/999999 → neither remove nor "running" from lock branch
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_young_dead_lock_proceeds" "0" "$ec"

# --- ps shows rsync for host → blocked ---
setup
fake_ps_line "4242 root rsync -avz backup@192.168.2.88:/mnt/arch/"
# note: REMOTE_HOST is 192.168.2.88
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_ps_rsync_blocks" "1" "$ec"
assert_grep "nfs_ps_rsync_msg" "already in progress|Found running rsync" "$TEST_TMP/out.txt"

# --- --kill-existing clears and runs ---
setup
fake_ps_line "4242 root rsync -avz download@192.168.2.88:/mnt/arch/"
echo 4242 >"$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" --kill-existing >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_kill_existing_ok" "0" "$ec"
assert_grep "nfs_kill_msg" "Killing existing" "$TEST_TMP/out.txt"

# --- dry-run: current ash bug (top-level local) ---
setup
set +e
run_sync_nfs "$ENVF" --dry-run >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_dry_run_broken_exit" "2" "$ec"
assert_grep "nfs_dry_run_local_bug" "local: not in a function|local: can only be used" "$TEST_TMP/out.txt"

summary test_sync_nfs
