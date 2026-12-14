# Job table for sync-job / sync-nfs / sync-wh.
# Line: id|proto|endpoint|remote|local|opt=val opt=val...
# proto: ssh | nfs (unknown → fail). Unknown opts → one-line warn, ignored.
# Requires common.sh already sourced.

# Parse JOB_LINE → JOB_ID JOB_PROTO JOB_ENDPOINT JOB_REMOTE JOB_LOCAL JOB_OPTS
sync_job_parse_line() {
	JOB_LINE=$1
	JOB_ID=
	JOB_PROTO=
	JOB_ENDPOINT=
	JOB_REMOTE=
	JOB_LOCAL=
	JOB_OPTS=
	# strip CR / leading trailing space
	JOB_LINE=$(printf '%s' "$JOB_LINE" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
	[ -n "$JOB_LINE" ] || return 1
	case "$JOB_LINE" in
	\#*) return 1 ;;
	esac
	JOB_ID=${JOB_LINE%%|*}
	_rest=${JOB_LINE#*|}
	[ "$JOB_ID" != "$JOB_LINE" ] && [ -n "$JOB_ID" ] || return 1
	JOB_PROTO=${_rest%%|*}
	_rest=${_rest#*|}
	[ "$JOB_PROTO" != "${JOB_LINE#*|}" ] || return 1
	JOB_ENDPOINT=${_rest%%|*}
	_rest=${_rest#*|}
	JOB_REMOTE=${_rest%%|*}
	_rest=${_rest#*|}
	JOB_LOCAL=${_rest%%|*}
	if [ "$JOB_LOCAL" = "$_rest" ]; then
		JOB_OPTS=
	else
		JOB_OPTS=${_rest#*|}
	fi
	[ -n "$JOB_PROTO" ] && [ -n "$JOB_ENDPOINT" ] && [ -n "$JOB_LOCAL" ] || return 1
	return 0
}

# Print opt value from JOB_OPTS (key=value …). Empty if missing.
sync_job_opt() {
	_want=$1
	_default=${2:-}
	_tok=
	for _tok in $JOB_OPTS; do
		case "$_tok" in
		"$_want"=*)
			printf '%s\n' "${_tok#*=}"
			return 0
			;;
		esac
	done
	[ -n "$_default" ] && printf '%s\n' "$_default"
	return 0
}

# Warn on opts that core/handlers do not recognize (forward-compatible).
sync_job_warn_unknown_opts() {
	_known="excludes excludes_file split max_files timeout key strict_hostkey perm_scrub ignore_errors mount mountpoint nfs_opts log lock ssh_timeout"
	_tok=
	for _tok in $JOB_OPTS; do
		_k=${_tok%%=*}
		[ -n "$_k" ] || continue
		case " $_known " in
		*" $_k "*) ;;
		*) log_message "WARNING: job $JOB_ID: ignoring unknown opt $_k" ;;
		esac
	done
}

# Apply shared opts onto globals used by common.sh helpers.
sync_job_apply_shared_opts() {
	_ex=$(sync_job_opt excludes)
	if [ -n "$_ex" ]; then
		EXCLUDE_PATTERNS=$_ex
	fi
	_mf=$(sync_job_opt max_files)
	if [ -n "$_mf" ]; then
		SYNC_MAX_FILES=$_mf
	fi
	_to=$(sync_job_opt timeout)
	if [ -n "$_to" ]; then
		RSYNC_TIMEOUT=$_to
	fi
	_sto=$(sync_job_opt ssh_timeout)
	if [ -n "$_sto" ]; then
		SSH_TIMEOUT=$_sto
	fi
	_key=$(sync_job_opt key)
	if [ -n "$_key" ]; then
		SSH_KEY=$_key
	fi
	_shk=$(sync_job_opt strict_hostkey)
	if [ -n "$_shk" ]; then
		SSH_STRICT_HOSTKEY=$_shk
	fi
	SYNC_RSYNC_EXTRA=
	_ie=$(sync_job_opt ignore_errors 0)
	if [ "$_ie" = 1 ]; then
		SYNC_RSYNC_EXTRA=--ignore-errors
	fi
	_split=$(sync_job_opt split 1)
	# split=0 → force SYNC_MAX_FILES very high so tree does not split
	if [ "$_split" = 0 ]; then
		SYNC_MAX_FILES=999999999
	fi
}

# ash-safe: print matching line from SYNC_JOBS.
sync_job_find_line() {
	_id=$1
	_tmp=$(mktemp)
	printf '%s\n' "${SYNC_JOBS:-}" >"$_tmp"
	_found=
	while IFS= read -r _line || [ -n "$_line" ]; do
		_line=$(printf '%s' "$_line" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
		[ -n "$_line" ] || continue
		case "$_line" in \#*) continue ;; esac
		_lid=${_line%%|*}
		if [ "$_lid" = "$_id" ]; then
			_found=$_line
			break
		fi
	done <"$_tmp"
	rm -f "$_tmp"
	[ -n "$_found" ] || return 1
	printf '%s\n' "$_found"
	return 0
}

# Synthesize arch job from ARCH_* (legacy). Excludes stay in EXCLUDE_PATTERNS (spaces).
sync_job_legacy_arch() {
	_host=${ARCH_REMOTE_HOST:-192.168.2.88}
	_user=${ARCH_REMOTE_USER:-download}
	_path=${ARCH_REMOTE_PATH:-/mnt/arch}
	_local=${ARCH_LOCAL_TARGET:-/mnt/sda1/nfs}
	_mf=${ARCH_SYNC_MAX_FILES:-${SYNC_MAX_FILES:-20000}}
	_log=${ARCH_LOG_FILE:-/mnt/sda1/rsync_sync.log}
	_lock=${ARCH_LOCK_FILE:-/var/run/rsync_sync.lock}
	_sto=${ARCH_SSH_TIMEOUT:-30}
	_rto=${ARCH_RSYNC_TIMEOUT:-0}
	printf '%s\n' "arch|ssh|${_user}@${_host}|${_path}|${_local}|split=1 max_files=${_mf} log=${_log} lock=${_lock} ssh_timeout=${_sto} timeout=${_rto}"
}

# Synthesize wh_* jobs from WH_* (legacy). One line per BACKUP_DIRS entry.
sync_job_legacy_wh() {
	_host=${WH_REMOTE_HOST:-192.168.2.73}
	_user=${WH_REMOTE_USER:-backup}
	_local_root=${WH_LOCAL_TARGET:-/mnt/sda1/wh}
	_dirs=${WH_BACKUP_DIRS:-/home /etc /opt}
	_log=${WH_LOG_FILE:-/mnt/sda1/rsync_sync_wh.log}
	_lock_base=${WH_LOCK_FILE:-/var/run/rsync_sync_wh.lock}
	_sto=${WH_SSH_TIMEOUT:-30}
	_rto=${WH_RSYNC_TIMEOUT:-0}
	_d=
	for _d in $_dirs; do
		_base=${_d##*/}
		[ -n "$_base" ] || continue
		printf '%s\n' "wh_${_base}|ssh|${_user}@${_host}|${_d}|${_local_root}/${_base}|split=0 perm_scrub=1 ignore_errors=1 log=${_log} lock=${_lock_base} ssh_timeout=${_sto} timeout=${_rto}"
	done
}

# Resolve job id → line (SYNC_JOBS first, else legacy arch/wh_*).
sync_job_resolve() {
	_id=$1
	if _line=$(sync_job_find_line "$_id"); then
		printf '%s\n' "$_line"
		return 0
	fi
	if [ "$_id" = arch ]; then
		sync_job_legacy_arch
		return 0
	fi
	case "$_id" in
	wh_*)
		_tmp=$(mktemp)
		sync_job_legacy_wh >"$_tmp"
		_hit=
		while IFS= read -r _wl; do
			[ "${_wl%%|*}" = "$_id" ] && _hit=$_wl && break
		done <"$_tmp"
		rm -f "$_tmp"
		[ -n "$_hit" ] || return 1
		printf '%s\n' "$_hit"
		return 0
		;;
	esac
	return 1
}

# Default id list for sync-wh wrapper.
sync_job_default_wh_ids() {
	if [ -n "${SYNC_JOBS:-}" ]; then
		_tmp=$(mktemp)
		printf '%s\n' "$SYNC_JOBS" >"$_tmp"
		while IFS= read -r _line || [ -n "$_line" ]; do
			_line=$(printf '%s' "$_line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
			[ -n "$_line" ] || continue
			case "$_line" in \#*) continue ;; esac
			_lid=${_line%%|*}
			case "$_lid" in
			wh_*) printf '%s\n' "$_lid" ;;
			esac
		done <"$_tmp"
		rm -f "$_tmp"
		return 0
	fi
	_d=
	for _d in ${WH_BACKUP_DIRS:-/home /etc /opt}; do
		printf 'wh_%s\n' "${_d##*/}"
	done
}

# Permission-denied scrub (wh). Uses RUN_LOGGED_OUT from last rsync if still present —
# callers pass log snippet path.
sync_job_perm_scrub() {
	_target_dir=$1
	_backup_dir=$2
	_logsnap=$3
	[ -f "$_logsnap" ] || return 0
	grep "Permission denied" "$_logsnap" | while read -r line; do
		_file_path=$(echo "$line" | sed -n 's/.*send_files failed to open "\([^"]*\)".*/\1/p')
		[ -n "$_file_path" ] || continue
		_local_file_path=$(sync_wh_denied_local_path "$_target_dir" "$_backup_dir" "$_file_path") || {
			log_message "WARNING: Skipping unsafe Permission denied path: $_file_path"
			continue
		}
		if [ -e "$_local_file_path" ]; then
			log_message "Removing problematic file from backup: $_local_file_path"
			rm -rf "$_local_file_path" 2>/dev/null || log_message "WARNING: Could not remove $_local_file_path"
		fi
	done
}

sync_via_ssh() {
	SYNC_TRANSPORT=ssh
	# endpoint: user@host
	case "$JOB_ENDPOINT" in
	*@*)
		REMOTE_USER=${JOB_ENDPOINT%%@*}
		REMOTE_HOST=${JOB_ENDPOINT#*@}
		;;
	*)
		log_message "ERROR: job $JOB_ID: ssh endpoint must be user@host (got $JOB_ENDPOINT)"
		return 1
		;;
	esac
	REMOTE_PATH=$JOB_REMOTE
	LOCAL_TARGET=$JOB_LOCAL
	sync_job_apply_shared_opts
	sync_job_warn_unknown_opts

	if ! sync_path_is_safe "$REMOTE_PATH"; then
		if [ "${SYNC_NAME:-}" = sync-wh ]; then
			log_message "ERROR: Unsafe backup path in WH_BACKUP_DIRS: $REMOTE_PATH"
		else
			log_message "ERROR: Unsafe remote path: $REMOTE_PATH"
		fi
		return 1
	fi
	if ! sync_check_ssh_and_target; then
		return 1
	fi
	if ! run_with_timeout "$SSH_TIMEOUT" ssh -i "$SSH_KEY" -y -o "StrictHostKeyChecking=$SSH_STRICT_HOSTKEY" \
		"$REMOTE_USER@$REMOTE_HOST" "test -d '$REMOTE_PATH'" >/dev/null 2>&1; then
		if [ "${SYNC_NAME:-}" = sync-wh ]; then
			log_message "ERROR: Backup directory $REMOTE_PATH is not accessible on $REMOTE_HOST"
		else
			log_message "ERROR: Remote path $REMOTE_PATH is not accessible on $REMOTE_HOST"
		fi
		return 1
	fi

	if [ "${SYNC_NAME:-}" = sync-nfs ]; then
		log_message "Starting SSH rsync from $REMOTE_USER@$REMOTE_HOST:$REMOTE_PATH to $LOCAL_TARGET (max_files=$SYNC_MAX_FILES)"
	else
		log_message "Starting ssh job $JOB_ID: $REMOTE_USER@$REMOTE_HOST:$REMOTE_PATH → $LOCAL_TARGET"
	fi
	_scrub=$(sync_job_opt perm_scrub 0)
	_split=$(sync_job_opt split 1)
	if [ "$_scrub" = 1 ] && [ "${SYNC_DRY_RUN:-0}" != 1 ]; then
		SYNC_KEEP_RUN_LOGGED=1
	else
		SYNC_KEEP_RUN_LOGGED=0
	fi
	if [ "$_split" = 0 ]; then
		rsync_tree_once "$REMOTE_PATH" "$LOCAL_TARGET"
	else
		sync_remote_tree "$REMOTE_PATH" "$LOCAL_TARGET"
	fi
	_ec=$?
	if [ "$_scrub" = 1 ] && [ "${SYNC_DRY_RUN:-0}" != 1 ]; then
		log_message "Cleaning up files that caused permission denied errors from backup destination for $REMOTE_PATH"
		sync_job_perm_scrub "$LOCAL_TARGET" "$REMOTE_PATH" "${RUN_LOGGED_OUT:-/dev/null}"
		rm -f "$RUN_LOGGED_OUT"
		SYNC_KEEP_RUN_LOGGED=0
	fi
	if [ "$_ec" -eq 23 ] || [ "$_ec" -eq 24 ]; then
		if [ "$_ec" -eq 23 ] && [ "$(sync_job_opt ignore_errors 0)" != 1 ]; then
			return 23
		fi
		log_message "Backup of $REMOTE_PATH completed with warnings (rsync exit $_ec)"
		[ "$_ec" -eq 24 ] && return 24
		return 0
	fi
	if [ "$_ec" -eq 0 ]; then
		log_message "Successfully backed up $REMOTE_PATH"
	else
		log_message "ERROR: Backup of $REMOTE_PATH failed with exit code: $_ec"
	fi
	return $_ec
}

sync_via_nfs() {
	SYNC_TRANSPORT=local
	_mp=$(sync_job_opt mountpoint)
	[ -n "$_mp" ] || _mp=${MOUNT_POINT:-/mnt/nfs}
	_do_mount=$(sync_job_opt mount 0)
	_nfs_opts=$(sync_job_opt nfs_opts)
	[ -n "$_nfs_opts" ] || _nfs_opts=${NFS_OPTIONS:-ro,nfsvers=4,soft,nolock}

	LOCAL_TARGET=$JOB_LOCAL
	# For lock filter: no user@host; REMOTE_* unused for rsync src
	REMOTE_USER=
	REMOTE_HOST=${JOB_ENDPOINT%%:*}
	sync_job_apply_shared_opts
	sync_job_warn_unknown_opts

	rotate_sync_log
	if [ "$_do_mount" = 1 ]; then
		if ! mountpoint_is_mounted "$_mp"; then
			mkdir -p "$_mp" || return 1
			log_message "Mounting NFS $JOB_ENDPOINT → $_mp"
			if ! mount -t nfs -o "$_nfs_opts" "$JOB_ENDPOINT" "$_mp"; then
				log_message "ERROR: NFS mount failed: $JOB_ENDPOINT"
				return 1
			fi
		fi
	elif ! mountpoint_is_mounted "$_mp"; then
		log_message "ERROR: job $JOB_ID: $_mp is not mounted (set mount=1 or start nfs-watchdog)"
		return 1
	fi

	_rel=${JOB_REMOTE:-/}
	case "$_rel" in
	/) _src=$_mp ;;
	/*) _src="${_mp}${_rel}" ;;
	*) _src="${_mp}/${_rel}" ;;
	esac
	# collapse //
	_src=$(printf '%s' "$_src" | sed 's|//*|/|g')

	if ! sync_path_is_safe "$_src"; then
		log_message "ERROR: Unsafe NFS source path: $_src"
		return 1
	fi
	if [ ! -d "$_src" ]; then
		log_message "ERROR: NFS source not a directory: $_src"
		return 1
	fi
	if ! mkdir -p "$LOCAL_TARGET"; then
		log_message "ERROR: Cannot create target directory $LOCAL_TARGET"
		return 1
	fi

	log_message "Starting nfs job $JOB_ID: $_src → $LOCAL_TARGET (export $JOB_ENDPOINT)"
	sync_remote_tree "$_src" "$LOCAL_TARGET"
	_ec=$?
	[ "$_ec" -eq 24 ] && return 24
	return $_ec
}

# Bind log/lock/name for one job, then dispatch proto.
sync_job_run_line() {
	_line=$1
	sync_job_parse_line "$_line" || {
		log_message "ERROR: bad job line: $_line"
		return 1
	}

	LOG_FILE=$(sync_job_opt log)
	[ -n "$LOG_FILE" ] || LOG_FILE="/mnt/sda1/rsync_sync_${JOB_ID}.log"
	LOCK_FILE=$(sync_job_opt lock)
	[ -n "$LOCK_FILE" ] || LOCK_FILE="/var/run/infra_replica_${JOB_ID}.lock"
	SSH_KEY="${SSH_KEY:-/root/.ssh/id_rsa}"
	SSH_TIMEOUT="${SSH_TIMEOUT:-30}"
	RSYNC_TIMEOUT="${RSYNC_TIMEOUT:-0}"
	SYNC_EXCLUDE_FILE="/tmp/rsync_exclude_${JOB_ID}_$$"
	# Wrappers set SYNC_NAME / SYNC_PS_ERE; sync-job leaves defaults.
	: "${SYNC_NAME:=sync-job}"
	: "${SYNC_PS_ERE:=sync-job|sync-nfs|sync-wh}"
	: "${SYNC_TEE_ERE:=tee.*rsync_sync}"

	case "$JOB_PROTO" in
	ssh) sync_via_ssh ;;
	nfs) sync_via_nfs ;;
	*)
		log_message "ERROR: job $JOB_ID: unsupported proto '$JOB_PROTO' (ssh|nfs)"
		return 1
		;;
	esac
}

# Run resolved ids sequentially. Sets overall exit (0/24 ok).
# Globals: FORCE_SYNC KILL_EXISTING DRY_RUN
sync_jobs_run_ids() {
	_overall=0
	_id=
	for _id in "$@"; do
		_line=$(sync_job_resolve "$_id") || {
			log_message "ERROR: unknown job id: $_id"
			return 1
		}
		sync_job_parse_line "$_line" || return 1
		LOCK_FILE=$(sync_job_opt lock)
		[ -n "$LOCK_FILE" ] || LOCK_FILE="/var/run/infra_replica_${JOB_ID}.lock"
		LOG_FILE=$(sync_job_opt log)
		[ -n "$LOG_FILE" ] || LOG_FILE="/mnt/sda1/rsync_sync_${JOB_ID}.log"
		_logdir=${LOG_FILE%/*}
		[ "$_logdir" = "$LOG_FILE" ] || mkdir -p "$_logdir" 2>/dev/null || true
		case "$JOB_PROTO" in
		ssh | nfs) ;;
		*)
			log_message "ERROR: job $JOB_ID: unsupported proto '$JOB_PROTO' (ssh|nfs)"
			return 1
			;;
		esac
		LOCAL_TARGET=$JOB_LOCAL
		# Shared WH root so kill/ps filter matches dest prefix (legacy LOCAL_TARGET).
		case "$JOB_ID" in
		wh_*) [ -n "${WH_LOCAL_TARGET:-}" ] && LOCAL_TARGET=$WH_LOCAL_TARGET ;;
		esac
		case "$JOB_PROTO" in
		ssh)
			case "$JOB_ENDPOINT" in
			*@*) REMOTE_USER=${JOB_ENDPOINT%%@*}; REMOTE_HOST=${JOB_ENDPOINT#*@} ;;
			*) REMOTE_USER=; REMOTE_HOST= ;;
			esac
			SYNC_TRANSPORT=ssh
			;;
		nfs)
			REMOTE_USER=
			REMOTE_HOST=${JOB_ENDPOINT%%:*}
			SYNC_TRANSPORT=local
			;;
		esac

		if [ "$DRY_RUN" = true ] && [ -z "${_dry_logged:-}" ]; then
			log_message "Performing dry run (no actual changes will be made)"
			_dry_logged=1
		fi

		[ "$KILL_EXISTING" = true ] && kill_existing_syncs

		if [ "$FORCE_SYNC" = false ] && [ "$KILL_EXISTING" = false ] && check_sync_running; then
			log_message "Sync already in progress for job $_id. Use --force or --kill-existing."
			return 1
		fi
		[ "$FORCE_SYNC" = true ] && rm -f "$LOCK_FILE"
		create_lock

		if [ "$DRY_RUN" = true ]; then
			SYNC_DRY_RUN=1
		else
			SYNC_DRY_RUN=0
		fi

		sync_job_run_line "$_line"
		_ec=$?
		remove_lock
		rm -f "$SYNC_EXCLUDE_FILE"
		if [ "$_ec" -ne 0 ] && [ "$_ec" -ne 24 ]; then
			_overall=$_ec
		fi
	done
	return $_overall
}
