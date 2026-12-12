#!/usr/bin/env bash
# Install Cosmic KDE Connect applet (cosmic-ext-orbit / hepp3n).
# https://github.com/cosmic-ext-orbit/kdeconnect
# Prefers user Flatpak from the COSMIC remote; falls back to git+cargo if the
# Flatpak pull is corrupt (known checksum failures on apt.pop-os.org/cosmic).
# Conflicts with distro kdeconnect (same UDP/TCP port 1716).
set -euo pipefail

APP_ID='io.github.hepp3n.kdeconnect'
COSMIC_REMOTE='cosmic'
COSMIC_REMOTE_URL='https://apt.pop-os.org/cosmic/cosmic.flatpakrepo'
REPO_URL='https://github.com/cosmic-ext-orbit/kdeconnect.git'
SRC_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/cosmic-de/kdeconnect-src"

usage() {
	cat <<'EOF'
Usage: install-kdeconnect.sh [options]

  Install Cosmic KDE Connect (Flatpak preferred, source fallback).
  Removes distro kdeconnect if present (port conflict).

Options:
  --from-source     Skip Flatpak; build+install from git with just
  --skip-firewall   Do not open UFW 1714-1764/tcp+udp when ufw is active
  -h, --help        Show this help
EOF
}

SKIP_FIREWALL=no
FROM_SOURCE=no
for arg in "$@"; do
	case "$arg" in
	--skip-firewall) SKIP_FIREWALL=yes ;;
	--from-source) FROM_SOURCE=yes ;;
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

if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
	echo "Run as a normal user (Flatpak --user / ~/.local install). Root is not supported." >&2
	exit 1
fi

run_root() {
	if command -v sudo >/dev/null; then
		# Honor SUDO_ASKPASS when set (non-interactive SSH installs).
		if [[ -n ${SUDO_ASKPASS:-} ]]; then
			sudo -A "$@"
		else
			sudo "$@"
		fi
	else
		echo "Need root for: $*" >&2
		exit 1
	fi
}

# Official KDE Connect fights this implementation on port 1716.
if dpkg -l kdeconnect 2>/dev/null | grep -q '^ii'; then
	echo "==> Removing distro kdeconnect (conflicts on port 1716)"
	run_root apt-get remove -y kdeconnect
fi

open_firewall_if_needed() {
	[[ $SKIP_FIREWALL == yes ]] && return 0
	command -v ufw >/dev/null || return 0
	if run_root ufw status 2>/dev/null | grep -qi 'Status: active'; then
		echo "==> UFW active: allowing KDE Connect ports 1714:1764/tcp+udp"
		run_root ufw allow 1714:1764/tcp
		run_root ufw allow 1714:1764/udp
	fi
}

install_via_flatpak() {
	command -v flatpak >/dev/null || return 1
	echo "==> Ensuring Flatpak remotes: flathub + $COSMIC_REMOTE"
	flatpak remote-add --if-not-exists --user flathub https://dl.flathub.org/repo/flathub.flatpakrepo
	flatpak remote-add --if-not-exists --user "$COSMIC_REMOTE" "$COSMIC_REMOTE_URL"
	flatpak update --appstream --user flathub >/dev/null 2>&1 || true
	flatpak update --appstream --user "$COSMIC_REMOTE" >/dev/null 2>&1 || true
	# Runtime lives on Flathub; app on COSMIC remote.
	echo "==> Ensuring Freedesktop Platform 26.08 runtime"
	flatpak install -y --user flathub org.freedesktop.Platform//26.08 \
		|| flatpak install -y --user flathub org.freedesktop.Platform/x86_64/26.08 \
		|| true
	echo "==> Installing $APP_ID (user Flatpak)"
	# --no-static-deltas: avoid some bad delta objects on the COSMIC remote
	flatpak install -y --user --no-static-deltas "$COSMIC_REMOTE" "$APP_ID"
}

install_via_source() {
	echo "==> Building KDE Connect from source ($REPO_URL)"
	run_root apt-get install -y \
		build-essential pkg-config git \
		libxkbcommon-dev libdbus-1-dev \
		just 2>/dev/null || run_root apt-get install -y \
		build-essential pkg-config git \
		libxkbcommon-dev libdbus-1-dev

	export PATH="${HOME}/.cargo/bin:${PATH}"
	if ! command -v cargo >/dev/null; then
		echo "cargo/rustc required for source install." >&2
		exit 1
	fi
	# Upstream currently needs a recent rustc (libcosmic / iced).
	if command -v rustup >/dev/null; then
		rustup install 1.93.0 >/dev/null
		rustup default 1.93.0 >/dev/null
	fi
	if ! command -v just >/dev/null; then
		cargo install just --locked
	fi

	mkdir -p "$(dirname "$SRC_DIR")"
	if [[ -d $SRC_DIR/.git ]]; then
		git -C "$SRC_DIR" fetch --depth 1 origin
		git -C "$SRC_DIR" reset --hard origin/HEAD
	else
		rm -rf "$SRC_DIR"
		git clone --depth 1 "$REPO_URL" "$SRC_DIR"
	fi
	(
		cd "$SRC_DIR"
		just install
	)
}

METHOD=''
if [[ $FROM_SOURCE == yes ]]; then
	install_via_source
	METHOD=source
elif install_via_flatpak; then
	METHOD=flatpak
else
	echo "Flatpak install failed; falling back to source build." >&2
	install_via_source
	METHOD=source
fi

open_firewall_if_needed

if ! command -v sshfs >/dev/null; then
	echo "Note: install sshfs for Browse Device / SFTP (apt install sshfs)." >&2
fi

echo
echo "KDE Connect installed via $METHOD."
echo "  Add applet: COSMIC Settings → Desktop → Panel → Configure Panel Applets → KDE Connect"
echo "  Log out/in if the applet does not appear yet."
echo "  Docs: https://github.com/cosmic-ext-orbit/kdeconnect"
