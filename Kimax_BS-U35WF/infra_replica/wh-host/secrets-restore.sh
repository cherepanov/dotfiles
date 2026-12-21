#!/usr/bin/env bash
# Unpack secrets-L0 + secrets-inc chain (or legacy secrets.tar.gz) into DEST.
# Also unpacks etc-secrets.tar.gz → DEST/etc when present.
# Usage: secrets-restore.sh [ARCHIVE_DIR] [DEST]
# Defaults: ~/Backups/secrets  →  ~/Backups/secrets-restored
set -euo pipefail

HOME="${HOME:-$(getent passwd "$(id -un)" | cut -d: -f6)}"
SRC="${1:-${SECRETS_BACKUP_DIR:-$HOME/Backups/secrets}}"
DEST="${2:-$HOME/Backups/secrets-restored}"

[ -d "$SRC" ] || {
	echo "error: missing archive dir $SRC" >&2
	exit 1
}

mkdir -p "$DEST"
found=0

# Latest L0 starts the chain; apply incrementals with stamp >= L0 (same-second ok).
l0=
for f in "$SRC"/secrets-L0-*.tar.gz; do
	[ -f "$f" ] || continue
	if [ -z "$l0" ] || [ "$f" \> "$l0" ]; then
		l0=$f
	fi
done

if [ -n "$l0" ]; then
	echo "secrets-restore: $l0 → $DEST"
	tar -C "$DEST" -g /dev/null -xzf "$l0"
	l0_stamp=${l0##*secrets-L0-}
	l0_stamp=${l0_stamp%.tar.gz}
	# Dated names sort chronologically; apply every inc from this chain.
	while IFS= read -r inc; do
		[ -n "$inc" ] && [ -f "$inc" ] || continue
		inc_stamp=${inc##*secrets-inc-}
		inc_stamp=${inc_stamp%.tar.gz}
		[ "$inc_stamp" \< "$l0_stamp" ] && continue
		echo "secrets-restore: $inc → $DEST"
		tar -C "$DEST" -g /dev/null -xzf "$inc"
	done < <(printf '%s\n' "$SRC"/secrets-inc-*.tar.gz | LC_ALL=C sort)
	found=1
elif [ -f "$SRC/secrets.tar.gz" ]; then
	echo "secrets-restore: legacy $SRC/secrets.tar.gz → $DEST"
	tar -C "$DEST" -xzf "$SRC/secrets.tar.gz"
	found=1
fi

if [ -f "$SRC/etc-secrets.tar.gz" ]; then
	mkdir -p "$DEST/etc"
	echo "secrets-restore: $SRC/etc-secrets.tar.gz → $DEST/etc"
	tar -C "$DEST/etc" -xzf "$SRC/etc-secrets.tar.gz"
	found=1
fi

[ "$found" -eq 1 ] || {
	echo "error: no secrets-L0-*.tar.gz, secrets.tar.gz, or etc-secrets.tar.gz in $SRC" >&2
	exit 1
}

echo "secrets-restore: done → $DEST"
