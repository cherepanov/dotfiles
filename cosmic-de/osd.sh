#!/usr/bin/env bash
set -euo pipefail

# Commit that introduced the keyboard layout change OSD
LAYOUT_OSD_COMMIT="aee6ee9a6858e3dc0e37261abe013a6b1efe5c7b"
REPO_URL="https://github.com/pop-os/cosmic-osd.git"
BUILD_DIR="/tmp/cosmic-osd-build"
TARGET_BIN="/usr/bin/cosmic-osd"
DIVERT_BIN="/usr/bin/cosmic-osd.ppa"

usage() {
    echo "Usage: $0 [install|revert]"
    echo "  install  - Install build deps, build cosmic-osd without layout OSD, and replace binary"
    echo "  revert   - Remove custom binary and restore the official PPA version"
    exit 1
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

    echo "==> 2. Cloning cosmic-osd and reverting layout OSD commit..."
    rm -rf "$BUILD_DIR"
    git clone "$REPO_URL" "$BUILD_DIR"
    cd "$BUILD_DIR"

    # Match the installed PPA version tag if possible, otherwise use latest master
    if ! git revert "$LAYOUT_OSD_COMMIT" --no-edit; then
        echo "ERROR: Clean git revert failed due to upstream code changes."
        echo "Check $BUILD_DIR to resolve conflicts manually, then re-run."
        exit 1
    fi

    echo "==> 3. Compiling cosmic-osd (release mode, this may take a few minutes)..."
    POLKIT_AGENT_HELPER_1="/usr/libexec/polkit-agent-helper-1" cargo build --release

    echo "==> 4. Diverting PPA binary and installing patched binary..."
    # dpkg-divert tells apt to unpack future PPA updates to cosmic-osd.ppa instead of overwriting ours
    if ! dpkg-divert --list "$TARGET_BIN" | grep -q "$TARGET_BIN"; then
        sudo dpkg-divert --add --rename --divert "$DIVERT_BIN" "$TARGET_BIN"
    fi

    sudo install -m 755 target/release/cosmic-osd "$TARGET_BIN"

    echo "==> 5. Restarting cosmic-osd..."
    killall cosmic-osd || true

    echo "==> 6. Cleaning up build directory..."
    rm -rf "$BUILD_DIR"

    echo "Done! Keyboard layout OSD is disabled while volume/brightness/polkit remain active."
}

revert_ppa() {
    echo "==> Reverting to PPA version of cosmic-osd..."

    if dpkg-divert --list "$TARGET_BIN" | grep -q "$TARGET_BIN"; then
        sudo rm -f "$TARGET_BIN"
        sudo dpkg-divert --remove --rename --divert "$DIVERT_BIN" "$TARGET_BIN"
    fi

    sudo apt-get update
    sudo apt-get install --reinstall -y cosmic-osd
    killall cosmic-osd || true

    echo "Done! Restored the official PPA version of cosmic-osd."
}

case "${1:-}" in
    install) install_patched ;;
    revert)  revert_ppa ;;
    *)       usage ;;
esac
