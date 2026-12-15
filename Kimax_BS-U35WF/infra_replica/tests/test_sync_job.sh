#!/usr/bin/env bash
# Characterization: sync-job table + proto dispatch.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_sync_job ---\n'
ENVF=

setup() {
	fake_state_init
	ENVF=$TEST_TMP/job.env
	write_sync_nfs_env "$ENVF"
	fake_set rsync_exit 0
	fake_set ssh_fail 0
	fake_set ssh_test_d_fail 0
	fake_set df_avail 2000000
}

# --- parse helper ---
setup
# shellcheck disable=SC1090
. "$INFRA_LIB_DIR/common.sh"
# shellcheck disable=SC1090
. "$INFRA_LIB_DIR/jobs.sh"
LOG_FILE=$TEST_TMP/job.log
: >"$LOG_FILE"

sync_job_parse_line 'arch|ssh|download@192.168.2.88|/mnt/arch|/mnt/sda1/nfs|split=1 max_files=20000'
assert_eq "job_parse_id" "arch" "$JOB_ID"
assert_eq "job_parse_proto" "ssh" "$JOB_PROTO"
assert_eq "job_parse_endpoint" "download@192.168.2.88" "$JOB_ENDPOINT"
assert_eq "job_opt_split" "1" "$(sync_job_opt split)"
assert_eq "job_opt_max" "20000" "$(sync_job_opt max_files)"
assert_eq "job_opt_missing_default" "x" "$(sync_job_opt nope x)"

# --- unknown proto fails ---
setup
printf 'SYNC_JOBS="bad|ftp|x|/a|/b|log=%s lock=%s"\n' "$TEST_TMP/log_j" "$TEST_TMP/lock_j" >>"$ENVF"
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR dash "$INFRA_BIN/sync-job" bad >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "job_bad_proto_exit" "1" "$ec"
assert_grep "job_bad_proto_msg" "unsupported proto" "$TEST_TMP/out.txt"

# --- SYNC_JOBS arch overrides legacy host ---
setup
cat >>"$ENVF" <<EOF
SYNC_JOBS="arch|ssh|download@10.0.0.1|/data|$TEST_TMP/out_nfs|split=0 log=$TEST_TMP/log_j lock=$TEST_TMP/lock_j"
EOF
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "job_override_exit" "0" "$ec"
assert_grep "job_override_host" "10.0.0.1" "$TEST_TMP/out.txt"
assert_grep "job_override_rsync" "download@10.0.0.1:/data/" "$FAKE_STATE/rsync_argv.log"

# --- nfs proto: local transport, no ssh rsh ---
setup
mkdir -p "$TEST_TMP/mntsrc/sub" "$TEST_TMP/mntdst"
echo hi >"$TEST_TMP/mntsrc/sub/f.txt"
printf 'dev %s fstype opts 0 0\n' "$TEST_TMP/mntsrc" >"$TEST_TMP/mounts"
cat >>"$ENVF" <<EOF
SYNC_JOBS="arch_nfs|nfs|192.168.2.88:/mnt/arch|/|$TEST_TMP/mntdst|mountpoint=$TEST_TMP/mntsrc mount=0 split=0 log=$TEST_TMP/log_nfs_local lock=$TEST_TMP/lock_nfs_local"
EOF
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR INFRA_MOUNTS_FILE=$TEST_TMP/mounts \
	dash "$INFRA_BIN/sync-job" arch_nfs >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "job_nfs_exit" "0" "$ec"
assert_grep "job_nfs_log" "nfs job arch_nfs" "$TEST_TMP/out.txt"
assert_grep "job_nfs_src" "$TEST_TMP/mntsrc/" "$FAKE_STATE/rsync_argv.log"
if grep -q -- '--rsh=' "$FAKE_STATE/rsync_argv.log"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL job_nfs_no_rsh\n'
else
	PASS=$((PASS + 1))
	printf '  PASS job_nfs_no_rsh\n'
fi

# --- unknown opt warns ---
setup
cat >>"$ENVF" <<EOF
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|$TEST_TMP/out_nfs|split=0 future_flag=1 log=$TEST_TMP/log_j lock=$TEST_TMP/lock_j"
EOF
set +e
run_sync_nfs "$ENVF" >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "job_unknown_opt_ok" "0" "$ec"
assert_grep "job_unknown_opt_warn" "ignoring unknown opt future_flag" "$TEST_TMP/out.txt"

# --- split=1 exit 12 + SSH dead: no OOM-split; outer retry ---
setup
_key=$(make_ssh_key)
mkdir -p "$TEST_TMP/out_nfs"
cat >"$ENVF" <<EOF
SSH_KEY=$_key
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|$TEST_TMP/out_nfs|split=1 max_files=20000 log=$TEST_TMP/log_j lock=$TEST_TMP/lock_j ssh_timeout=2 timeout=5 ssh_retries=3 ssh_backoff=0"
EOF
# count under max_files so first path is rsync_tree_once → exit 12 (not preemptive split)
echo 100 >"$FAKE_STATE/find_count"
echo 100 >"$FAKE_STATE/find_count_mnt_arch"
printf '12\n0\n' >"$FAKE_STATE/rsync_exit_seq"
fake_set ssh_echo_ok_fail 1
set +e
run_sync_job "$ENVF" arch >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "arch_ssh_dead_12_exit" "0" "$ec"
assert_grep "arch_ssh_dead_12_log" "transport dead" "$TEST_TMP/out.txt"
assert_grep "arch_ssh_dead_12_retry" "SSH dead|retry" "$TEST_TMP/out.txt"
if grep -qE "splitting children" "$TEST_TMP/out.txt"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL arch_ssh_dead_12_no_oom_split\n'
else
	PASS=$((PASS + 1))
	printf '  PASS arch_ssh_dead_12_no_oom_split\n'
fi

# --- pipeline: march then folders then one job ---
setup
mkdir -p "$TEST_TMP/fold_root/a/.rsync-partial" "$TEST_TMP/out_nfs"
printf '#!/bin/sh\necho march_ok "$@"\n' >"$TEST_TMP/fake_march.sh"
chmod +x "$TEST_TMP/fake_march.sh"
# fake block device path: use a file + skip real -b check via wrapping — march needs -b
# Use script that ignores device check by setting IMPERIAL_MARCH_BIN only; sync_pipeline_march checks -b.
# Create a fake block device node is root-only; instead test march helper via env override of bin
# and a real /dev/null is not block on all systems — use /dev/zero if block, else skip device check test.
_key=$(make_ssh_key)
_march_dev=/dev/zero
[ -b /dev/sda ] && _march_dev=/dev/sda
[ -b /dev/zero ] || _march_dev=/dev/null
# /dev/null is char; prefer /dev/sda or skip march device by making stub that is only called if -b passes
if [ -b "$_march_dev" ]; then
	cat >"$ENVF" <<EOF
SSH_KEY=$_key
CRON_FOLDERS_ROOT=$TEST_TMP/fold_root
CRON_FOLDERS_OUT=$TEST_TMP/folders.txt
IMPERIAL_MARCH_BIN=$TEST_TMP/fake_march.sh
IMPERIAL_DEVICE=$_march_dev
SYNC_PIPELINE="march folders arch"
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|$TEST_TMP/out_nfs|split=0 log=$TEST_TMP/log_j lock=$TEST_TMP/lock_j ssh_timeout=2 timeout=5"
EOF
	set +e
	INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR dash "$INFRA_BIN/sync-job" --pipeline >"$TEST_TMP/out.txt" 2>&1
	ec=$?
	set -e
	assert_eq "pipe_ok_exit" "0" "$ec"
	assert_grep "pipe_march_log" "Pipeline step march" "$TEST_TMP/out.txt"
	assert_grep "pipe_march_ran" "march_ok" "$TEST_TMP/out.txt"
else
	cat >"$ENVF" <<EOF
SSH_KEY=$_key
CRON_FOLDERS_ROOT=$TEST_TMP/fold_root
CRON_FOLDERS_OUT=$TEST_TMP/folders.txt
SYNC_PIPELINE="folders arch"
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|$TEST_TMP/out_nfs|split=0 log=$TEST_TMP/log_j lock=$TEST_TMP/lock_j ssh_timeout=2 timeout=5"
EOF
	set +e
	INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR dash "$INFRA_BIN/sync-job" --pipeline >"$TEST_TMP/out.txt" 2>&1
	ec=$?
	set -e
	assert_eq "pipe_ok_exit" "0" "$ec"
fi
assert_file "pipe_folders_out" "$TEST_TMP/folders.txt"
assert_grep "pipe_folders_path" "$TEST_TMP/fold_root/a" "$TEST_TMP/folders.txt"
assert_grep "pipe_folders_log" "Pipeline step folders" "$TEST_TMP/out.txt"
assert_grep "pipe_job_log" "Pipeline step job: arch" "$TEST_TMP/out.txt"
assert_grep "pipe_rsync" "/mnt/arch/" "$FAKE_STATE/rsync_argv.log"
assert_grep "pipe_done" "Pipeline completed successfully" "$TEST_TMP/out.txt"

# --- pipeline: unknown step fails ---
setup
_key=$(make_ssh_key)
cat >"$ENVF" <<EOF
SSH_KEY=$_key
SYNC_PIPELINE="folders nope"
CRON_FOLDERS_ROOT=$TEST_TMP
CRON_FOLDERS_OUT=$TEST_TMP/folders.txt
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|$TEST_TMP/out_nfs|split=0 log=$TEST_TMP/log_j lock=$TEST_TMP/lock_j"
EOF
mkdir -p "$TEST_TMP"
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR dash "$INFRA_BIN/sync-job" --pipeline >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "pipe_bad_step_exit" "1" "$ec"
assert_grep "pipe_bad_step_msg" "unknown step" "$TEST_TMP/out.txt"

# --- --pipeline rejects extra job ids ---
setup
set +e
INFRA_ENV=$ENVF INFRA_LIB=$INFRA_LIB_DIR dash "$INFRA_BIN/sync-job" --pipeline arch >"$TEST_TMP/out.txt" 2>&1
ec=$?
set -e
assert_eq "pipe_no_ids_exit" "1" "$ec"
assert_grep "pipe_no_ids_msg" "does not take job ids" "$TEST_TMP/out.txt"

summary test_sync_job
