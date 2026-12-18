# Job table for sync-job.
# Line: id|proto|endpoint|remote|local|opt=val opt=val...
# proto: ssh | nfs (unknown → fail). Unknown opts → one-line warn, ignored.
# excludes= uses commas (not spaces): a,b,c → space-separated for rsync.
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

sync_job_warn_unknown_opts() {
	_known="excludes excludes_file split max_files timeout idle_timeout key strict_hostkey perm_scrub ignore_errors mount mountpoint nfs_opts log lock ssh_timeout ssh_retries ssh_backoff match_local"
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

sync_job_apply_shared_opts() {
	_ef=$(sync_job_opt excludes_file)
	if [ -n "$_ef" ] && [ -r "$_ef" ]; then
		EXCLUDE_PATTERNS=$(grep -vE '^[[:space:]]*(#|$)' "$_ef" | tr '\n' ' ')
	fi
	_ex=$(sync_job_opt excludes)
	if [ -n "$_ex" ]; then
		EXCLUDE_PATTERNS=$(printf '%s' "$_ex" | tr ',' ' ')
	fi
	_mf=$(sync_job_opt max_files)
	if [ -n "$_mf" ]; then
		SYNC_MAX_FILES=$_mf
	fi
	_to=$(sync_job_opt timeout)
	if [ -n "$_to" ]; then
		RSYNC_TIMEOUT=$_to
	fi
	_idle=$(sync_job_opt idle_timeout)
	if [ -n "$_idle" ]; then
		RSYNC_IDLE_TIMEOUT=$_idle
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
	if [ "$_split" = 0 ]; then
		SYNC_MAX_FILES=999999999
	fi
}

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

# Resolve job id from SYNC_JOBS only.
sync_job_resolve() {
	sync_job_find_line "$1"
}

# All job ids in SYNC_JOBS (one per line).
sync_job_all_ids() {
	_tmp=$(mktemp)
	printf '%s\n' "${SYNC_JOBS:-}" >"$_tmp"
	while IFS= read -r _line || [ -n "$_line" ]; do
		_line=$(printf '%s' "$_line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
		[ -n "$_line" ] || continue
		case "$_line" in \#*) continue ;; esac
		printf '%s\n' "${_line%%|*}"
	done <"$_tmp"
	rm -f "$_tmp"
}

sync_job_perm_scrub() {
	_target_dir=$1
	_backup_dir=$2
	_logsnap=$3
	[ -f "$_logsnap" ] || return 0
	grep "Permission denied" "$_logsnap" | while read -r line; do
		_file_path=$(echo "$line" | sed -n \
			-e 's/.*send_files failed to open "\([^"]*\)".*/\1/p' \
			-e 's/.*opendir "\([^"]*\)" failed: Permission denied.*/\1/p')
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
		log_message "ERROR: Unsafe remote path: $REMOTE_PATH"
		return 1
	fi
	if ! sync_check_ssh_and_target; then
		return 1
	fi
	if ! run_with_timeout "$SSH_TIMEOUT" ssh -i "$SSH_KEY" -y -o "StrictHostKeyChecking=$SSH_STRICT_HOSTKEY" \
		"$REMOTE_USER@$REMOTE_HOST" "test -d '$REMOTE_PATH'" >/dev/null 2>&1; then
		log_message "ERROR: Remote path $REMOTE_PATH is not accessible on $REMOTE_HOST"
		return 1
	fi

	log_message "Starting ssh job $JOB_ID: $REMOTE_USER@$REMOTE_HOST:$REMOTE_PATH → $LOCAL_TARGET"
	_scrub=$(sync_job_opt perm_scrub 0)
	_split=$(sync_job_opt split 1)
	_retries=$(sync_job_opt ssh_retries 3)
	_backoff=$(sync_job_opt ssh_backoff 60)
	case "$_retries" in
	'' | *[!0-9]*) _retries=3 ;;
	esac
	case "$_backoff" in
	'' | *[!0-9]*) _backoff=60 ;;
	esac
	# Scrub uses only the final attempt's rsync log (not merged across retries).
	if [ "$_scrub" = 1 ] && [ "${SYNC_DRY_RUN:-0}" != 1 ]; then
		SYNC_KEEP_RUN_LOGGED=1
	else
		SYNC_KEEP_RUN_LOGGED=0
	fi
	_attempt=0
	_ec=1
	while :; do
		_attempt=$((_attempt + 1))
		# Drop prior attempt temp so retries do not leak /tmp (scrub = last log only).
		rm -f "${RUN_LOGGED_OUT:-}"
		RUN_LOGGED_OUT=
		if [ "$_split" = 0 ]; then
			rsync_tree_once "$REMOTE_PATH" "$LOCAL_TARGET"
		else
			sync_remote_tree "$REMOTE_PATH" "$LOCAL_TARGET"
		fi
		_ec=$?
		# Soft rsync outcomes — done.
		if [ "$_ec" -eq 0 ] || [ "$_ec" -eq 23 ] || [ "$_ec" -eq 24 ]; then
			break
		fi
		if ! sync_transport_dead "$_ec" || [ "$_attempt" -ge "$_retries" ]; then
			break
		fi
		# Budget = backoff×attempt: short cool-down, then poll until SSH up or budget spent.
		_budget=$((_backoff * _attempt))
		_cool=10
		[ "$_cool" -gt "$_budget" ] && _cool=$_budget
		log_message "WARNING: SSH dead during $JOB_ID (exit $_ec); retry ${_attempt}/${_retries} (cool ${_cool}s, poll up to ${_budget}s)"
		[ "$_cool" -gt 0 ] && sleep "$_cool"
		_w=$_cool
		while [ "$_w" -lt "$_budget" ]; do
			if run_with_timeout "$SSH_TIMEOUT" ssh -i "$SSH_KEY" -y \
				-o "StrictHostKeyChecking=$SSH_STRICT_HOSTKEY" \
				"$REMOTE_USER@$REMOTE_HOST" "echo ok" </dev/null >/dev/null 2>&1; then
				break
			fi
			sleep 5
			_w=$((_w + 5))
		done
	done
	if [ "$_scrub" = 1 ] && [ "${SYNC_DRY_RUN:-0}" != 1 ]; then
		log_message "Cleaning up permission-denied files for $REMOTE_PATH (last attempt log only)"
		sync_job_perm_scrub "$LOCAL_TARGET" "$REMOTE_PATH" "${RUN_LOGGED_OUT:-/dev/null}"
		rm -f "$RUN_LOGGED_OUT"
		SYNC_KEEP_RUN_LOGGED=0
	fi
	if [ "$_ec" -eq 23 ] || [ "$_ec" -eq 24 ]; then
		if [ "$_ec" -eq 23 ] && [ "$(sync_job_opt ignore_errors 0)" != 1 ]; then
			return 23
		fi
		log_message "Job $JOB_ID completed with warnings (rsync exit $_ec)"
		[ "$_ec" -eq 24 ] && return 24
		return 0
	fi
	if [ "$_ec" -eq 0 ]; then
		log_message "Job $JOB_ID completed successfully"
	else
		log_message "ERROR: job $JOB_ID failed with exit code: $_ec"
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
	_split=$(sync_job_opt split 1)
	if [ "$_split" = 0 ]; then
		rsync_tree_once "$_src" "$LOCAL_TARGET"
	else
		sync_remote_tree "$_src" "$LOCAL_TARGET"
	fi
	_ec=$?
	[ "$_ec" -eq 24 ] && return 24
	return $_ec
}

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
	: "${SYNC_NAME:=sync-job}"
	: "${SYNC_PS_ERE:=sync-job}"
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

# Globals: FORCE_SYNC KILL_EXISTING DRY_RUN
sync_jobs_run_ids() {
	_overall=0
	_id=
	for _id in "$@"; do
		_line=$(sync_job_resolve "$_id") || {
			log_message "ERROR: unknown job id: $_id (not in SYNC_JOBS)"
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
		_ml=$(sync_job_opt match_local)
		[ -n "$_ml" ] && LOCAL_TARGET=$_ml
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

# Pipeline step: Imperial March HDD seeks (one pass, read-only).
# Opt-in only: include "march" or "imperial" in SYNC_PIPELINE.
sync_pipeline_march() {
	_dev=${IMPERIAL_DEVICE:-/dev/sda}
	_bin=${IMPERIAL_MARCH_BIN:-/usr/bin/imperial_march_hdd.sh}
	LOG_FILE="${LOG_FILE:-${CRON_FOLDERS_OUT:-/mnt/sda1/folders.txt}.pipeline.log}"
	if [ ! -x "$_bin" ]; then
		log_message "ERROR: march step: missing $_bin"
		return 1
	fi
	if [ ! -b "$_dev" ]; then
		log_message "ERROR: march step: not a block device: $_dev"
		return 1
	fi
	log_message "Pipeline step march: $_bin $_dev"
	"$_bin" "$_dev" || {
		log_message "ERROR: march step failed"
		return 1
	}
	return 0
}

# Pipeline step: list dirs that contain .rsync-partial under CRON_FOLDERS_ROOT.
sync_pipeline_folders() {
	_root=${CRON_FOLDERS_ROOT:-/mnt/sda1/nfs}
	_out=${CRON_FOLDERS_OUT:-/mnt/sda1/folders.txt}
	LOG_FILE="${LOG_FILE:-$_out.pipeline.log}"
	if [ ! -d "$_root" ]; then
		log_message "ERROR: folders step: root not a directory: $_root"
		return 1
	fi
	_outdir=${_out%/*}
	[ "$_outdir" = "$_out" ] || mkdir -p "$_outdir" 2>/dev/null || true
	log_message "Pipeline step folders: scan $_root → $_out"
	if ! find "$_root" -type d -name ".rsync-partial" 2>/dev/null \
		| sed 's|/\.rsync-partial$||' | sort -u >"$_out"; then
		log_message "ERROR: folders step: find/write failed"
		return 1
	fi
	log_message "Pipeline step folders: done ($(wc -l <"$_out" | tr -dc '0-9') paths)"
	return 0
}

# Run SYNC_PIPELINE tokens in order: "folders" or a SYNC_JOBS id.
# Globals: FORCE_SYNC KILL_EXISTING DRY_RUN (passed through to jobs).
sync_pipeline_run() {
	_pipe=${SYNC_PIPELINE:-}
	if [ -z "$_pipe" ]; then
		log_message "ERROR: SYNC_PIPELINE is empty"
		return 1
	fi
	_overall=0
	_step=
	for _step in $_pipe; do
		[ -n "$_step" ] || continue
		case "$_step" in
		march | imperial)
			sync_pipeline_march
			_ec=$?
			;;
		folders)
			sync_pipeline_folders
			_ec=$?
			;;
		*)
			if ! sync_job_resolve "$_step" >/dev/null; then
				log_message "ERROR: pipeline: unknown step '$_step' (not march/folders, not in SYNC_JOBS)"
				return 1
			fi
			log_message "Pipeline step job: $_step"
			sync_jobs_run_ids "$_step"
			_ec=$?
			;;
		esac
		if [ "$_ec" -ne 0 ] && [ "$_ec" -ne 24 ]; then
			log_message "ERROR: pipeline stopped at '$_step' (exit $_ec)"
			return $_ec
		fi
	done
	log_message "Pipeline completed successfully"
	return 0
}
