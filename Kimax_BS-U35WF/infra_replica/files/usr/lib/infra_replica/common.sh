# Shared helpers for infra_replica on-device scripts.
# Caller sets INFRA_LIB (default /usr/lib/infra_replica) before sourcing.
# Sync jobs also set before use: LOG_FILE LOCK_FILE REMOTE_HOST SYNC_NAME
#   SYNC_PS_ERE SYNC_TEE_ERE EXCLUDE_PATTERNS SYNC_EXCLUDE_FILE

INFRA_LIB="${INFRA_LIB:-/usr/lib/infra_replica}"

run_with_timeout() {
	local timeout_duration=$1
	shift
	local cmd_pid count

	# 0 = no limit (multi-GB overnight syncs)
	if [ "$timeout_duration" = 0 ]; then
		"$@"
		return $?
	fi

	if command -v timeout >/dev/null 2>&1; then
		timeout "$timeout_duration" "$@"
	else
		"$@" &
		cmd_pid=$!
		count=0
		while [ "$count" -lt "$timeout_duration" ]; do
			if ! kill -0 "$cmd_pid" 2>/dev/null; then
				wait "$cmd_pid"
				return $?
			fi
			sleep 1
			count=$((count + 1))
		done
		kill -TERM "$cmd_pid" 2>/dev/null
		sleep 1
		kill -KILL "$cmd_pid" 2>/dev/null
		wait "$cmd_pid" 2>/dev/null
		return 124
	fi
}

# OpenSSH host-key policy for on-device sync/ssh (Dropbear still gets -y).
SSH_STRICT_HOSTKEY="${SSH_STRICT_HOSTKEY:-accept-new}"

# Return 0 if mp is an exact mountpoint (field 2). Override file via INFRA_MOUNTS_FILE.
mountpoint_is_mounted() {
	_mp=$1
	_mf=${INFRA_MOUNTS_FILE:-/proc/mounts}
	[ -n "$_mp" ] && [ -r "$_mf" ] || return 1
	awk -v mp="$_mp" '$2 == mp { found=1; exit } END { exit !found }' "$_mf"
}

# Reject shell-meta and `..` path components (config / remote path trust boundary).
sync_path_is_safe() {
	case "$1" in
	*\'* | *\"*) return 1 ;;
	esac
	case "/$1/" in
	*/../*) return 1 ;;
	esac
	return 0
}

# Map remote Permission-denied path → local path under TARGET_DIR only.
# usage: sync_wh_denied_local_path TARGET_DIR BACKUP_DIR REMOTE_PATH
# prints safe path on stdout; return 1 if unsafe / outside target.
sync_wh_denied_local_path() {
	_td=$1
	_bd=$2
	_rp=$3
	[ -n "$_td" ] && [ -n "$_bd" ] && [ -n "$_rp" ] || return 1
	sync_path_is_safe "$_rp" || return 1
	case "$_rp" in
	"$_bd"/*) _rel=${_rp#"$_bd"/} ;;
	"$_bd") _rel= ;;
	*) return 1 ;;
	esac
	case "$_rel" in
	/*) return 1 ;;
	esac
	sync_path_is_safe "$_rel" || return 1
	_td=${_td%/}
	[ -n "$_rel" ] && _local="$_td/$_rel" || _local="$_td"
	case "$_local" in
	"$_td" | "$_td"/*) printf '%s\n' "$_local"; return 0 ;;
	*) return 1 ;;
	esac
}

# stdin: ps lines → stdout: rsync rows for this job (user@host + LOCAL_TARGET dest).
filter_our_rsync_ps() {
	if [ -z "$REMOTE_USER" ] || [ -z "$REMOTE_HOST" ] || [ -z "$LOCAL_TARGET" ]; then
		cat >/dev/null
		return 0
	fi
	grep rsync | grep -F "$REMOTE_USER@$REMOTE_HOST" | grep -F "$LOCAL_TARGET"
}

# Direct children via /proc (BusyBox `ps w` has no PPID column)
list_child_pids() {
	local parent=$1 d pid ppid
	if command -v pgrep >/dev/null 2>&1; then
		pgrep -P "$parent" 2>/dev/null || true
		return 0
	fi
	for d in /proc/[0-9]*; do
		pid=${d#/proc/}
		[ "$pid" = "$parent" ] && continue
		[ -r "$d/status" ] || continue
		ppid=$(awk '/^PPid:/{print $2; exit}' "$d/status" 2>/dev/null) || continue
		[ "$ppid" = "$parent" ] && echo "$pid"
	done
	return 0
}

# Filter ps-like lines: keep rows whose field 1 != SELF (exact, not substring).
# usage: ps | ps_not_self   OR   ps_not_self_from 12 < lines
ps_not_self() {
	awk -v self=$$ '$1 != self {print}'
}

ps_not_self_from() {
	awk -v self="$1" '$1 != self {print}'
}

log_message() {
	echo "$(date '+%Y-%m-%d %H:%M:%S'): $1" | tee -a "$LOG_FILE"
}

# Exclusive create (noclobber). Caller must rm stale/force locks first.
create_lock() {
	if ! (set -C; echo $$ >"$LOCK_FILE") 2>/dev/null; then
		log_message "ERROR: Failed to create lock file"
		exit 1
	fi
}

remove_lock() {
	rm -f "$LOCK_FILE"
}

# Writes exclude file; prints --exclude-from=PATH (no quoted --exclude=)
build_exclude_args() {
	local exclude_file="${SYNC_EXCLUDE_FILE:-/tmp/rsync_exclude_$$}"
	local pattern
	echo "# Rsync exclude patterns" >"$exclude_file"
	for pattern in $EXCLUDE_PATTERNS; do
		echo "$pattern" >>"$exclude_file"
	done
	echo "--exclude-from=$exclude_file"
}

# Run cmd with timeout; capture status before tee (ash has no PIPESTATUS).
# Sets RUN_LOGGED_OUT to temp path; caller must rm it.
# usage: run_logged TIMEOUT -- cmd args...
run_logged() {
	local rl_timeout=$1 rl_ec
	shift
	[ "$1" = "--" ] && shift
	RUN_LOGGED_OUT=$(mktemp)
	run_with_timeout "$rl_timeout" "$@" >"$RUN_LOGGED_OUT" 2>&1
	rl_ec=$?
	tee -a "$LOG_FILE" <"$RUN_LOGGED_OUT"
	return $rl_ec
}

# Return 0 if NUL-separated cmdline file has an exact argv equal to WANT.
cmdline_has_exact_argv() {
	local cmdline_file=$1 want=$2
	[ -r "$cmdline_file" ] || return 1
	tr '\0' '\n' <"$cmdline_file" 2>/dev/null | grep -qx "$want"
}

# Return 0 if PID's comm/cmdline is this sync job (SYNC_NAME only — never bare "sync").
# Cmdline match is exact argv (avoids false positive on `ash -c '...sync-nfs...'`).
lock_pid_is_ours() {
	local lock_pid=$1
	[ -n "$lock_pid" ] && [ -d "/proc/$lock_pid" ] || return 1
	grep -qE "^(${SYNC_NAME})$" "/proc/$lock_pid/comm" 2>/dev/null && return 0
	cmdline_has_exact_argv "/proc/$lock_pid/cmdline" "/usr/bin/${SYNC_NAME}" && return 0
	cmdline_has_exact_argv "/proc/$lock_pid/cmdline" "${SYNC_NAME}" && return 0
	[ -n "${NFS_SOURCE:-}" ] && cmdline_has_exact_argv "/proc/$lock_pid/cmdline" "$NFS_SOURCE" && return 0
	return 1
}

# Return 0 if this sync job appears already running.
# Uses: LOCK_FILE REMOTE_HOST SYNC_NAME SYNC_PS_ERE [NFS_SOURCE]
check_sync_running() {
	local lock_pid running_rsync rsync_pid running_sync
	if [ -f "$LOCK_FILE" ]; then
		lock_pid=$(cat "$LOCK_FILE" 2>/dev/null)
		if [ -n "$lock_pid" ] && [ -d "/proc/$lock_pid" ]; then
			if lock_pid_is_ours "$lock_pid"; then
				log_message "Sync already in progress (PID: $lock_pid)"
				return 0
			fi
			log_message "Stale lock file found, cleaning up"
			rm -f "$LOCK_FILE"
		else
			if [ -f "$LOCK_FILE" ]; then
				log_message "Lock file PID dead, removing stale lock"
				rm -f "$LOCK_FILE"
			fi
		fi
	fi

	running_rsync=$(ps | grep -v grep | grep -v "{${SYNC_NAME}}" | filter_our_rsync_ps | ps_not_self)
	if [ -n "$running_rsync" ]; then
		log_message "Found running rsync process: $running_rsync"
		rsync_pid=$(echo "$running_rsync" | awk '{print $1}' | head -1)
		echo "$rsync_pid" >"$LOCK_FILE"
		return 0
	fi

	# Candidate ps lines may include wrappers (`ash -c ...sync-nfs...`); verify each PID.
	running_sync=$(ps | grep -v grep | grep -v "{${SYNC_NAME}}" | grep -E "$SYNC_PS_ERE" | ps_not_self)
	if [ -n "$running_sync" ]; then
		_cand_pids=$(echo "$running_sync" | awk '{print $1}')
		for _cand in $_cand_pids; do
			if lock_pid_is_ours "$_cand"; then
				log_message "Found running sync script: $running_sync"
				return 0
			fi
		done
	fi
	return 1
}

kill_existing_syncs() {
	local rsync_pids tee_pids sync_pids pid
	log_message "Killing existing sync processes..."

	rsync_pids=$(ps | grep -v grep | filter_our_rsync_ps | ps_not_self | awk '{print $1}')
	for pid in $rsync_pids; do
		if [ -n "$pid" ]; then
			log_message "Killing rsync process PID: $pid"
			kill -TERM "$pid" 2>/dev/null
			sleep 1
			if kill -0 "$pid" 2>/dev/null; then
				kill -KILL "$pid" 2>/dev/null
			fi
		fi
	done

	tee_pids=$(ps | grep -v grep | grep -E "$SYNC_TEE_ERE" | ps_not_self | awk '{print $1}')
	for pid in $tee_pids; do
		if [ -n "$pid" ]; then
			log_message "Killing tee process PID: $pid"
			kill -TERM "$pid" 2>/dev/null
		fi
	done

	sync_pids=$(ps | grep -v grep | grep -E "$SYNC_PS_ERE" | ps_not_self | awk '{print $1}')
	for pid in $sync_pids; do
		if [ -n "$pid" ] && lock_pid_is_ours "$pid"; then
			log_message "Killing sync script PID: $pid"
			kill -TERM "$pid" 2>/dev/null
		fi
	done

	rm -f "$LOCK_FILE"
	sleep 2
}

# Shared SSH key + connectivity + target dir + low-disk warn.
sync_check_ssh_and_target() {
	local available_kb
	if [ ! -f "$SSH_KEY" ]; then
		log_message "ERROR: SSH key not found at $SSH_KEY"
		return 1
	fi
	log_message "Testing SSH connectivity to $REMOTE_USER@$REMOTE_HOST"
	if ! run_with_timeout "$SSH_TIMEOUT" ssh -i "$SSH_KEY" -y -o "StrictHostKeyChecking=$SSH_STRICT_HOSTKEY" \
		"$REMOTE_USER@$REMOTE_HOST" "echo 'SSH connection successful'" >/dev/null 2>&1; then
		log_message "ERROR: Cannot connect to $REMOTE_USER@$REMOTE_HOST via SSH"
		return 1
	fi
	if ! mkdir -p "$LOCAL_TARGET"; then
		log_message "ERROR: Cannot create target directory $LOCAL_TARGET"
		return 1
	fi
	available_kb=$(df "$LOCAL_TARGET" | awk 'NR==2 {print $4}')
	if [ "$available_kb" -lt 1048576 ]; then
		log_message "WARNING: Low disk space in target: $((available_kb / 1024))MB available"
	fi
	return 0
}

sync_interrupt_cleanup() {
	local pid
	log_message "Sync interrupted, cleaning up..."
	for pid in $(list_child_pids $$); do
		[ -n "$pid" ] && kill -TERM "$pid" 2>/dev/null
	done
	remove_lock
	rm -f "${SYNC_EXCLUDE_FILE:-}" "$@"
	exit 1
}

sync_exit_status() {
	local sync_result=$1
	if [ "$sync_result" -eq 0 ]; then
		log_message "Sync completed successfully"
		exit 0
	elif [ "$sync_result" -eq 24 ]; then
		log_message "Sync completed with warnings (some files vanished during transfer)"
		exit 0
	else
		log_message "Sync failed with exit code: $sync_result"
		exit "$sync_result"
	fi
}
