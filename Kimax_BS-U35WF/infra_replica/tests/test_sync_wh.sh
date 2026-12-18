#!/usr/bin/env bash
# Characterization: sync-wh paths.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_sync_wh ---\n'
ENVF=

setup() {
	fake_state_init
	ENVF=$TEST_TMP/wh.env
	write_sync_wh_env "$ENVF"
	: >"$FAKE_STATE/ps_lines"
	fake_set rsync_exit 0
	fake_set ssh_fail 0
	fake_set ssh_test_d_fail 0
	fake_set df_avail 2000000
	: >"$FAKE_STATE/rsync_stdout"
}

# --- help / unknown ---
setup
set +e
run_sync_wh "$ENVF" --help >"$TEST_TMP/help.txt" 2>&1
ec=$?
set -e
assert_eq "wh_help_exit" "0" "$ec"
assert_grep "wh_help_sync_jobs" "SYNC_JOBS" "$TEST_TMP/help.txt"

setup
set +e
run_sync_wh "$ENVF" --nope >/dev/null 2>&1
ec=$?
set -e
assert_eq "wh_unknown_exit" "1" "$ec"

# --- missing key / ssh fail / dir fail ---
setup
bad=$TEST_TMP/wh_bad.env
write_sync_wh_env "$bad"
sed -i 's|^SSH_KEY=.*|SSH_KEY=/no/such/key|' "$bad"
set +e
run_sync_wh "$bad" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_missing_key" "1" "$ec"

setup
fake_set ssh_fail 1
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_ssh_fail" "1" "$ec"

setup
fake_set ssh_test_d_fail 1
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_dir_fail" "1" "$ec"
assert_grep "wh_dir_fail_msg" "Remote path" "$TEST_TMP/out.txt"

# --- success: one rsync per BACKUP_DIRS ---
setup
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_success" "0" "$ec"
assert_grep "wh_success_msg" "Sync completed successfully" "$TEST_TMP/out.txt"
count=$(wc -l <"$FAKE_STATE/rsync_argv.log")
assert_eq "wh_rsync_three_dirs" "3" "$count"
if grep -qE -- '--progress' "$FAKE_STATE/rsync_argv.log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL wh_no_progress\n'
else
	PASS=$((PASS + 1))
	printf '  PASS wh_no_progress\n'
fi
assert_grep "wh_rsync_stats" "--stats" "$FAKE_STATE/rsync_argv.log"
assert_grep "wh_skip_compress" "--skip-compress=.*mp3" "$FAKE_STATE/rsync_argv.log"

# default / env excludes cover Cursor (fix 5)
assert_grep "wh_exclude_cursor_default" "Cursor" "$PKG_DIR/.env.example"
assert_grep "wh_exclude_cursor_env_example" "Cursor" "$PKG_DIR/.env.example"
assert_grep "wh_exclude_claude" "Claude" "$PKG_DIR/.env.example"
assert_grep "wh_idle_timeout_example" "idle_timeout=300" "$PKG_DIR/.env.example"
assert_file "wh_target_home" "$TEST_TMP/out_wh/home"
assert_file "wh_target_etc" "$TEST_TMP/out_wh/etc"
assert_file "wh_target_opt" "$TEST_TMP/out_wh/opt"
assert_not_file "wh_lock_cleared" "$TEST_TMP/lock_wh"

# --- rsync exit preserved (24 ok; other errors fail the job) ---
setup
fake_set rsync_exit 24
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_exit_24_ok" "0" "$ec"
assert_grep "wh_exit_24_warn" "vanished|warnings" "$TEST_TMP/out.txt"

setup
fake_set rsync_exit 23
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_exit_23_ok" "0" "$ec"
assert_grep "wh_exit_23_warn" "warnings|exit 23" "$TEST_TMP/out.txt"

setup
fake_set rsync_exit 11
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_exit_fail" "11" "$ec"
assert_grep "wh_exit_fail_msg" "job wh_home failed with exit code: 11|failed with exit code: 11" "$TEST_TMP/out.txt"

# --- SSH dead (rsync 255) retries then succeeds ---
setup
_key=$(make_ssh_key)
cat >"$ENVF" <<EOF
SSH_KEY=$_key
SYNC_JOBS="
wh_home|ssh|backup@192.168.2.73|/home|$TEST_TMP/out_wh/home|split=0 perm_scrub=0 ignore_errors=1 match_local=$TEST_TMP/out_wh log=$TEST_TMP/log_wh lock=$TEST_TMP/lock_wh ssh_timeout=2 timeout=5 ssh_retries=3 ssh_backoff=0
"
EOF
printf '255\n0\n' >"$FAKE_STATE/rsync_exit_seq"
fake_set rsync_exit 0
set +e
run_sync_job "$ENVF" wh_home >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_ssh_retry_exit" "0" "$ec"
assert_grep "wh_ssh_retry_log" "SSH dead|retry" "$TEST_TMP/out.txt"
calls=$(cat "$FAKE_STATE/rsync_calls")
assert_eq "wh_ssh_retry_calls" "2" "$calls"

# --- permission-denied cleanup removes local copy ---
setup
mkdir -p "$TEST_TMP/out_wh/home/secret"
echo x >"$TEST_TMP/out_wh/home/secret/badfile"
# rsync output line shape expected by sed in sync-wh
printf '%s\n' 'rsync: send_files failed to open "/home/secret/badfile": Permission denied (13)' \
	>"$FAKE_STATE/rsync_stdout"
fake_set rsync_exit 0
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_perm_cleanup_exit" "0" "$ec"
assert_not_file "wh_perm_file_removed" "$TEST_TMP/out_wh/home/secret/badfile"
assert_grep "wh_perm_log" "Removing problematic file|Permission denied" "$TEST_TMP/out.txt"

# --- opendir Permission denied also scrubbed ---
setup
mkdir -p "$TEST_TMP/out_wh/home/secretdir"
echo x >"$TEST_TMP/out_wh/home/secretdir/x"
printf '%s\n' 'rsync: [sender] opendir "/home/secretdir" failed: Permission denied (13)' \
	>"$FAKE_STATE/rsync_stdout"
fake_set rsync_exit 0
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_opendir_scrub_exit" "0" "$ec"
assert_not_file "wh_opendir_scrub_removed" "$TEST_TMP/out_wh/home/secretdir"
assert_grep "wh_opendir_scrub_log" "Removing problematic file" "$TEST_TMP/out.txt"

# --- permission-denied path with .. must not escape LOCAL_TARGET ---
setup
mkdir -p "$TEST_TMP/out_wh/home" "$TEST_TMP/victim"
echo keep >"$TEST_TMP/victim/keep"
printf '%s\n' 'rsync: send_files failed to open "/home/../../victim/keep": Permission denied (13)' \
	>"$FAKE_STATE/rsync_stdout"
fake_set rsync_exit 0
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_perm_escape_exit" "0" "$ec"
assert_file "wh_perm_escape_victim_intact" "$TEST_TMP/victim/keep"
assert_grep "wh_perm_escape_skip" "Skipping unsafe|Permission denied" "$TEST_TMP/out.txt"

# --- unsafe remote path rejected ---
setup
_key=$(make_ssh_key)
cat >"$ENVF" <<EOF
SSH_KEY=$_key
SYNC_JOBS="wh_home|ssh|backup@192.168.2.73|/home/ac's|$TEST_TMP/out_wh/home|split=0 match_local=$TEST_TMP/out_wh log=$TEST_TMP/log_wh lock=$TEST_TMP/lock_wh ssh_timeout=2 timeout=5"
EOF
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_unsafe_dirs_exit" "1" "$ec"
assert_grep "wh_unsafe_dirs_msg" "Unsafe remote path" "$TEST_TMP/out.txt"

# --- lock blocks / force / kill-existing ---
setup
start_sync_comm_blocker sync-job
blocker=$BLOCKER_PID
echo "$blocker" >"$TEST_TMP/lock_wh"
set +e
run_sync_wh "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$blocker" 2>/dev/null || true
wait "$blocker" 2>/dev/null || true
assert_eq "wh_lock_blocks" "1" "$ec"

setup
start_sync_comm_blocker sync-job
blocker=$BLOCKER_PID
echo "$blocker" >"$TEST_TMP/lock_wh"
set +e
run_sync_wh "$ENVF" --force >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$blocker" 2>/dev/null || true
wait "$blocker" 2>/dev/null || true
assert_eq "wh_force_ok" "0" "$ec"

setup
fake_ps_line "777 root rsync -a backup@192.168.2.73:/home/ $TEST_TMP/out_wh/"
set +e
run_sync_wh "$ENVF" --kill-existing >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_kill_ok" "0" "$ec"
assert_grep "wh_kill_rsync_pid" "Killing rsync process PID: 777" "$TEST_TMP/out.txt"

# --- dry-run works (no top-level local) ---
setup
set +e
run_sync_wh "$ENVF" --dry-run >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_dry_run_ok" "0" "$ec"
assert_grep "wh_dry_run_msg" "dry run|Dry-run|Performing dry" "$TEST_TMP/out.txt"
assert_grep "wh_dry_avzn" "avzn" "$FAKE_STATE/rsync_argv.log"
count=$(grep -c . "$FAKE_STATE/rsync_argv.log" || true)
assert_eq "wh_dry_three" "3" "$count"

# --- dry-run: rsync fail must surface ---
setup
fake_set rsync_exit 5
set +e
run_sync_wh "$ENVF" --dry-run >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "wh_dry_run_fail" "5" "$ec"

summary test_sync_wh
