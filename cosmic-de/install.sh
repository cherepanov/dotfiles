#!/usr/bin/env bash
# Install COSMIC on Ubuntu (hepp3n/cosmic-epoch PPA), like this machine:
# cosmic-session + cosmic-greeter, then import GNOME shortcuts.
# Does not touch lid-suspend / tb-wakeup / intel-lpmd / tpm-keyring (see bin/ and notes).
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
IMPORT="$SCRIPT_DIR/import-gnome-shortcuts.sh"
KDECONNECT="$SCRIPT_DIR/install-kdeconnect.sh"
PPA='ppa:hepp3n/cosmic-epoch'
IMPORT_ARGS=()
KEEP_GDM=no
SKIP_KDECONNECT=no

usage() {
	cat <<'EOF'
Usage: install.sh [options]

  Install COSMIC desktop on Ubuntu via hepp3n/cosmic-epoch, enable
  cosmic-greeter as the display manager, then run import-gnome-shortcuts.sh
  and install the Cosmic KDE Connect Flatpak applet.

Options:
  --disable-old-keys, -d   Forward to import-gnome-shortcuts.sh
  --keep-gdm               Leave current display manager (do not switch to cosmic-greeter)
  --skip-kdeconnect        Do not install io.github.hepp3n.kdeconnect Flatpak
  -h, --help               Show this help
EOF
}

for arg in "$@"; do
	case "$arg" in
	--disable-old-keys | -d) IMPORT_ARGS+=(--disable-old-keys) ;;
	--keep-gdm) KEEP_GDM=yes ;;
	--skip-kdeconnect) SKIP_KDECONNECT=yes ;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		echo "Unknown option: $arg (use --help)" >&2
		exit 1
		;;
	esac
done

if [[ ! -x $IMPORT ]]; then
	echo "Missing executable: $IMPORT" >&2
	exit 1
fi
if [[ $SKIP_KDECONNECT == no && ! -x $KDECONNECT ]]; then
	echo "Missing executable: $KDECONNECT" >&2
	exit 1
fi

# Real login user for shortcuts (import must not run as root).
if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
	TARGET_USER=${SUDO_USER:-}
	if [[ -z $TARGET_USER || $TARGET_USER == root ]]; then
		echo "Run as a normal user (sudo will be used for packages), so shortcuts land in your \$HOME." >&2
		exit 1
	fi
	TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
else
	TARGET_USER=$(id -un)
	TARGET_HOME=$HOME
fi

if [[ ! -r /etc/os-release ]]; then
	echo "Cannot read /etc/os-release" >&2
	exit 1
fi
# shellcheck source=/dev/null
. /etc/os-release
if [[ ${ID:-} != ubuntu ]]; then
	echo "This installer targets Ubuntu (found ID=${ID:-unknown})." >&2
	exit 1
fi

run_root() {
	if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
		"$@"
	else
		sudo "$@"
	fi
}

echo "==> Adding $PPA (suite: ${VERSION_CODENAME:-unknown})"
run_root apt-get install -y software-properties-common
run_root add-apt-repository -y "$PPA"
run_root apt-get update

echo "==> Installing cosmic-session (with recommends, matches this machine)"
# Prefer cosmic-greeter when debconf asks; --keep-gdm skips the switch later.
if [[ $KEEP_GDM == no ]]; then
	run_root debconf-set-selections <<'EOF'
cosmic-greeter shared/default-x-display-manager select cosmic-greeter
gdm3 shared/default-x-display-manager select cosmic-greeter
EOF
fi
run_root apt-get install -y cosmic-session

if [[ $KEEP_GDM == no ]]; then
	if [[ -f /lib/systemd/system/cosmic-greeter.service ]]; then
		echo "==> Setting display manager → cosmic-greeter"
		run_root systemctl enable cosmic-greeter.service
		run_root ln -sfn /lib/systemd/system/cosmic-greeter.service \
			/etc/systemd/system/display-manager.service
	else
		echo "Note: cosmic-greeter.service not found; leave display manager unchanged." >&2
	fi
fi

echo "==> Importing GNOME shortcuts for user $TARGET_USER"
if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
	runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" USER="$TARGET_USER" LOGNAME="$TARGET_USER" \
		"$IMPORT" "${IMPORT_ARGS[@]+"${IMPORT_ARGS[@]}"}"
else
	"$IMPORT" "${IMPORT_ARGS[@]+"${IMPORT_ARGS[@]}"}"
fi

if [[ $SKIP_KDECONNECT == no ]]; then
	echo "==> Installing Cosmic KDE Connect Flatpak for user $TARGET_USER"
	if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
		runuser -u "$TARGET_USER" -- env HOME="$TARGET_HOME" USER="$TARGET_USER" LOGNAME="$TARGET_USER" \
			XDG_DATA_HOME="${TARGET_HOME}/.local/share" \
			"$KDECONNECT"
	else
		"$KDECONNECT"
	fi
fi

echo
echo "COSMIC install done."
echo "  Packages: cosmic-session (+ recommends from apt)"
if [[ $KEEP_GDM == no ]]; then
	echo "  Display manager: cosmic-greeter (reboot or restart DM to take effect)"
else
	echo "  Display manager: left unchanged (--keep-gdm)"
fi
echo "  Shortcuts: ${TARGET_HOME}/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom"
echo "  XKB: ${TARGET_HOME}/.config/cosmic/com.system76.CosmicComp/v1/xkb_config (Caps Lock = layout switch)"
if [[ $SKIP_KDECONNECT == no ]]; then
	echo "  KDE Connect: Flatpak io.github.hepp3n.kdeconnect (add applet in Panel settings)"
fi
echo "Log out and pick the COSMIC session (or reboot into cosmic-greeter)."
echo "Power extras (lid suspend, TB wake) are not installed — see bin/ if you want them."
echo "Optional TPM keyring unlock is not run — see tpm-keyring-unlock.md."
