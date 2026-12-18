#!/usr/bin/env bash
# Tar sensitive paths from a list into ~/Backups/secrets/secrets.tar.gz (user cron).
set -euo pipefail

HOME="${HOME:-$(getent passwd "$(id -un)" | cut -d: -f6)}"
[ -n "$HOME" ] && [ -d "$HOME" ] || {
	echo "error: no HOME" >&2
	exit 1
}

LIST="${SECRETS_BACKUP_LIST:-$HOME/.config/secrets-backup.list}"
OUT_DIR="${SECRETS_BACKUP_DIR:-$HOME/Backups/secrets}"
OUT="$OUT_DIR/secrets.tar.gz"

[ -f "$LIST" ] || {
	echo "error: missing list $LIST" >&2
	exit 1
}

tmp=$(mktemp)
out_tmp="$OUT_DIR/secrets.tar.gz.tmp"
trap 'rm -f "$tmp" "$out_tmp"' EXIT

while IFS= read -r line || [ -n "$line" ]; do
	case "$line" in
	'' | \#*) continue ;;
	esac
	[ -e "$HOME/$line" ] || continue
	printf '%s\n' "$line"
done <"$LIST" >"$tmp"

if [ ! -s "$tmp" ]; then
	echo "secrets-backup: nothing to archive (empty or missing paths in $LIST)" >&2
	exit 0
fi

mkdir -p "$OUT_DIR"
tar -C "$HOME" -czf "$out_tmp" -T "$tmp"
mv -f "$out_tmp" "$OUT"
chmod 640 "$OUT"
echo "secrets-backup: wrote $OUT ($(wc -l <"$tmp" | tr -dc '0-9') paths)"
