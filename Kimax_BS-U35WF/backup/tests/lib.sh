# Shell test helpers for router backup characterization.
# shellcheck shell=bash

_LIB_SELF=${BASH_SOURCE[0]:-$0}
TESTS_DIR=$(CDPATH= cd -- "$(dirname "$_LIB_SELF")" && pwd)
PKG_DIR=$(CDPATH= cd -- "$TESTS_DIR/.." && pwd)
KIMAX_DIR=$(CDPATH= cd -- "$PKG_DIR/.." && pwd)
BACKUP_SH="$PKG_DIR/backup.sh"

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
	if grep -qE "$_pat" "$_file" 2>/dev/null; then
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

fake_state_init() {
	TEST_TMP=$(mktemp -d)
	export TEST_TMP
	export FAKE_STATE="$TEST_TMP/fake_state"
	mkdir -p "$TEST_TMP/bin" "$FAKE_STATE" "$TEST_TMP/local"
	echo ok >"$FAKE_STATE/ssh_mode"
	_install_fakes
	export PATH="$TEST_TMP/bin:/usr/bin:/bin"
}

_install_fakes() {
	cat >"$TEST_TMP/bin/ssh" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
	case "$1" in
	-o | -i | -b) shift 2 ;;
	-y) shift ;;
	-*) shift ;;
	*) break ;;
	esac
done
target=$1
shift
mode=$(cat "${FAKE_STATE}/ssh_mode" 2>/dev/null || echo ok)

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

case "$*" in
*"rm -rf"*)
	root="${FAKE_STATE}/fs"
	cmd=$*
	oldIFS=$IFS
	IFS="'"
	set -- $cmd
	IFS=$oldIFS
	for a in "$@"; do
		case "$a" in
		/mnt/* | /tmp/*) rm -rf "${FAKE_STATE}/fs$a" 2>/dev/null || true ;;
		esac
	done
	exit 0
	;;
esac
exit 0
EOF

	cat >"$TEST_TMP/bin/scp" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
	case "$1" in
	-o) shift 2 ;;
	-*) shift ;;
	*) break ;;
	esac
done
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

	chmod +x "$TEST_TMP/bin/"*
}

fake_set() {
	printf '%s\n' "$2" >"$FAKE_STATE/$1"
}
