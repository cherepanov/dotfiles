#!/usr/bin/env bash
# Grep Kimax HDD sync logs over SSH for last-run warnings and errors.
# Usage: ./sync-log-grep.sh [user@host]
# Host: arg, else OPENWRT_HOST from .env, else root@192.168.2.36
# Exit: 0 clean, 1 matches found, 2 ssh/setup fail
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="${INFRA_ENV_FILE:-$ROOT/.env}"
if [ -f "$ENV_FILE" ]; then
	# shellcheck disable=SC1090
	set -a
	. "$ENV_FILE"
	set +a
fi

HOST="${1:-${OPENWRT_HOST:-root@192.168.2.36}}"

remote=$(cat <<'EOF'
plog=/mnt/sda1/folders.txt.pipeline.log
alog=/mnt/sda1/rsync_sync.log
wlog=/mnt/sda1/rsync_sync_wh.log
pat="WARNING:|ERROR:|completed with warnings|transport dead|Pipeline stopped|rsync error|failed with exit|still not mounted"
start=
if [ -f "$plog" ]; then
	start=$(grep "Pipeline step folders: scan" "$plog" | tail -1 | cut -c1-19)
fi
# No pipeline marker: last job-only start near EOF of the job logs.
if [ -z "$start" ]; then
	for f in "$alog" "$wlog"; do
		[ -f "$f" ] || continue
		ts=$(tail -c 1048576 "$f" | grep "Starting ssh job" | tail -1 | cut -c1-19)
		[ -n "$ts" ] || continue
		if [ -z "$start" ] || [ "$ts" \> "$start" ]; then
			start=$ts
		fi
	done
fi
[ -n "$start" ] || {
	echo "error: no run marker in HDD logs" >&2
	exit 2
}
echo "last run start: $start" >&2
found=0
for f in "$plog" "$alog" "$wlog"; do
	if [ ! -f "$f" ]; then
		echo "missing $f" >&2
		continue
	fi
	echo "scan $f" >&2
	if awk -v start="$start" -v pat="$pat" -v file="$f" '
		/^[0-9][0-9][0-9][0-9]-/ {
			keep = (substr($0, 1, 19) >= start)
		}
		keep && $0 ~ pat && $0 !~ /code 23/ { print file ": " $0; hit=1 }
		END { exit hit ? 0 : 1 }
	' "$f"; then
		found=1
	fi
done
[ "$found" = 1 ] && exit 1
exit 0
EOF
)

set +e
printf '%s\n' "$remote" | ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" ash -s
ec=$?
set -e
if [ "$ec" -eq 255 ]; then
	echo "error: ssh $HOST failed" >&2
	exit 2
fi
exit "$ec"
