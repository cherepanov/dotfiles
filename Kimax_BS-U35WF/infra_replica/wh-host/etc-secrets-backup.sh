#!/usr/bin/env bash
# Root: tar sensitive /etc paths → $OUT_OWNER/Backups/secrets/etc-secrets.tar.gz
set -euo pipefail

[ "$(id -u)" -eq 0 ] || {
	echo "error: run as root" >&2
	exit 1
}

LIST="${ETC_SECRETS_BACKUP_LIST:-/etc/infra_replica/etc-secrets-backup.list}"
# Prefer SUDO_USER / ACL_HOME owner home; else first non-system home with Backups/secrets.
OUT_OWNER_HOME="${ETC_SECRETS_OUT_HOME:-}"
if [ -z "$OUT_OWNER_HOME" ]; then
	if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
		OUT_OWNER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
	elif [ -n "${ACL_HOME:-}" ] && [ -d "$ACL_HOME" ]; then
		OUT_OWNER_HOME=$ACL_HOME
	fi
fi
[ -n "$OUT_OWNER_HOME" ] && [ -d "$OUT_OWNER_HOME" ] || {
	echo "error: set ETC_SECRETS_OUT_HOME or SUDO_USER/ACL_HOME" >&2
	exit 1
}

OUT_DIR="${ETC_SECRETS_BACKUP_DIR:-$OUT_OWNER_HOME/Backups/secrets}"
OUT="$OUT_DIR/etc-secrets.tar.gz"
_owner=$(stat -c %U "$OUT_OWNER_HOME")
_group=$(stat -c %G "$OUT_OWNER_HOME")

[ -f "$LIST" ] || {
	echo "error: missing list $LIST" >&2
	exit 1
}

tmp=$(mktemp)
out_tmp="$OUT_DIR/etc-secrets.tar.gz.tmp"
trap 'rm -f "$tmp" "$out_tmp"' EXIT

while IFS= read -r line || [ -n "$line" ]; do
	case "$line" in
	'' | \#*) continue ;;
	esac
	[ -e "/etc/$line" ] || continue
	printf '%s\n' "$line"
done <"$LIST" >"$tmp"

if [ ! -s "$tmp" ]; then
	echo "etc-secrets-backup: nothing to archive" >&2
	exit 0
fi

mkdir -p "$OUT_DIR"
tar -C /etc -czf "$out_tmp" -T "$tmp"
mv -f "$out_tmp" "$OUT"
chown "$_owner:$_group" "$OUT"
chmod 640 "$OUT"
echo "etc-secrets-backup: wrote $OUT ($(wc -l <"$tmp" | tr -dc '0-9') paths)"
