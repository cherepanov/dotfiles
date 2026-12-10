#!/usr/bin/env bash
# Push postinstall.sh to the Kimax and run it over SSH.
# Requires working SSH (often root@192.168.2.36 after STA is up).
# OpenWrt stock has no sftp-server → scp -O.
set -euo pipefail
SCRIPT_PATH=$(readlink -f "${BASH_SOURCE[0]}")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")
HOST="${OPENWRT_HOST:-root@192.168.2.36}"
REMOTE="${REMOTE_PATH:-/tmp/kimax-postinstall.sh}"

usage() {
	cat <<EOF
Usage: $(basename "$SCRIPT_PATH") [-H host]

  Copy postinstall.sh to the router and run it.

Env: OPENWRT_HOST (default $HOST)
EOF
}

while [ $# -gt 0 ]; do
	case $1 in
	-H | --host) HOST=$2; shift 2 ;;
	-h | --help) usage; exit 0 ;;
	*) usage >&2; exit 1 ;;
	esac
done

SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)
SCP=(scp -O -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new)

echo "==> push → $HOST:$REMOTE"
"${SCP[@]}" "$SCRIPT_DIR/postinstall.sh" "$HOST:$REMOTE"
echo "==> run"
"${SSH[@]}" "$HOST" "chmod 755 $REMOTE && sh $REMOTE"
echo "==> done"
