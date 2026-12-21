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

# telegram_urlencode
assert_eq "tg_urlencode_space" "a%20b" "$(printf 'a b' | telegram_urlencode)"
assert_eq "tg_urlencode_plain" "job_wh" "$(printf 'job_wh' | telegram_urlencode)"

# notify_sync_fail: off / no secrets → no fetch; TG_NOTIFY=1 + secrets → post
fake_fetch=$TEST_TMP/bin/fake-tg-fetch
mkdir -p "$TEST_TMP/bin"
cat >"$fake_fetch" <<'EOF'
#!/bin/sh
echo "$*" >"${FAKE_STATE}/tg_argv"
while [ $# -gt 0 ]; do
	[ "$1" = "--post-data" ] && { echo "$2" >"${FAKE_STATE}/tg_body"; }
	shift
done
exit 0
EOF
chmod +x "$fake_fetch"
rm -f "${FAKE_STATE}/tg_argv" "${FAKE_STATE}/tg_body"
TG_NOTIFY=0
TG_BOT_TOKEN=test-token-123
TG_CHAT_ID=-100999
TG_FETCH=$fake_fetch
LOG_FILE=$TEST_TMP/log_tg
: >"$LOG_FILE"
notify_sync_fail 12
assert_not_file "tg_skip_when_notify_off" "${FAKE_STATE}/tg_argv"

unset TG_BOT_TOKEN TG_CHAT_ID
TG_NOTIFY=1
notify_sync_fail 12
assert_not_file "tg_skip_without_secrets" "${FAKE_STATE}/tg_argv"

# notify + sync_exit_status hard fail posts once; exit 24 does not
TG_NOTIFY=1
TG_BOT_TOKEN=test-token-123
TG_CHAT_ID=-100999
TG_API_BASE=https://tg.test.invalid
TG_FETCH=$fake_fetch
SYNC_NAME=sync-job
JOB_ID=wh_home
rm -f "${FAKE_STATE}/tg_argv" "${FAKE_STATE}/tg_body"
notify_sync_fail 12
assert_file "tg_notify_wrote_argv" "${FAKE_STATE}/tg_argv"
assert_grep "tg_notify_url_token" "bottest-token-123/sendMessage" "${FAKE_STATE}/tg_argv"
assert_grep "tg_notify_body_chat" "chat_id=-100999" "${FAKE_STATE}/tg_body"
assert_grep "tg_notify_body_exit" "exit%3D12" "${FAKE_STATE}/tg_body"
assert_grep "tg_notify_body_job" "job%3Dwh_home" "${FAKE_STATE}/tg_body"

rm -f "${FAKE_STATE}/tg_argv" "${FAKE_STATE}/tg_body"
set +e
(LOG_FILE=$TEST_TMP/log_tg2; : >"$LOG_FILE"; sync_exit_status 24)
ec=$?
set -e
assert_eq "tg_exit_24_no_notify_ec" "0" "$ec"
assert_not_file "tg_exit_24_no_notify" "${FAKE_STATE}/tg_argv"

set +e
(LOG_FILE=$TEST_TMP/log_tg3; : >"$LOG_FILE"; sync_exit_status 12)
ec=$?
set -e
assert_eq "tg_exit_12_preserves_ec" "12" "$ec"
assert_file "tg_exit_12_notified" "${FAKE_STATE}/tg_argv"
unset TG_NOTIFY TG_BOT_TOKEN TG_CHAT_ID TG_API_BASE TG_FETCH JOB_ID

assert_grep "tg_env_example_notify" "^TG_NOTIFY=" "$PKG_DIR/.env.example"
assert_grep "tg_env_example_token" "^TG_BOT_TOKEN=" "$PKG_DIR/.env.example"
assert_grep "tg_env_example_chat" "^TG_CHAT_ID=" "$PKG_DIR/.env.example"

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

# mountpoint_is_mounted: exact field-2 match (not /mnt/nfs2 for /mnt/nfs)
mounts=$TEST_TMP/mounts.txt
printf '%s\n' \
	'192.168.2.88:/mnt/arch /mnt/nfs2 nfs4 ro 0 0' \
	'tmpfs /tmp tmpfs rw 0 0' >"$mounts"
INFRA_MOUNTS_FILE=$mounts
set +e
mountpoint_is_mounted /mnt/nfs
ec_nfs=$?
mountpoint_is_mounted /mnt/nfs2
ec_nfs2=$?
set -e
assert_eq "mount_exact_spares_nfs2" "1" "$ec_nfs"
assert_eq "mount_exact_hits_nfs2" "0" "$ec_nfs2"
printf '%s\n' '192.168.2.88:/mnt/arch /mnt/nfs nfs4 ro 0 0' >>"$mounts"
set +e
mountpoint_is_mounted /mnt/nfs
ec_nfs=$?
set -e
assert_eq "mount_exact_hits_nfs" "0" "$ec_nfs"
unset INFRA_MOUNTS_FILE

# sync_path_is_safe / sync_wh_denied_local_path
set +e
sync_path_is_safe "/home/ac"
ec=$?
set -e
assert_eq "path_safe_ok" "0" "$ec"
set +e
sync_path_is_safe "/home/ac's"
ec=$?
set -e
assert_eq "path_safe_rejects_quote" "1" "$ec"
set +e
sync_path_is_safe "/home/../etc"
ec=$?
set -e
assert_eq "path_safe_rejects_dotdot" "1" "$ec"

td=$TEST_TMP/out_wh/home
mkdir -p "$td/secret" "$TEST_TMP/victim"
echo x >"$td/secret/badfile"
echo keep >"$TEST_TMP/victim/keep"
set +e
got=$(sync_wh_denied_local_path "$td" /home /home/secret/badfile)
ec=$?
set -e
assert_eq "denied_local_ok_ec" "0" "$ec"
assert_eq "denied_local_ok_path" "$td/secret/badfile" "$got"
set +e
got=$(sync_wh_denied_local_path "$td" /home /home/../../victim/keep)
ec=$?
set -e
assert_eq "denied_local_blocks_escape_ec" "1" "$ec"
assert_file "denied_local_victim_intact" "$TEST_TMP/victim/keep"

# filter_our_rsync_ps: user@host + LOCAL_TARGET
REMOTE_USER=download
REMOTE_HOST=192.168.2.88
LOCAL_TARGET=$TEST_TMP/out_nfs
ours="10 root rsync -a download@192.168.2.88:/mnt/arch/ $TEST_TMP/out_nfs/"
other_user="11 root rsync -a other@192.168.2.88:/mnt/arch/ $TEST_TMP/out_nfs/"
other_dest="12 root rsync -a download@192.168.2.88:/mnt/arch/ /tmp/elsewhere/"
filtered=$(printf '%s\n' "$ours" "$other_user" "$other_dest" | filter_our_rsync_ps)
assert_grep "rsync_filter_keeps_ours" "^10 " <(echo "$filtered")
if echo "$filtered" | grep -qE '^11 |^12 '; then
	FAIL=$((FAIL + 1))
	printf '  FAIL rsync_filter_spares_unrelated\n'
else
	PASS=$((PASS + 1))
	printf '  PASS rsync_filter_spares_unrelated\n'
fi

assert_grep "ssh_strict_accept_new" "SSH_STRICT_HOSTKEY=.*accept-new|accept-new" "$INFRA_LIB_DIR/common.sh"
SSH_KEY=/tmp/k SSH_STRICT_HOSTKEY=accept-new SSH_DROPBEAR_KEEPALIVE=30
assert_grep "ssh_rsh_cmd_strict" "StrictHostKeyChecking=accept-new" <(ssh_rsh_cmd)
assert_grep "ssh_rsh_dropbear_K" " -K 30" <(ssh_rsh_cmd)
if ssh_rsh_cmd | grep -q ServerAlive; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_rsh_no_serveralive\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_rsh_no_serveralive\n'
fi
SSH_DROPBEAR_KEEPALIVE=0
if ssh_rsh_cmd | grep -q ' -K '; then
	FAIL=$((FAIL + 1))
	printf '  FAIL ssh_rsh_K_off\n'
else
	PASS=$((PASS + 1))
	printf '  PASS ssh_rsh_K_off\n'
fi
SSH_DROPBEAR_KEEPALIVE=30
RSYNC_IDLE_TIMEOUT=0
assert_eq "idle_timeout_off" "" "$(rsync_idle_timeout_arg || true)"
RSYNC_IDLE_TIMEOUT=300
assert_eq "idle_timeout_on" "--timeout=300" "$(rsync_idle_timeout_arg)"
RSYNC_IDLE_TIMEOUT=0
# sync_transport_dead: 30 always; 1 never (ssh transport)
SYNC_TRANSPORT=ssh REMOTE_USER=u REMOTE_HOST=h SSH_KEY=/dev/null
set +e
sync_transport_dead 30
_ec=$?
set -e
assert_eq "transport_dead_idle_30" "0" "$_ec"
set +e
sync_transport_dead 1
_ec=$?
set -e
assert_eq "transport_dead_other_ec" "1" "$_ec"
SYNC_TRANSPORT=local
set +e
sync_transport_dead 30
_ec=$?
set -e
assert_eq "transport_dead_local_never" "1" "$_ec"
SYNC_TRANSPORT=ssh

# ensure_sync_hdd_mount
LOG_FILE=$TEST_TMP/hdd.log
SKIP_HDD_MOUNT_CHECK=1
set +e
ensure_sync_hdd_mount
_ec=$?
set -e
assert_eq "hdd_mount_skip" "0" "$_ec"
SKIP_HDD_MOUNT_CHECK=0
HDD_MOUNT=/mnt/__infra_no_such_hdd__
MOUNT_HDD_BIN=$TEST_TMP/no-such-mount-hdd.sh
set +e
ensure_sync_hdd_mount
_ec=$?
set -e
assert_eq "hdd_mount_abort" "1" "$_ec"
assert_grep "hdd_mount_abort_msg" "still not mounted" "$LOG_FILE"
printf '#!/bin/sh\nexit 0\n' >"$TEST_TMP/fake-mount-hdd.sh"
chmod +x "$TEST_TMP/fake-mount-hdd.sh"
MOUNT_HDD_BIN=$TEST_TMP/fake-mount-hdd.sh
: >"$LOG_FILE"
set +e
ensure_sync_hdd_mount
_ec=$?
set -e
assert_eq "hdd_mount_recover_fail" "1" "$_ec"
assert_grep "hdd_mount_tried" "trying" "$LOG_FILE"
HDD_MOUNT=/mnt/sda1
MOUNT_HDD_BIN=/usr/bin/mount-hdd.sh

# sync_drop_caches writes 3 to override path
_dc=$TEST_TMP/drop_caches_unit
: >"$_dc"
SYNC_DROP_CACHES=1
SYNC_DROP_CACHES_PATH=$_dc
sync_drop_caches
assert_grep "drop_caches_wrote_3" "^3$" "$_dc"
SYNC_DROP_CACHES=0
echo 0 >"$_dc"
sync_drop_caches
assert_grep "drop_caches_disabled" "^0$" "$_dc"
SYNC_DROP_CACHES=1

# skip-compress default includes media; empty disables the flag
assert_grep "skip_compress_has_mp3" "mp3" <(rsync_skip_compress_arg)
assert_grep "skip_compress_flag" "^--skip-compress=" <(rsync_skip_compress_arg)
_old_skip=$SYNC_SKIP_COMPRESS
SYNC_SKIP_COMPRESS=
_got=$(rsync_skip_compress_arg || true)
assert_eq "skip_compress_empty_omits" "" "$_got"
SYNC_SKIP_COMPRESS=$_old_skip

# rotate_sync_log: rename when mtime older than SYNC_LOG_MAX_AGE_DAYS
LOG_FILE=$TEST_TMP/rot.log
echo oldstuff >"$LOG_FILE"
touch -t 202001011200 "$LOG_FILE" 2>/dev/null || touch -d "2020-01-01 12:00:00" "$LOG_FILE"
SYNC_LOG_MAX_AGE_DAYS=2
rotate_sync_log
assert_not_file "rotate_moved_away" "$LOG_FILE"
rotated=$(ls "$TEST_TMP"/rot.log.* 2>/dev/null | head -1)
assert_file "rotate_backup_exists" "$rotated"
assert_grep "rotate_keeps_content" "oldstuff" "$rotated"
# fresh log should not rotate
echo fresh >"$LOG_FILE"
touch "$LOG_FILE"
rotate_sync_log
assert_file "rotate_fresh_kept" "$LOG_FILE"
assert_grep "rotate_fresh_content" "fresh" "$LOG_FILE"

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
SYNC_NAME=sync-job
start_sync_comm_blocker sync
bare=$BLOCKER_PID
set +e
lock_pid_is_ours "$bare"
ec_bare=$?
set -e
kill "$bare" 2>/dev/null || true
wait "$bare" 2>/dev/null || true
assert_eq "lock_bare_sync_not_ours" "1" "$ec_bare"

start_sync_comm_blocker sync-job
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
# Simulate NUL-separated cmdline of: ash\0-c\0.../usr/bin/sync-job...
fake_cmd=$TEST_TMP/fake_cmdline
printf 'ash\0-c\0set +e; /usr/bin/sync-job --dry-run\0' >"$fake_cmd"
set +e
cmdline_has_exact_argv "$fake_cmd" "/usr/bin/sync-job"
ec_wrap=$?
set -e
assert_eq "ash_c_payload_not_exact_argv" "1" "$ec_wrap"
printf '/usr/bin/sync-job\0--dry-run\0' >"$fake_cmd"
set +e
cmdline_has_exact_argv "$fake_cmd" "/usr/bin/sync-job"
ec_real=$?
set -e
assert_eq "real_sync_nfs_exact_argv" "0" "$ec_real"
kill "$wrapper" 2>/dev/null || true
wait "$wrapper" 2>/dev/null || true

summary test_common
