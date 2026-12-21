#!/usr/bin/env bash
# Incremental tar of listed $HOME paths → ~/Backups/secrets/
# Level 0: secrets-L0-YYYY-MM-DD_HHMMSS.tar.gz
# Later:   secrets-inc-YYYY-MM-DD_HHMMSS.tar.gz  (snapshot: secrets.snar)
set -euo pipefail

HOME="${HOME:-$(getent passwd "$(id -un)" | cut -d: -f6)}"
[ -n "$HOME" ] && [ -d "$HOME" ] || {
	echo "error: no HOME" >&2
	exit 1
}

LIST="${SECRETS_BACKUP_LIST:-$HOME/.config/secrets-backup.list}"
OUT_DIR="${SECRETS_BACKUP_DIR:-$HOME/Backups/secrets}"
SNAR="$OUT_DIR/secrets.snar"

[ -f "$LIST" ] || {
	echo "error: missing list $LIST" >&2
	exit 1
}

tmp=$(mktemp)
trap 'rm -f "$tmp" "${out_tmp:-}" "${snar_bak:-}"' EXIT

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
level=inc
# New chain if snapshot or any L0 is missing.
if [ ! -f "$SNAR" ] || ! ls "$OUT_DIR"/secrets-L0-*.tar.gz >/dev/null 2>&1; then
	level=L0
	rm -f "$SNAR"
fi
stamp=$(date +%F_%H%M%S)
OUT="$OUT_DIR/secrets-${level}-${stamp}.tar.gz"
# Keep date+time unique so L0 and inc never share a name in the same second.
while [ -e "$OUT" ]; do
	sleep 1
	stamp=$(date +%F_%H%M%S)
	OUT="$OUT_DIR/secrets-${level}-${stamp}.tar.gz"
done
out_tmp="$OUT.tmp"
snar_bak=
if [ -f "$SNAR" ]; then
	snar_bak=$(mktemp)
	cp -a "$SNAR" "$snar_bak"
fi

# tar 1 = files vanished/changed while reading live trees (Chrome/Cursor); keep the archive.
set +e
tar -C "$HOME" -g "$SNAR" -czf "$out_tmp" -T "$tmp"
tar_ec=$?
set -e
if [ "$tar_ec" -gt 1 ]; then
	[ -n "$snar_bak" ] && cp -a "$snar_bak" "$SNAR"
	[ "$level" = L0 ] && rm -f "$SNAR"
	echo "error: tar failed ($tar_ec)" >&2
	exit 1
fi
[ "$tar_ec" -eq 1 ] && echo "secrets-backup: tar warnings (files changed or vanished)" >&2
mv -f "$out_tmp" "$OUT"
chmod 640 "$OUT"
[ -f "$SNAR" ] && chmod 600 "$SNAR"
echo "secrets-backup: wrote $OUT ($level, $(wc -l <"$tmp" | tr -dc '0-9') paths)"
