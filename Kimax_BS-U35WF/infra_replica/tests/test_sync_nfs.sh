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
assert_grep "nfs_help_arch_host" "SYNC_JOBS" "$TEST_TMP/help.txt"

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
assert_grep "nfs_rsync_stats" "--stats" "$FAKE_STATE/rsync_argv.log"
if grep -qE -- '--progress' "$FAKE_STATE/rsync_argv.log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_no_progress\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_no_progress\n'
fi
assert_grep "nfs_skip_compress" "--skip-compress=.*mp3" "$FAKE_STATE/rsync_argv.log"
assert_grep "nfs_drop_caches" "^3$" "$FAKE_STATE/drop_caches"

# --- rsync exit codes preserved (vanished=24 still ok; real errors fail) ---
setup
fake_set rsync_exit 24
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_exit_24_ok" "0" "$ec"
assert_grep "nfs_exit_24_warn" "vanished|warnings" "$TEST_TMP/out.txt"

setup
fake_set rsync_exit 23
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_exit_23_fails" "23" "$ec"
assert_grep "nfs_exit_23_msg" "failed with exit code: 23" "$TEST_TMP/out.txt"

# --- missing INFRA_LIB/common.sh fails fast ---
setup
mkdir -p "$TEST_TMP/empty_lib"
set +e
INFRA_ENV=$ENVF INFRA_LIB=$TEST_TMP/empty_lib dash "$INFRA_BIN/sync-job" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_missing_lib_exit" "1" "$ec"
assert_grep "nfs_missing_lib_msg" "missing .*common\.sh|common\.sh" "$TEST_TMP/out.txt"

# --- lock: live PID with comm sync-nfs blocks ---
setup
start_sync_comm_blocker sync-job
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

# --- lock: bare busybox-style comm "sync" must NOT block ---
setup
start_sync_comm_blocker sync
blocker=$BLOCKER_PID
echo "$blocker" >"$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$blocker" 2>/dev/null || true
wait "$blocker" 2>/dev/null || true
assert_eq "nfs_lock_bare_sync_ok" "0" "$ec"

# --- lock: --force overrides live lock ---
setup
start_sync_comm_blocker sync-job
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
assert_grep "nfs_stale_old_msg" "too old|Stale lock|Starting ssh job" "$TEST_TMP/out.txt"

# --- lock: dead PID + young lock: age check does not remove; may still proceed via ps ---
setup
echo 999999 >"$TEST_TMP/lock_nfs"
# mtime now — age < MAX; no /proc/999999 → neither remove nor "running" from lock branch
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_young_dead_lock_proceeds" "0" "$ec"

# --- ps shows our rsync (user@host + LOCAL_TARGET) → blocked ---
setup
fake_ps_line "4242 root rsync -avz download@192.168.2.88:/mnt/arch/ $TEST_TMP/out_nfs/"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_ps_rsync_blocks" "1" "$ec"
assert_grep "nfs_ps_rsync_msg" "already in progress|Found running rsync" "$TEST_TMP/out.txt"

# --- same host, different user/dest must NOT block ---
setup
fake_ps_line "4243 root rsync -avz other@192.168.2.88:/mnt/arch/ /tmp/elsewhere/"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_ps_rsync_unrelated_ok" "0" "$ec"

# --- unsafe remote path rejected (`..` component) ---
setup
cat >"$ENVF" <<EOF
SSH_KEY=$(make_ssh_key)
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/../etc|$TEST_TMP/out_nfs|split=0 log=$TEST_TMP/log_nfs lock=$TEST_TMP/lock_nfs ssh_timeout=2 timeout=5"
EOF
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_unsafe_path_exit" "1" "$ec"
assert_grep "nfs_unsafe_path_msg" "Unsafe remote path" "$TEST_TMP/out.txt"

# --- --kill-existing clears and runs ---
setup
fake_ps_line "4242 root rsync -avz download@192.168.2.88:/mnt/arch/ $TEST_TMP/out_nfs/"
echo 4242 >"$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" --kill-existing >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_kill_existing_ok" "0" "$ec"
assert_grep "nfs_kill_msg" "Killing existing" "$TEST_TMP/out.txt"
assert_grep "nfs_kill_rsync_pid" "Killing rsync process PID: 4242" "$TEST_TMP/out.txt"

# --- --kill-existing spares unrelated rsync on same host ---
setup
fake_ps_line "4244 root rsync -avz other@192.168.2.88:/mnt/other/ /tmp/elsewhere/"
set +e
run_sync_nfs "$ENVF" --kill-existing >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_kill_spares_other_rsync_exit" "0" "$ec"
if grep -q "Killing rsync process PID: 4244" "$TEST_TMP/out.txt"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_kill_spares_other_rsync\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_kill_spares_other_rsync\n'
fi

# --- dry-run works (no top-level local) ---
setup
set +e
run_sync_nfs "$ENVF" --dry-run >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_dry_run_ok" "0" "$ec"
assert_grep "nfs_dry_run_msg" "dry run|Dry run|Performing dry" "$TEST_TMP/out.txt"
assert_grep "nfs_dry_avzn" "avzn" "$FAKE_STATE/rsync_argv.log"

# --- dry-run: rsync fail must surface ---
setup
fake_set rsync_exit 5
set +e
run_sync_nfs "$ENVF" --dry-run >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_dry_run_fail" "5" "$ec"

# --- excludes: no literal quotes in --exclude args ---
setup
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_exclude_ok" "0" "$ec"
assert_grep "nfs_exclude_from" "--exclude-from=" "$FAKE_STATE/rsync_argv.log"
# literal quote characters must not wrap a --exclude= pattern
if grep -qE "--exclude='" "$FAKE_STATE/rsync_argv.log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_exclude_no_literal_quotes\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_exclude_no_literal_quotes\n'
fi

# --- lock: live unrelated PID must not block (empty NFS_SOURCE must not match-all) ---
setup
# blocker whose comm is NOT sync*
python3 -c 'import time; time.sleep(120)' &
unrelated=$!
echo "$unrelated" >"$TEST_TMP/lock_nfs"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$unrelated" 2>/dev/null || true
wait "$unrelated" 2>/dev/null || true
assert_eq "nfs_unrelated_lock_pid_ok" "0" "$ec"

# --- --kill-existing kills real sync-nfs comm; spares sync-wh / bare sync ps lines ---
setup
start_sync_comm_blocker sync-job
own=$BLOCKER_PID
fake_ps_line "$own root /usr/bin/sync-job"
fake_ps_line "9001 root /usr/bin/sync-job --force"
fake_ps_line "9002 root sync"
set +e
run_sync_nfs "$ENVF" --kill-existing >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
kill "$own" 2>/dev/null || true
wait "$own" 2>/dev/null || true
assert_eq "nfs_kill_scoped_exit" "0" "$ec"
assert_grep "nfs_kill_own_script" "Killing sync script PID: ${own}" "$TEST_TMP/out.txt"
if grep -q "Killing sync script PID: 9001" "$TEST_TMP/out.txt"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_kill_spares_sync_wh\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_kill_spares_sync_wh\n'
fi
if grep -q "Killing sync script PID: 9002" "$TEST_TMP/out.txt"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_kill_spares_busybox_sync\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_kill_spares_busybox_sync\n'
fi

# --- RSYNC_TIMEOUT wraps the transfer ---
setup
# tiny timeout; fake rsync ignores it but argv/path should still invoke timeout or record wrap
# We assert the sync still succeeds; deeper wrap checked via helper unit below if present.
# Force timeout binary into PATH that records invocation of long runs.
cat >"$TEST_TMP/bin/timeout" <<'EOF'
#!/bin/sh
# timeout DUR cmd...
echo "timeout_argv $*" >>"${FAKE_STATE}/timeout_log"
shift
exec "$@"
EOF
chmod +x "$TEST_TMP/bin/timeout"
# bump timeout= in SYNC_JOBS opts
sed -i 's/timeout=5/timeout=7/' "$ENVF"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_timeout_wrap_exit" "0" "$ec"
assert_file "nfs_timeout_log" "$FAKE_STATE/timeout_log"
assert_grep "nfs_timeout_dur" " 7 |^timeout_argv 7" "$FAKE_STATE/timeout_log"
assert_grep "nfs_timeout_rsync" "rsync" "$FAKE_STATE/timeout_log"

# --- log rotate when LOG_FILE mtime ≥ SYNC_LOG_MAX_AGE_DAYS ---
setup
echo ancient >"$TEST_TMP/log_nfs"
touch -t 202001011200 "$TEST_TMP/log_nfs" 2>/dev/null || touch -d "2020-01-01 12:00:00" "$TEST_TMP/log_nfs"
echo "SYNC_LOG_MAX_AGE_DAYS=2" >>"$ENVF"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_rotate_exit" "0" "$ec"
rotated=$(ls "$TEST_TMP"/log_nfs.* 2>/dev/null | head -1 || true)
assert_file "nfs_rotate_backup" "$rotated"
assert_grep "nfs_rotate_old_content" "ancient" "$rotated"
assert_grep "nfs_rotate_new_log" "Testing SSH|Starting ssh job|Sync completed|Job arch" "$TEST_TMP/log_nfs"

# --- auto-split when file count > SYNC_MAX_FILES ---
setup
echo 50000 >"$FAKE_STATE/find_count"
printf '%s\n' /mnt/arch/music /mnt/arch/books >"$FAKE_STATE/find_dirs"
# children under threshold (default find_count overridden only for root via high count;
# child paths use same find_count file unless per-path — set children low via per-path)
echo 100 >"$FAKE_STATE/find_count_mnt_arch_music"
echo 100 >"$FAKE_STATE/find_count_mnt_arch_books"
printf '%s\n' music books >"$FAKE_STATE/find_basenames"
echo 50000 >"$FAKE_STATE/find_count_mnt_arch"
# root path from env is /mnt/arch → enc _mnt_arch
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_split_exit" "0" "$ec"
assert_grep "nfs_split_log" "Splitting /mnt/arch" "$TEST_TMP/out.txt"
calls=$(cat "$FAKE_STATE/rsync_calls")
# music + books + level-files >= 3
if [ "$calls" -ge 3 ]; then
	PASS=$((PASS + 1))
	printf '  PASS nfs_split_multi_rsync (%s calls)\n' "$calls"
else
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_split_multi_rsync (calls=%s want>=3)\n' "$calls"
fi
assert_grep "nfs_split_music_argv" "/mnt/arch/music/" "$FAKE_STATE/rsync_argv.log"
assert_grep "nfs_split_books_argv" "/mnt/arch/books/" "$FAKE_STATE/rsync_argv.log"

# excluded child basename (download/) must not be rsynced when splitting
setup
write_sync_nfs_env "$ENVF"
# include download/ in excludes (comma-separated)
sed -i 's/excludes=\.DS_Store,\*\.tmp/excludes=.DS_Store,*.tmp,download\//' "$ENVF"
echo 50000 >"$FAKE_STATE/find_count_mnt_arch"
printf '%s\n' /mnt/arch/music /mnt/arch/download >"$FAKE_STATE/find_dirs"
echo 100 >"$FAKE_STATE/find_count_mnt_arch_music"
echo 100 >"$FAKE_STATE/find_count_mnt_arch_download"
printf '%s\n' music download >"$FAKE_STATE/find_basenames"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_skip_excluded_child_exit" "0" "$ec"
assert_grep "nfs_skip_excluded_child_log" "Skipping excluded child:.*download" "$TEST_TMP/out.txt"
if grep -q "/mnt/arch/download/" "$FAKE_STATE/rsync_argv.log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_skip_excluded_child_argv\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_skip_excluded_child_argv\n'
fi
# stdin redirect: split while-read must not lose children (Dropbear has no -n)
assert_grep "nfs_remote_ssh_stdin_null" "</dev/null" "$INFRA_LIB_DIR/common.sh"

# nested split must not clobber parent local path (sibling after big child)
setup
echo 50000 >"$FAKE_STATE/find_count_mnt_arch"
printf '%s\n' /mnt/arch/music /mnt/arch/books >"$FAKE_STATE/find_dirs_mnt_arch"
echo 50000 >"$FAKE_STATE/find_count_mnt_arch_music"
printf '%s\n' /mnt/arch/music/rock >"$FAKE_STATE/find_dirs_mnt_arch_music"
echo 100 >"$FAKE_STATE/find_count_mnt_arch_music_rock"
echo 100 >"$FAKE_STATE/find_count_mnt_arch_books"
printf '%s\n' rock >"$FAKE_STATE/find_basenames_mnt_arch_music"
printf '%s\n' music books >"$FAKE_STATE/find_basenames_mnt_arch"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_nested_split_exit" "0" "$ec"
assert_grep "nfs_nested_split_music" "Splitting /mnt/arch/music" "$TEST_TMP/out.txt"
assert_grep "nfs_nested_books_dest" "$TEST_TMP/out_nfs/books/" "$FAKE_STATE/rsync_argv.log"
if grep -q "$TEST_TMP/out_nfs/music/books/" "$FAKE_STATE/rsync_argv.log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL nfs_nested_books_not_under_music\n'
else
	PASS=$((PASS + 1))
	printf '  PASS nfs_nested_books_not_under_music\n'
fi

# --- OOM (exit 12) triggers split retry ---
setup
echo 100 >"$FAKE_STATE/find_count"
echo 100 >"$FAKE_STATE/find_count_mnt_arch"
printf '%s\n' /mnt/arch/a /mnt/arch/b >"$FAKE_STATE/find_dirs"
echo 50 >"$FAKE_STATE/find_count_mnt_arch_a"
echo 50 >"$FAKE_STATE/find_count_mnt_arch_b"
printf '%s\n' a b >"$FAKE_STATE/find_basenames"
printf '%s\n' 12 0 0 0 >"$FAKE_STATE/rsync_exit_seq"
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "nfs_oom_split_exit" "0" "$ec"
assert_grep "nfs_oom_split_log" "OOM|splitting children|exit 12" "$TEST_TMP/out.txt"
assert_grep "nfs_oom_split_child_a" "/mnt/arch/a/" "$FAKE_STATE/rsync_argv.log"

summary test_sync_nfs
