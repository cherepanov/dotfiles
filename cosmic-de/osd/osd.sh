#!/usr/bin/env bash
set -euo pipefail

# Patch base: pop-os/cosmic-osd c8d86ac. Installed PPA build is still 1.12.0~3d8f746~s.
COSMIC_OSD_REV="${COSMIC_OSD_REV:-c8d86ac}"
REPO_URL="https://github.com/pop-os/cosmic-osd.git"
BUILD_DIR="/tmp/cosmic-osd-build"
TARGET_BIN="${HOME}/.local/bin/cosmic-osd"
# TARGET_BIN="/usr/bin/cosmic-osd"
# DIVERT_BIN="/usr/bin/cosmic-osd.ppa"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PATCH_DIR="$SCRIPT_DIR/patches"

usage() {
    echo "Usage: $0 [install|revert]"
    echo "  install  - Build cosmic-osd with patches/ and install to ~/.local/bin"
    echo "  revert   - Remove the ~/.local/bin override"
    exit 1
}

apply_patches() {
    local patch
    shopt -s nullglob
    for patch in "$PATCH_DIR"/*.patch; do
        echo "    applying $(basename "$patch")"
        git apply --whitespace=nowarn "$patch"
    done
}

install_patched() {
    echo "==> 1. Installing build dependencies..."
    sudo apt-get update
    sudo apt-get install -y \
        git curl build-essential pkg-config clang lld \
        libxkbcommon-dev libwayland-dev libudev-dev libinput-dev \
        libpipewire-0.3-dev libpulse-dev libsystemd-dev

    # Check if Rust/Cargo is installed and recent enough (cosmic-osd requires Rust >= 1.93 / edition 2024)
    if ! command -v cargo >/dev/null 2>&1; then
        echo "==> Cargo not found. Installing Rust toolchain via rustup..."
        curl --proto '=https' --tlsv1.2 -sSf https://rustup.rs | sh -s -- -y
        # shellcheck source=/dev/null
        source "$HOME/.cargo/env"
    fi

    echo "==> 2. Cloning cosmic-osd ${COSMIC_OSD_REV} and applying patches..."
    rm -rf "$BUILD_DIR"
    git clone "$REPO_URL" "$BUILD_DIR"
    cd "$BUILD_DIR"
    git checkout --detach "$COSMIC_OSD_REV"
    apply_patches

    echo "==> 3. Compiling cosmic-osd (release mode, this may take a few minutes)..."
    POLKIT_AGENT_HELPER_1="/usr/libexec/polkit-agent-helper-1" cargo test --bin cosmic-osd
    POLKIT_AGENT_HELPER_1="/usr/libexec/polkit-agent-helper-1" cargo build --release

    echo "==> 4. Installing patched binary to ${TARGET_BIN}..."
    # dpkg-divert tells apt to unpack future PPA updates to cosmic-osd.ppa instead of overwriting ours
    # if ! dpkg-divert --list "$TARGET_BIN" | grep -q "$TARGET_BIN"; then
    #     sudo dpkg-divert --add --rename --divert "$DIVERT_BIN" "$TARGET_BIN"
    # fi
    # sudo install -m 755 target/release/cosmic-osd "$TARGET_BIN"
    mkdir -p "$(dirname "$TARGET_BIN")"
    install -m 755 target/release/cosmic-osd "$TARGET_BIN"

    echo "==> 5. Installing layout-OSD config if missing, then stopping cosmic-osd..."
    local osd_config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicOsd/v1"
    mkdir -p "$osd_config_dir"
    if [[ ! -e "$osd_config_dir/show_keyboard_layout_osd" ]]; then
        cp -a "$SCRIPT_DIR/config/show_keyboard_layout_osd" "$osd_config_dir/"
    fi
    killall cosmic-osd || true
    sleep 1
    if ! pgrep -x cosmic-osd >/dev/null; then
        echo "cosmic-osd is not running; log out and back in so cosmic-session starts it"
    fi

    echo "==> 6. Cleaning up build directory..."
    rm -rf "$BUILD_DIR"

    echo "Done! Patched cosmic-osd is installed. OSD popups stay on until a com.system76.CosmicOsd key is false."
}

revert_ppa() {
    echo "==> Removing ~/.local/bin/cosmic-osd override..."

    rm -f "$TARGET_BIN"

    # if dpkg-divert --list /usr/bin/cosmic-osd | grep -q /usr/bin/cosmic-osd; then
    #     sudo rm -f /usr/bin/cosmic-osd
    #     sudo dpkg-divert --remove --rename --divert /usr/bin/cosmic-osd.ppa /usr/bin/cosmic-osd
    # fi
    # sudo apt-get update
    # sudo apt-get install --reinstall -y cosmic-osd
    killall cosmic-osd || true

    echo "Done! Session PATH falls back to /usr/bin/cosmic-osd."
}

case "${1:-}" in
    install) install_patched ;;
    revert)  revert_ppa ;;
    *)       usage ;;
esac
