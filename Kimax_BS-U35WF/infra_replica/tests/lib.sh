# Shared shell test helpers for Kimax backup characterization.
# shellcheck shell=bash

# When sourced from tests/test_*.sh, BASH_SOURCE[0] is lib.sh.
_LIB_SELF=${BASH_SOURCE[0]:-$0}
TESTS_DIR=$(CDPATH= cd -- "$(dirname "$_LIB_SELF")" && pwd)
PKG_DIR=$(CDPATH= cd -- "$TESTS_DIR/.." && pwd)
KIMAX_DIR=$(CDPATH= cd -- "$PKG_DIR/.." && pwd)
INFRA_BIN="$PKG_DIR/files/usr/bin"
INSTALL_SH="$PKG_DIR/install.sh"
INSTALL_REMOTE="$PKG_DIR/install-remote.sh"

# Host /proc/mounts rarely has Kimax HDD_MOUNT — skip ensure in characterization.
export SKIP_HDD_MOUNT_CHECK=1

PASS=0
FAIL=0
SKIP=0

assert_eq() {
	_label=$1
	_want=$2
	_got=$3
	if [ "$_want" = "$_got" ]; then
		PASS=$((PASS + 1))
		printf '  PASS %s\n' "$_label"
	else
		FAIL=$((FAIL + 1))
		printf '  FAIL %s\n       want=%s\n       got=%s\n' "$_label" "$_want" "$_got"
	fi
}

assert_file() {
	_label=$1
	_path=$2
	if [ -e "$_path" ]; then
		PASS=$((PASS + 1))
		printf '  PASS %s\n' "$_label"
	else
		FAIL=$((FAIL + 1))
		printf '  FAIL %s (missing %s)\n' "$_label" "$_path"
	fi
}

assert_not_file() {
	_label=$1
	_path=$2
	if [ ! -e "$_path" ]; then
		PASS=$((PASS + 1))
		printf '  PASS %s\n' "$_label"
	else
		FAIL=$((FAIL + 1))
		printf '  FAIL %s (exists %s)\n' "$_label" "$_path"
	fi
}

assert_grep() {
	_label=$1
	_pat=$2
	_file=$3
	# -- ends options: patterns may start with '-' (e.g. --exclude-from=)
	if grep -qE -e "$_pat" -- "$_file" 2>/dev/null; then
		PASS=$((PASS + 1))
		printf '  PASS %s\n' "$_label"
	else
		FAIL=$((FAIL + 1))
		printf '  FAIL %s (pattern %s in %s)\n' "$_label" "$_pat" "$_file"
	fi
}

summary() {
	printf '\n==> %s: %s pass, %s fail, %s skip\n' "${1:-tests}" "$PASS" "$FAIL" "$SKIP"
	[ "$FAIL" -eq 0 ]
}

# --- fake PATH factory ---
# TEST_TMP must be set. Writes stubs into $TEST_TMP/bin and state dir.

fake_state_init() {
	# Always fresh — never reuse TEST_TMP (rsync argv log / locks must not leak).
	TEST_TMP=$(mktemp -d)
	export TEST_TMP
	export FAKE_STATE="$TEST_TMP/fake_state"
	mkdir -p "$TEST_TMP/bin" "$FAKE_STATE" "$TEST_TMP/remote" "$TEST_TMP/local"
	: >"$FAKE_STATE/ps_lines"
	echo 0 >"$FAKE_STATE/ssh_fail"
	echo 0 >"$FAKE_STATE/ssh_test_d_fail"
	echo 0 >"$FAKE_STATE/rsync_exit"
	echo 2000000 >"$FAKE_STATE/df_avail"
	echo ok >"$FAKE_STATE/ssh_mode"
	echo 100 >"$FAKE_STATE/find_count"
	: >"$FAKE_STATE/find_dirs"
	: >"$FAKE_STATE/find_basenames"
	: >"$FAKE_STATE/rsync_stdout"
	: >"$FAKE_STATE/rsync_argv.log"
	echo 0 >"$FAKE_STATE/rsync_calls"
	: >"$FAKE_STATE/drop_caches"
	export SYNC_DROP_CACHES_PATH="$FAKE_STATE/drop_caches"
	export SYNC_DROP_CACHES=1
	_install_fakes
	export PATH="$TEST_TMP/bin:/usr/bin:/bin"
}

_install_fakes() {
	cat >"$TEST_TMP/bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF

	cat >"$TEST_TMP/bin/df" <<'EOF'
#!/bin/sh
avail=$(cat "${FAKE_STATE}/df_avail" 2>/dev/null || echo 2000000)
echo "Filesystem     1K-blocks Used Available Use% Mounted on"
echo "/dev/fake              1    1   $avail   1% /"
EOF

	cat >"$TEST_TMP/bin/ps" <<'EOF'
#!/bin/sh
# BusyBox-like: first column PID. Extra args ignored.
if [ -f "${FAKE_STATE}/ps_lines" ]; then
	cat "${FAKE_STATE}/ps_lines"
fi
exit 0
EOF

	cat >"$TEST_TMP/bin/ssh" <<'EOF'
#!/bin/sh
# Consume OpenSSH-style -o/-i/-y flags then user@host and remote command.
while [ $# -gt 0 ]; do
	case "$1" in
	-o | -i | -b)
		shift 2
		;;
	-y | -BatchMode=yes)
		shift
		;;
	-*)
		shift
		;;
	*)
		break
		;;
	esac
done
# next may be host from backup.sh style: ssh [opts] host cmd...
# or user@host
target=$1
shift
[ "$(cat "${FAKE_STATE}/ssh_fail" 2>/dev/null)" = 1 ] && exit 1
# sync_transport_dead probe (jobs/common) uses remote "echo ok"
if [ "$*" = "echo ok" ] && [ "$(cat "${FAKE_STATE}/ssh_echo_ok_fail" 2>/dev/null)" = 1 ]; then
	exit 1
fi

mode=$(cat "${FAKE_STATE}/ssh_mode" 2>/dev/null || echo ok)

# backup.sh probe
case "$*" in
*"board_name"*)
	if [ "$mode" = not_openwrt ]; then
		echo "someboard"
		echo "DISTRIB_ID='NotOpenWrt'"
		exit 0
	fi
	echo "kimax,u35wf"
	echo "DISTRIB_ID='OpenWrt'"
	echo "DISTRIB_RELEASE='25.12.6'"
	exit 0
	;;
esac

# backup.sh remote job: host passes one arg "sh -s" (or sh + -s) + heredoc on stdin
_remote_backup_job=0
if [ "$*" = "sh -s" ] || { [ "$1" = "sh" ] && [ "$2" = "-s" ]; }; then
	_remote_backup_job=1
fi
if [ "$_remote_backup_job" = 1 ]; then
	cat >/dev/null
	stamp=$(cat "${FAKE_STATE}/backup_stamp" 2>/dev/null || echo 20260101-000000)
	base=$(cat "${FAKE_STATE}/remote_base" 2>/dev/null || echo /mnt/sda1)
	root="${FAKE_STATE}/fs"
	mkdir -p "$root$base"
	bdir="$root$base/openwrt-backup-$stamp"
	mkdir -p "$bdir/sysupgrade" "$bdir/packages" "$bdir/meta" "$bdir/uci" \
		"$bdir/overlay-etc" "$bdir/custom" "$bdir/ssh/root" "$bdir/ssh/dropbear"
	echo "fake sysupgrade" >"$bdir/sysupgrade/backup-$stamp.tar.gz"
	echo "pkg" >"$bdir/packages/list-installed.txt"
	echo "# restore" >"$bdir/RESTORE.md"
	echo "./RESTORE.md" >"$bdir/meta/MANIFEST.txt"
	(cd "$root$base" && tar czf "openwrt-backup-$stamp.tgz" "openwrt-backup-$stamp")
	printf '%s\n' "$stamp"
	exit 0
fi

# rm -rf remote cleanup
case "$*" in
*"rm -rf"*)
	# shellcheck disable=SC2086
	eval "$*" 2>/dev/null || true
	# paths are absolute on "router"; map via fs root if present
	root="${FAKE_STATE}/fs"
	for a in "$@"; do
		case "$a" in
		/*)
			rm -rf "$root$a" 2>/dev/null || true
			;;
		esac
	done
	# backup.sh quotes: rm -rf '/mnt/...' '/mnt/....tgz'
	cmd=$*
	oldIFS=$IFS
	IFS="'"
	# naive extract quoted paths
	set -- $cmd
	IFS=$oldIFS
	for a in "$@"; do
		case "$a" in
		/mnt/* | /tmp/*)
			rm -rf "${FAKE_STATE}/fs$a" 2>/dev/null || true
			;;
		esac
	done
	exit 0
	;;
esac

# sync scripts: connectivity probe
case "$*" in
*"SSH connection successful"* | *echo*)
	exit 0
	;;
esac

# test -d remote path / backup dirs
if echo "$*" | grep -q "test -d"; then
	[ "$(cat "${FAKE_STATE}/ssh_test_d_fail" 2>/dev/null)" = 1 ] && exit 1
	exit 0
fi

# find … | wc -l  → file count (optional per-path override file)
if echo "$*" | grep -q "wc -l"; then
	# extract path between find '…'
	path=$(echo "$*" | sed -n "s/.*find '\\([^']*\\)'.*/\\1/p")
	enc=$(echo "$path" | tr '/' '_')
	if [ -f "${FAKE_STATE}/find_count${enc}" ]; then
		cat "${FAKE_STATE}/find_count${enc}"
	else
		cat "${FAKE_STATE}/find_count" 2>/dev/null || echo 100
	fi
	exit 0
fi

# find … -type d (child dirs)
if echo "$*" | grep -q "maxdepth 1 -type d"; then
	path=$(echo "$*" | sed -n "s/.*find '\\([^']*\\)'.*/\\1/p")
	enc=$(echo "$path" | tr '/' '_')
	if [ -f "${FAKE_STATE}/find_dirs${enc}" ]; then
		cat "${FAKE_STATE}/find_dirs${enc}"
	else
		cat "${FAKE_STATE}/find_dirs" 2>/dev/null || true
	fi
	exit 0
fi

# find … mindepth/maxdepth basenames
if echo "$*" | grep -q "maxdepth 1" && echo "$*" | grep -q "sed"; then
	path=$(echo "$*" | sed -n "s/.*find '\\([^']*\\)'.*/\\1/p")
	enc=$(echo "$path" | tr '/' '_')
	if [ -f "${FAKE_STATE}/find_basenames${enc}" ]; then
		cat "${FAKE_STATE}/find_basenames${enc}"
	else
		cat "${FAKE_STATE}/find_basenames" 2>/dev/null || true
	fi
	exit 0
fi

# default ok
exit 0
EOF

	cat >"$TEST_TMP/bin/scp" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
	case "$1" in
	-o)
		shift 2
		;;
	-*)
		shift
		;;
	*)
		break
		;;
	esac
done
# scp host:remote local
src=$1
dest=$2
remote_path=${src#*:}
root="${FAKE_STATE}/fs"
if [ -f "$root$remote_path" ]; then
	cp "$root$remote_path" "$dest"
	exit 0
fi
echo "scp: missing $root$remote_path" >&2
exit 1
EOF

	cat >"$TEST_TMP/bin/rsync" <<'EOF'
#!/bin/sh
# Record argv; honor FAKE_STATE/rsync_exit; optional stdout fixture.
# rsync_exit_seq: newline list of exits consumed one per call (overrides rsync_exit).
echo "$*" >>"${FAKE_STATE}/rsync_argv.log"
calls=$(cat "${FAKE_STATE}/rsync_calls" 2>/dev/null || echo 0)
calls=$((calls + 1))
echo "$calls" >"${FAKE_STATE}/rsync_calls"
if [ -s "${FAKE_STATE}/rsync_stdout" ]; then
	cat "${FAKE_STATE}/rsync_stdout"
fi
if [ -f "${FAKE_STATE}/rsync_exit_seq" ]; then
	ec=$(sed -n "${calls}p" "${FAKE_STATE}/rsync_exit_seq" 2>/dev/null)
	[ -n "$ec" ] || ec=$(cat "${FAKE_STATE}/rsync_exit" 2>/dev/null || echo 0)
	exit "$ec"
fi
exit "$(cat "${FAKE_STATE}/rsync_exit" 2>/dev/null || echo 0)"
EOF

	cat >"$TEST_TMP/bin/logger" <<'EOF'
#!/bin/sh
exit 0
EOF

	chmod +x "$TEST_TMP/bin/"*
}

fake_set() {
	# fake_set key value
	printf '%s\n' "$2" >"$FAKE_STATE/$1"
}

fake_ps_line() {
	# append a ps line: PID ... cmdline
	printf '%s\n' "$*" >>"$FAKE_STATE/ps_lines"
}

# Start a process whose /proc/PID/comm matches $1 (default sync-nfs).
# Must NOT be called inside $() — bash waits for bg jobs started in command substitution.
# Sets BLOCKER_PID; also writes $TEST_TMP/blocker.pid.
start_sync_comm_blocker() {
	_comm=${1:-sync-job}
	# PR_SET_NAME needs a writable buffer; CDLL("libc.so.6") is reliable on Linux
	# TASK_COMM_LEN is 16 bytes including NUL — keep names short
	python3 -c "import ctypes,time; b=ctypes.create_string_buffer(b'''$_comm'''); ctypes.CDLL('libc.so.6').prctl(15,b,0,0,0); time.sleep(120)" &
	BLOCKER_PID=$!
	_i=0
	while [ "$_i" -lt 50 ]; do
		_c=$(tr -d '\0\n' <"/proc/$BLOCKER_PID/comm" 2>/dev/null || true)
		[ "$_c" = "$_comm" ] && break
		sleep 0.02
		_i=$((_i + 1))
	done
	echo "$BLOCKER_PID" >"$TEST_TMP/blocker.pid"
}

make_ssh_key() {
	_key=${1:-$TEST_TMP/id_rsa}
	touch "$_key"
	printf '%s\n' "$_key"
}

write_sync_nfs_env() {
	_env=$1
	_key=$(make_ssh_key)
	cat >"$_env" <<EOF
SSH_KEY=$_key
SYNC_JOBS="arch|ssh|download@192.168.2.88|/mnt/arch|$TEST_TMP/out_nfs|split=1 max_files=20000 excludes=.DS_Store,*.tmp log=$TEST_TMP/log_nfs lock=$TEST_TMP/lock_nfs ssh_timeout=2 timeout=5"
EOF
}

write_sync_wh_env() {
	_env=$1
	_key=$(make_ssh_key)
	cat >"$_env" <<EOF
SSH_KEY=$_key
SYNC_JOBS="
wh_home|ssh|backup@192.168.2.73|/home|$TEST_TMP/out_wh/home|split=0 perm_scrub=1 ignore_errors=1 match_local=$TEST_TMP/out_wh excludes=.DS_Store,*.tmp log=$TEST_TMP/log_wh lock=$TEST_TMP/lock_wh ssh_timeout=2 timeout=5
wh_etc|ssh|backup@192.168.2.73|/etc|$TEST_TMP/out_wh/etc|split=0 perm_scrub=1 ignore_errors=1 match_local=$TEST_TMP/out_wh excludes=.DS_Store,*.tmp log=$TEST_TMP/log_wh lock=$TEST_TMP/lock_wh ssh_timeout=2 timeout=5
wh_opt|ssh|backup@192.168.2.73|/opt|$TEST_TMP/out_wh/opt|split=0 perm_scrub=1 ignore_errors=1 match_local=$TEST_TMP/out_wh excludes=.DS_Store,*.tmp log=$TEST_TMP/log_wh lock=$TEST_TMP/lock_wh ssh_timeout=2 timeout=5
"
EOF
}

INFRA_LIB_DIR="$PKG_DIR/files/usr/lib/infra_replica"

run_sync_job() {
	export INFRA_ENV="$1"
	export INFRA_LIB="$INFRA_LIB_DIR"
	shift
	if command -v dash >/dev/null 2>&1; then
		dash "$INFRA_BIN/sync-job" "$@"
	else
		sh "$INFRA_BIN/sync-job" "$@"
	fi
}

run_sync_nfs() {
	# arch job via sync-job (characterization suite name kept)
	_env=$1
	shift
	run_sync_job "$_env" arch "$@"
}

run_sync_wh() {
	_env=$1
	shift
	run_sync_job "$_env" wh_home wh_etc wh_opt "$@"
}
