#!/usr/bin/env bash
# Unit: common.sh helpers load and behave.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_common ---\n'

assert_file "common_sh" "$INFRA_LIB_DIR/common.sh"
# shellcheck disable=SC1090
. "$INFRA_LIB_DIR/common.sh"

fake_state_init
LOG_FILE=$TEST_TMP/log
EXCLUDE_PATTERNS=".DS_Store *.tmp"
SYNC_EXCLUDE_FILE=$TEST_TMP/excludes
args=$(build_exclude_args)
assert_grep "common_exclude_from" "--exclude-from=" <(echo "$args")
assert_file "common_exclude_file" "$SYNC_EXCLUDE_FILE"
assert_grep "common_exclude_body" "\.DS_Store" "$SYNC_EXCLUDE_FILE"
if grep -qE "--exclude='" <(echo "$args"); then
	FAIL=$((FAIL + 1))
	printf '  FAIL common_exclude_no_quotes\n'
else
	PASS=$((PASS + 1))
	printf '  PASS common_exclude_no_quotes\n'
fi

# run_with_timeout success path
set +e
run_with_timeout 2 true
ec=$?
set -e
assert_eq "common_timeout_ok" "0" "$ec"

# 0 = no limit
set +e
run_with_timeout 0 true
ec=$?
set -e
assert_eq "common_timeout_zero_unlimited" "0" "$ec"

# sync_exit_status 24 → 0
set +e
(LOG_FILE=$TEST_TMP/log2; : >"$LOG_FILE"; sync_exit_status 24)
ec=$?
set -e
assert_eq "common_exit_24_ok" "0" "$ec"

# ps_not_self: field equality, not substring (PID 12 must not drop 120)
filtered=$(printf '%s\n' '12 self' '120 sync-nfs' '121 other' | ps_not_self_from 12)
assert_grep "ps_not_self_keeps_120" "^120 " <(echo "$filtered")
assert_grep "ps_not_self_keeps_121" "^121 " <(echo "$filtered")
if echo "$filtered" | grep -qE '^12 '; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ps_not_self_drops_exact_12\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ps_not_self_drops_exact_12\n'
fi

# SYNC_TEE_ERE: nfs pattern matches rsync_sync.log, not _wh
SYNC_TEE_ERE='tee.*rsync_sync([^_]|$)'
nfs_tee='100 tee -a /mnt/sda1/rsync_sync.log'
wh_tee='101 tee -a /mnt/sda1/rsync_sync_wh.log'
if echo "$nfs_tee" | grep -qE "$SYNC_TEE_ERE"; then
	PASS=$((PASS + 1))
	printf '  PASS tee_ere_matches_nfs_log\n'
else
	FAIL=$((FAIL + 1))
	printf '  FAIL tee_ere_matches_nfs_log\n'
fi
if echo "$wh_tee" | grep -qE "$SYNC_TEE_ERE"; then
	FAIL=$((FAIL + 1))
	printf '  FAIL tee_ere_spares_wh_log\n'
else
	PASS=$((PASS + 1))
	printf '  PASS tee_ere_spares_wh_log\n'
fi

# create_lock is exclusive (noclobber)
LOCK_FILE=$TEST_TMP/lock_excl
rm -f "$LOCK_FILE"
create_lock
assert_file "create_lock_ok" "$LOCK_FILE"
set +e
(create_lock) >/dev/null 2>&1
ec=$?
set -e
assert_eq "create_lock_exclusive" "1" "$ec"

# lock_pid_is_ours: SYNC_NAME only (not bare "sync")
SYNC_NAME=sync-nfs
start_sync_comm_blocker sync
bare=$BLOCKER_PID
set +e
lock_pid_is_ours "$bare"
ec_bare=$?
set -e
kill "$bare" 2>/dev/null || true
wait "$bare" 2>/dev/null || true
assert_eq "lock_bare_sync_not_ours" "1" "$ec_bare"

start_sync_comm_blocker sync-nfs
ours=$BLOCKER_PID
set +e
lock_pid_is_ours "$ours"
ec_ours=$?
set -e
kill "$ours" 2>/dev/null || true
wait "$ours" 2>/dev/null || true
assert_eq "lock_sync_nfs_is_ours" "0" "$ec_ours"

# ash -c payload containing sync-nfs must NOT count as our job (exact argv only)
python3 -c 'import time; time.sleep(120)' &
wrapper=$!
# Fake cmdline via /proc is hard; unit-test argv matcher helper instead
# Simulate NUL-separated cmdline of: ash\0-c\0.../usr/bin/sync-nfs...
fake_cmd=$TEST_TMP/fake_cmdline
printf 'ash\0-c\0set +e; /usr/bin/sync-nfs --dry-run\0' >"$fake_cmd"
set +e
cmdline_has_exact_argv "$fake_cmd" "/usr/bin/sync-nfs"
ec_wrap=$?
set -e
assert_eq "ash_c_payload_not_exact_argv" "1" "$ec_wrap"
printf '/usr/bin/sync-nfs\0--dry-run\0' >"$fake_cmd"
set +e
cmdline_has_exact_argv "$fake_cmd" "/usr/bin/sync-nfs"
ec_real=$?
set -e
assert_eq "real_sync_nfs_exact_argv" "0" "$ec_real"
kill "$wrapper" 2>/dev/null || true
wait "$wrapper" 2>/dev/null || true

summary test_common
