# Shared backoff helper for watchdogs.
# in_backoff FAILURES LAST_FAILURE_EPOCH NOW MAX_RETRIES BACKOFF_SECS
# → exit 0 if caller should skip the attempt (still in backoff window).
in_backoff() {
	_failures=$1
	_last_failure=$2
	_now=$3
	_max_retries=$4
	_backoff=$5
	[ "$_failures" -ge "$_max_retries" ] || return 1
	[ $((_now - _last_failure)) -lt "$_backoff" ]
}
