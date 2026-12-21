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

# stdin: ps lines → stdout: rsync rows for this job.
# ssh transport: user@host + LOCAL_TARGET; local (nfs): LOCAL_TARGET only.
filter_our_rsync_ps() {
	if [ -z "$LOCAL_TARGET" ]; then
		cat >/dev/null
		return 0
	fi
	if [ "${SYNC_TRANSPORT:-ssh}" = local ]; then
		grep rsync | grep -F "$LOCAL_TARGET"
		return 0
	fi
	if [ -z "$REMOTE_USER" ] || [ -z "$REMOTE_HOST" ]; then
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

# Rotate LOG_FILE when mtime is >= SYNC_LOG_MAX_AGE_DAYS (default 2).
# Renames to LOG_FILE.YYYYMMDD_HHMMSS; drops prior rotations older than the same age.
SYNC_LOG_MAX_AGE_DAYS="${SYNC_LOG_MAX_AGE_DAYS:-2}"

rotate_sync_log() {
	[ -n "${LOG_FILE:-}" ] || return 0
	[ -f "$LOG_FILE" ] || return 0
	_age_sec=$((SYNC_LOG_MAX_AGE_DAYS * 86400))
	_now=$(date +%s)
	_mt=$(stat -c %Y "$LOG_FILE" 2>/dev/null || echo "$_now")
	if [ $((_now - _mt)) -ge "$_age_sec" ]; then
		_bak="${LOG_FILE}.$(date +%Y%m%d_%H%M%S)"
		mv "$LOG_FILE" "$_bak" 2>/dev/null || return 0
		# prune older rotated copies
		for _old in "$LOG_FILE".*; do
			[ -f "$_old" ] || continue
			[ "$_old" = "$_bak" ] && continue
			_omt=$(stat -c %Y "$_old" 2>/dev/null || echo "$_now")
			[ $((_now - _omt)) -ge "$_age_sec" ] && rm -f "$_old"
		done
	fi
	return 0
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

# Ensure USB HDD mount for sync targets under HDD_MOUNT (default /mnt/sda1).
# If missing: run mount-hdd.sh once; fail if still unmounted. SKIP_HDD_MOUNT_CHECK=1 to skip.
ensure_sync_hdd_mount() {
	_mp=${HDD_MOUNT:-/mnt/sda1}
	[ "${SKIP_HDD_MOUNT_CHECK:-0}" = 1 ] && return 0
	if grep -q " ${_mp} " /proc/mounts 2>/dev/null; then
		return 0
	fi
	# LOG_FILE may be on the HDD — use a tmp log until mounted.
	[ -n "${LOG_FILE:-}" ] || LOG_FILE=/tmp/sync-job-hdd.log
	_mh=${MOUNT_HDD_BIN:-/usr/bin/mount-hdd.sh}
	log_message "WARNING: $_mp not mounted — trying $_mh"
	if [ -x "$_mh" ]; then
		"$_mh" || true
	else
		log_message "ERROR: $_mh missing"
	fi
	if grep -q " ${_mp} " /proc/mounts 2>/dev/null; then
		log_message "HDD mounted at $_mp — continuing"
		return 0
	fi
	log_message "ERROR: $_mp still not mounted — aborting sync"
	return 1
}

# Shared SSH key + connectivity + target dir + low-disk warn.
sync_check_ssh_and_target() {
	local available_kb
	rotate_sync_log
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

# URL-encode stdin → stdout (RFC 3986 unreserved left as-is). Ash/BusyBox safe.
telegram_urlencode() {
	awk '
	BEGIN { for (i = 0; i < 256; i++) ord[sprintf("%c", i)] = i }
	{
		n = length($0)
		for (i = 1; i <= n; i++) {
			c = substr($0, i, 1)
			if (c ~ /[A-Za-z0-9_.~-]/) printf "%s", c
			else printf "%%%02X", ord[c]
		}
	}'
}

# Fail notify via Telegram Bot API. Never changes sync exit.
# Enable: TG_NOTIFY=1 plus TG_BOT_TOKEN + TG_CHAT_ID (from /etc/infra_replica.env).
# Optional: TG_API_BASE (default https://api.telegram.org), TG_TIMEOUT (15),
# TG_FETCH (override binary; else uclient-fetch, then wget).
notify_sync_fail() {
	_ec=$1
	[ "${TG_NOTIFY:-0}" = 1 ] || return 0
	[ -n "${TG_BOT_TOKEN:-}" ] && [ -n "${TG_CHAT_ID:-}" ] || return 0
	_fetch=${TG_FETCH:-}
	if [ -z "$_fetch" ]; then
		if command -v uclient-fetch >/dev/null 2>&1; then
			_fetch=uclient-fetch
		elif command -v wget >/dev/null 2>&1; then
			_fetch=wget
		else
			log_message "WARNING: telegram notify skipped (no uclient-fetch/wget)"
			return 0
		fi
	fi
	_host=$(hostname 2>/dev/null || echo openwrt)
	_msg="${_host} ${SYNC_NAME:-sync} failed exit=${_ec}"
	[ -n "${JOB_ID:-}" ] && _msg="${_msg} job=${JOB_ID}"
	_text=$(printf '%s' "$_msg" | telegram_urlencode)
	_cid=$(printf '%s' "$TG_CHAT_ID" | telegram_urlencode)
	_base=${TG_API_BASE:-https://api.telegram.org}
	_url="${_base}/bot${TG_BOT_TOKEN}/sendMessage"
	_body="chat_id=${_cid}&text=${_text}&disable_web_page_preview=1"
	# Two-arg --post-data so ash and fakes see the body as its own argv.
	if ! "$_fetch" -q -O /dev/null --timeout="${TG_TIMEOUT:-15}" --post-data "$_body" "$_url" 2>/dev/null; then
		log_message "WARNING: telegram notify failed"
	fi
	return 0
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
		notify_sync_fail "$sync_result"
		exit "$sync_result"
	fi
}

# Auto-split large remote trees so rsync file-lists fit in low RAM (MT7620).
# SYNC_MAX_FILES (default 20000): split when remote regular-file count exceeds this.
# SYNC_SPLIT_ON_OOM (default 1): on rsync exit 12/137, split children and retry.
# SYNC_SPLIT_MAX_DEPTH (default 8): recursion ceiling.
# SYNC_DRY_RUN=1 → rsync -n (no --delete).
# Optional SYNC_RSYNC_EXTRA: extra rsync argv (e.g. --ignore-errors).
# RSYNC_IDLE_TIMEOUT: rsync --timeout=SEC (I/O idle); 0/empty = off. Job opt idle_timeout=.
# SSH_DROPBEAR_KEEPALIVE: dbclient -K N (Dropbear; 3 missed → drop). 0 = off. Not OpenSSH ServerAlive*.
SYNC_MAX_FILES="${SYNC_MAX_FILES:-20000}"
SYNC_SPLIT_ON_OOM="${SYNC_SPLIT_ON_OOM:-1}"
SYNC_SPLIT_MAX_DEPTH="${SYNC_SPLIT_MAX_DEPTH:-8}"
RSYNC_IDLE_TIMEOUT="${RSYNC_IDLE_TIMEOUT:-0}"
SSH_DROPBEAR_KEEPALIVE="${SSH_DROPBEAR_KEEPALIVE:-30}"

# -z with --skip-compress=LIST (/ separated). Default = media/archives (skip zlib).
# Set empty to omit the flag (compress everything). Override via env / infra_replica.env.
SYNC_SKIP_COMPRESS="${SYNC_SKIP_COMPRESS:-3gp/aac/aif/aiff/ape/asf/avi/bz2/deb/dmg/flac/flv/gif/gz/heic/heif/iso/jar/jpeg/jpg/lz/lz4/lzma/lzo/m2ts/m4a/m4v/mka/mkv/mov/mp3/mp4/mpeg/mpg/mts/oga/ogg/ogv/opus/png/rar/rpm/rz/tbz/tgz/tlz/ts/txz/tzst/vob/war/wav/webm/webp/wma/wmv/xz/z/zip/zst/7z}"

# Prints --skip-compress=... or nothing if SYNC_SKIP_COMPRESS is empty.
rsync_skip_compress_arg() {
	[ -n "$SYNC_SKIP_COMPRESS" ] || return 0
	printf '%s\n' "--skip-compress=$SYNC_SKIP_COMPRESS"
}

# Prints --timeout=N or nothing.
rsync_idle_timeout_arg() {
	case "${RSYNC_IDLE_TIMEOUT:-0}" in
	'' | 0 | *[!0-9]*) return 0 ;;
	esac
	printf '%s\n' "--timeout=$RSYNC_IDLE_TIMEOUT"
}

# ssh argv for rsync --rsh= (Dropbear -K; hang detect also = rsync --timeout).
ssh_rsh_cmd() {
	_rsh="ssh -i $SSH_KEY -y -o StrictHostKeyChecking=${SSH_STRICT_HOSTKEY:-accept-new}"
	case "${SSH_DROPBEAR_KEEPALIVE:-0}" in
	'' | 0 | *[!0-9]*) ;;
	*) _rsh="$_rsh -K $SSH_DROPBEAR_KEEPALIVE" ;;
	esac
	printf '%s' "$_rsh"
}

# Reclaim page cache before a chunk (128MiB Kimax). SYNC_DROP_CACHES=0 to disable.
# SYNC_DROP_CACHES_PATH override for tests (default /proc/sys/vm/drop_caches).
SYNC_DROP_CACHES="${SYNC_DROP_CACHES:-1}"
SYNC_DROP_CACHES_PATH="${SYNC_DROP_CACHES_PATH:-/proc/sys/vm/drop_caches}"

sync_drop_caches() {
	[ "$SYNC_DROP_CACHES" = 1 ] || return 0
	sync 2>/dev/null || true
	echo 3 >"$SYNC_DROP_CACHES_PATH" 2>/dev/null || true
}

# Transport for sync_remote_tree / rsync_*: ssh (default) or local (nfs mount path).
SYNC_TRANSPORT="${SYNC_TRANSPORT:-ssh}"

# </dev/null: Dropbear ignores -n; must not steal stdin from split while-read.
remote_ssh() {
	run_with_timeout "${1:-0}" ssh -i "$SSH_KEY" -y -o "StrictHostKeyChecking=$SSH_STRICT_HOSTKEY" \
		"$REMOTE_USER@$REMOTE_HOST" "$2" </dev/null
}

# Print regular-file count under source absolute path (remote via ssh, or local).
remote_file_count() {
	_rp=$1
	sync_path_is_safe "$_rp" || return 1
	if [ "$SYNC_TRANSPORT" = local ]; then
		_out=$(find "$_rp" -type f 2>/dev/null | wc -l) || return 1
		printf '%s\n' "$_out" | tr -dc '0-9'
		[ -n "$(printf '%s\n' "$_out" | tr -dc '0-9')" ]
		return $?
	fi
	_out=$(remote_ssh "${SYNC_COUNT_TIMEOUT:-0}" "find '$_rp' -type f 2>/dev/null | wc -l") || return 1
	printf '%s\n' "$_out" | tr -dc '0-9'
	[ -n "$(printf '%s\n' "$_out" | tr -dc '0-9')" ]
}

# Print absolute paths of immediate child directories (one per line).
remote_list_dirs() {
	_rp=$1
	sync_path_is_safe "$_rp" || return 1
	if [ "$SYNC_TRANSPORT" = local ]; then
		find "$_rp" -mindepth 1 -maxdepth 1 -type d 2>/dev/null
		return 0
	fi
	remote_ssh "${SYNC_COUNT_TIMEOUT:-0}" "find '$_rp' -mindepth 1 -maxdepth 1 -type d 2>/dev/null"
}

# Print basenames of all immediate children (files + dirs).
remote_list_child_basenames() {
	_rp=$1
	sync_path_is_safe "$_rp" || return 1
	if [ "$SYNC_TRANSPORT" = local ]; then
		find "$_rp" -mindepth 1 -maxdepth 1 2>/dev/null | sed 's|.*/||'
		return 0
	fi
	remote_ssh "${SYNC_COUNT_TIMEOUT:-0}" \
		"find '$_rp' -mindepth 1 -maxdepth 1 2>/dev/null | sed 's|.*/||'"
}

# Source argv for rsync: local path or user@host:path/
rsync_src_spec() {
	_abs=$1
	if [ "$SYNC_TRANSPORT" = local ]; then
		printf '%s\n' "$_abs/"
	else
		printf '%s\n' "$REMOTE_USER@$REMOTE_HOST:$_abs/"
	fi
}

# One rsync of remote_abs/ → local_abs/. Uses build_exclude_args + SYNC_*.
rsync_tree_once() {
	_remote_abs=$1
	_local_abs=$2
	sync_drop_caches
	_exclude_args=$(build_exclude_args)
	_skip=$(rsync_skip_compress_arg)
	_idle=$(rsync_idle_timeout_arg)
	_src=$(rsync_src_spec "$_remote_abs")
	_rsh=$(ssh_rsh_cmd)
	if [ "${SYNC_DRY_RUN:-0}" = 1 ]; then
		if [ "$SYNC_TRANSPORT" = local ]; then
			run_logged "$RSYNC_TIMEOUT" -- rsync -avzn \
				--stats --human-readable \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		else
			run_logged "$RSYNC_TIMEOUT" -- rsync -avzn \
				--stats --human-readable --rsh="$_rsh" \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		fi
	else
		if [ "$SYNC_TRANSPORT" = local ]; then
			run_logged "$RSYNC_TIMEOUT" -- rsync -avz \
				--stats --delete --human-readable \
				--partial --partial-dir=.rsync-partial \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		else
			run_logged "$RSYNC_TIMEOUT" -- rsync -avz \
				--stats --delete --human-readable \
				--partial --partial-dir=.rsync-partial --rsh="$_rsh" \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		fi
	fi
	_ec=$?
	[ "${SYNC_KEEP_RUN_LOGGED:-0}" = 1 ] || rm -f "$RUN_LOGGED_OUT"
	return $_ec
}

# Files at this level only (no recurse into subdirs). No --delete of excluded dirs.
rsync_level_files() {
	_remote_abs=$1
	_local_abs=$2
	sync_drop_caches
	_exclude_args=$(build_exclude_args)
	_skip=$(rsync_skip_compress_arg)
	_idle=$(rsync_idle_timeout_arg)
	_src=$(rsync_src_spec "$_remote_abs")
	_rsh=$(ssh_rsh_cmd)
	if [ "${SYNC_DRY_RUN:-0}" = 1 ]; then
		if [ "$SYNC_TRANSPORT" = local ]; then
			run_logged "$RSYNC_TIMEOUT" -- rsync -avzn \
				--stats --human-readable --exclude='*/' \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		else
			run_logged "$RSYNC_TIMEOUT" -- rsync -avzn \
				--stats --human-readable --exclude='*/' --rsh="$_rsh" \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		fi
	else
		if [ "$SYNC_TRANSPORT" = local ]; then
			run_logged "$RSYNC_TIMEOUT" -- rsync -avz \
				--stats --human-readable --partial --partial-dir=.rsync-partial \
				--exclude='*/' \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		else
			run_logged "$RSYNC_TIMEOUT" -- rsync -avz \
				--stats --human-readable --partial --partial-dir=.rsync-partial \
				--exclude='*/' --rsh="$_rsh" \
				$_exclude_args $_skip $_idle ${SYNC_RSYNC_EXTRA:-} \
				"$_src" "$_local_abs/"
		fi
	fi
	_ec=$?
	[ "${SYNC_KEEP_RUN_LOGGED:-0}" = 1 ] || rm -f "$RUN_LOGGED_OUT"
	return $_ec
}

# Drop local children whose basename is not on the remote (split-mode --delete).
prune_local_not_on_remote() {
	_remote_abs=$1
	_local_abs=$2
	[ "${SYNC_DRY_RUN:-0}" = 1 ] && return 0
	_names=$(mktemp)
	remote_list_child_basenames "$_remote_abs" >"$_names" || {
		rm -f "$_names"
		return 1
	}
	for _ent in "$_local_abs"/* "$_local_abs"/.[!.]* "$_local_abs"/..?*; do
		[ -e "$_ent" ] || continue
		_base=${_ent##*/}
		[ "$_base" = "*" ] && continue
		grep -Fxq "$_base" "$_names" 2>/dev/null && continue
		log_message "Pruning local orphan: $_ent"
		rm -rf "$_ent"
	done
	rm -f "$_names"
	return 0
}

rsync_oom_exit() {
	[ "$1" -eq 12 ] || [ "$1" -eq 137 ]
}

# Return 0 if the sync transport looks dead (SSH unreachable / idle timeout).
# Exit 255 → always; 30 → rsync --timeout idle; 12 → only if a follow-up SSH probe fails.
# local/nfs transport → never (return 1). Used before OOM-split and by ssh_retries.
sync_transport_dead() {
	_ec=$1
	[ "${SYNC_TRANSPORT:-ssh}" = ssh ] || return 1
	[ -n "${REMOTE_USER:-}" ] && [ -n "${REMOTE_HOST:-}" ] || return 1
	[ -n "${SSH_KEY:-}" ] || return 1
	if [ "$_ec" -eq 255 ] || [ "$_ec" -eq 30 ]; then
		return 0
	fi
	if [ "$_ec" -eq 12 ]; then
		if ! run_with_timeout "${SSH_TIMEOUT:-30}" ssh -i "$SSH_KEY" -y \
			-o "StrictHostKeyChecking=${SSH_STRICT_HOSTKEY:-accept-new}" \
			"$REMOTE_USER@$REMOTE_HOST" "echo ok" </dev/null >/dev/null 2>&1; then
			return 0
		fi
	fi
	return 1
}

# True if basename matches an EXCLUDE_PATTERNS entry (so split skips e.g. download/).
child_basename_excluded() {
	_cb=$1
	_pat=
	for _pat in $EXCLUDE_PATTERNS; do
		_p=${_pat%/}
		[ -n "$_p" ] || continue
		case "$_cb" in
		"$_p" | "$_pat") return 0 ;;
		esac
	done
	return 1
}

# Recursive sync with file-count / OOM split.
# usage: sync_remote_tree REMOTE_ABS LOCAL_ABS [depth [force_split]]
# All temps are local — nested split must not clobber parent _parent_local / _dirlist.
sync_remote_tree() {
	local _s_depth _s_force _do_split _cnt _dirlist _overall _have_dirs
	local _parent_remote _parent_local _child _base _ec

	_s_depth=${3:-0}
	_s_force=${4:-0}

	sync_path_is_safe "$1" || {
		log_message "ERROR: Unsafe remote path: $1"
		return 1
	}
	mkdir -p "$2" || return 1

	if [ "$_s_depth" -ge "$SYNC_SPLIT_MAX_DEPTH" ]; then
		log_message "WARNING: max split depth at $1 — single rsync"
		rsync_tree_once "$1" "$2"
		return $?
	fi

	_do_split=0
	if [ "$_s_force" = 1 ]; then
		_do_split=1
	else
		_cnt=$(remote_file_count "$1") || _cnt=$((SYNC_MAX_FILES + 1))
		if [ -n "$_cnt" ] && [ "$_cnt" -gt "$SYNC_MAX_FILES" ]; then
			log_message "Splitting $1 ($_cnt files > $SYNC_MAX_FILES)"
			_do_split=1
		fi
	fi

	if [ "$_do_split" = 0 ]; then
		rsync_tree_once "$1" "$2"
		_ec=$?
		if rsync_oom_exit "$_ec" && [ "$SYNC_SPLIT_ON_OOM" = 1 ]; then
			if sync_transport_dead "$_ec"; then
				log_message "rsync exit $_ec with transport dead at $1 — not OOM-splitting"
				return $_ec
			fi
			log_message "rsync exit $_ec (OOM?) at $1 — splitting children"
			sync_remote_tree "$1" "$2" "$_s_depth" 1
			return $?
		fi
		return $_ec
	fi

	_dirlist=$(mktemp)
	if ! remote_list_dirs "$1" >"$_dirlist"; then
		rm -f "$_dirlist"
		if sync_transport_dead 12; then
			log_message "ERROR: cannot list children of $1 (transport dead)"
			return 12
		fi
		log_message "ERROR: cannot list children of $1"
		return 1
	fi

	_overall=0
	_have_dirs=0
	_parent_remote=$1
	_parent_local=$2
	while IFS= read -r _child || [ -n "$_child" ]; do
		[ -z "$_child" ] && continue
		_base=${_child##*/}
		if child_basename_excluded "$_base"; then
			log_message "Skipping excluded child: $_child"
			continue
		fi
		_have_dirs=1
		sync_remote_tree "$_child" "$_parent_local/$_base" $((_s_depth + 1)) 0
		_ec=$?
		if [ "$_ec" -ne 0 ] && [ "$_ec" -ne 24 ]; then
			_overall=$_ec
			# Don't walk siblings on a dead SSH — outer ssh_retries will restart.
			if sync_transport_dead "$_ec"; then
				rm -f "$_dirlist"
				return $_ec
			fi
		fi
	done <"$_dirlist"
	rm -f "$_dirlist"

	if [ "$_have_dirs" = 0 ] && [ "$_s_force" = 1 ]; then
		log_message "WARNING: no subdirs to split under $_parent_remote — retrying as one unit"
		rsync_tree_once "$_parent_remote" "$_parent_local"
		return $?
	fi

	rsync_level_files "$_parent_remote" "$_parent_local"
	_ec=$?
	if [ "$_ec" -ne 0 ] && [ "$_ec" -ne 24 ]; then
		_overall=$_ec
	fi

	prune_local_not_on_remote "$_parent_remote" "$_parent_local" || true

	return $_overall
}
