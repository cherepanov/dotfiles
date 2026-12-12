#!/usr/bin/env bash
# Prepare this LAN host for sync-wh (backup@WH_REMOTE_HOST ← Kimax).
# Run on the machine that owns WH_BACKUP_DIRS (e.g. 192.168.2.73 / wh2).
# Needs root (sudo).
set -euo pipefail

USER_NAME="${WH_REMOTE_USER:-backup}"
HOME_DIR=$(getent passwd "$USER_NAME" | cut -d: -f6)
SHELL_BIN="${BACKUP_SHELL:-/bin/bash}"
KIMAX_HOST="${OPENWRT_HOST:-root@192.168.2.36}"
PUB_FILE="${KIMAX_PUBKEY_FILE:-}"
ACL_HOME="${ACL_HOME_DIR:-}" # default: first non-backup dir under /home

die() { echo "error: $*" >&2; exit 1; }
log() { echo "==> $*"; }

[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0"

command -v rsync >/dev/null || die "rsync not installed"
command -v getent >/dev/null || die "getent missing"

if ! getent passwd "$USER_NAME" >/dev/null; then
	log "creating user $USER_NAME"
	useradd --create-home --shell "$SHELL_BIN" "$USER_NAME"
else
	log "user $USER_NAME exists"
fi

HOME_DIR=$(getent passwd "$USER_NAME" | cut -d: -f6)
[ -n "$HOME_DIR" ] && [ -d "$HOME_DIR" ] || die "no home for $USER_NAME"

cur_shell=$(getent passwd "$USER_NAME" | cut -d: -f7)
if [ "$cur_shell" = /usr/sbin/nologin ] || [ "$cur_shell" = /sbin/nologin ] || [ "$cur_shell" = /bin/false ]; then
	log "shell $cur_shell → $SHELL_BIN (nologin breaks sync-wh SSH)"
	usermod -s "$SHELL_BIN" "$USER_NAME"
else
	log "shell already $cur_shell"
fi

# Kimax pubkey
if [ -z "$PUB_FILE" ]; then
	PUB_FILE=$(mktemp)
	trap 'rm -f "$PUB_FILE"' EXIT
	log "fetching pubkey from $KIMAX_HOST"
	ssh -o BatchMode=yes -o ConnectTimeout=8 "$KIMAX_HOST" 'cat /root/.ssh/id_rsa.pub' >"$PUB_FILE" \
		|| die "cannot read $KIMAX_HOST:/root/.ssh/id_rsa.pub (set KIMAX_PUBKEY_FILE=...)"
fi
[ -s "$PUB_FILE" ] || die "empty pubkey file $PUB_FILE"
PUB=$(head -1 "$PUB_FILE")

log "install authorized_keys for $USER_NAME"
install -d -m 700 -o "$USER_NAME" -g "$USER_NAME" "$HOME_DIR/.ssh"
AUTH="$HOME_DIR/.ssh/authorized_keys"
touch "$AUTH"
chmod 600 "$AUTH"
chown "$USER_NAME:$USER_NAME" "$AUTH"
grep -qxF "$PUB" "$AUTH" 2>/dev/null || echo "$PUB" >>"$AUTH"
chown -R "$USER_NAME:$USER_NAME" "$HOME_DIR/.ssh"

# ACL so backup can read other homes under /home (default: /home/<first interactive user>)
if command -v setfacl >/dev/null; then
	if [ -z "$ACL_HOME" ]; then
		for d in /home/*; do
			[ -d "$d" ] || continue
			base=$(basename "$d")
			[ "$base" = "$USER_NAME" ] && continue
			ACL_HOME=$d
			break
		done
	fi
	if [ -n "${ACL_HOME:-}" ] && [ -d "$ACL_HOME" ]; then
		log "ACL: $USER_NAME rx on $ACL_HOME (recursive)"
		setfacl -m "u:${USER_NAME}:rx" "$ACL_HOME"
		find "$ACL_HOME" -type d -exec setfacl -m "u:${USER_NAME}:rx" {} + 2>/dev/null || true
		find "$ACL_HOME" -type f -exec setfacl -m "u:${USER_NAME}:r" {} + 2>/dev/null || true
	else
		log "no ACL_HOME to grant (set ACL_HOME_DIR=/home/you)"
	fi
else
	log "setfacl missing — other homes may stay unreadable"
fi

log "permission check as $USER_NAME"
for d in /home /etc /opt; do
	if runuser -u "$USER_NAME" -- test -r "$d" && runuser -u "$USER_NAME" -- test -x "$d"; then
		echo "  OK  rx $d"
	else
		echo "  NO  rx $d"
	fi
done
if [ -n "${ACL_HOME:-}" ]; then
	if runuser -u "$USER_NAME" -- test -r "$ACL_HOME" && runuser -u "$USER_NAME" -- test -x "$ACL_HOME"; then
		echo "  OK  rx $ACL_HOME"
	else
		echo "  NO  rx $ACL_HOME"
	fi
fi

echo
echo "=== /home ==="
runuser -u "$USER_NAME" -- ls -la /home
echo "=== /opt ==="
runuser -u "$USER_NAME" -- ls -la /opt
echo "=== /etc (head) ==="
runuser -u "$USER_NAME" -- ls /etc | head -20

echo
log "done — from Kimax: ssh -i /root/.ssh/id_rsa ${USER_NAME}@<this-host> echo ok"
log "then: /usr/bin/sync-wh"
