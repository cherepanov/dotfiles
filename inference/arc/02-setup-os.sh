#!/usr/bin/env bash
# Configure GPU access, record inventory, and verify SYCL sees the Intel GPU.
set -Eeuo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_cmd lspci
need_cmd lscpu

mkdir -p "$ROOT/system-info" "$MODELS"

TARGET_USER="${SUDO_USER:-$USER}"
echo "=== GPU groups for $TARGET_USER ==="
require_sudo
sudo usermod -aG render,video "$TARGET_USER"

if [[ ! -e /dev/dri/renderD128 ]]; then
    die "/dev/dri/renderD128 is missing. Check the Intel GPU driver and reboot if needed."
fi
if [[ ! -r /dev/dri/renderD128 || ! -w /dev/dri/renderD128 ]]; then
    echo "WARNING: current session cannot access /dev/dri/renderD128."
    echo "Log out and back in after the render/video group change, then re-run this script."
fi

echo "=== hardware inventory ==="
{
    date -Is
    uname -a
    lsb_release -a 2>&1 || cat /etc/os-release
    lscpu
    free -h
    lspci -nn
    ls -l /dev/dri/
    id
    groups
    echo "=== Intel GPU compiler libraries ==="
    ls -l /usr/lib/x86_64-linux-gnu/libigc.so.2 /usr/local/lib/libigc.so.2 /usr/local/lib/libigdfcl.so.2 /usr/local/lib/libopencl-clang2.so.16 2>&1 || true
} | tee "$ROOT/system-info/baseline.txt"

lspci -nn | grep -Ei 'vga|display|3d' || die "no GPU found in lspci."

load_oneapi
need_cmd icpx
need_cmd icx
need_cmd sycl-ls
icpx --version
require_sycl_gpu

detect_icpx_gcc_dir
{
    echo "ICPX_GCC_INSTALL_DIR=${ICPX_GCC_INSTALL_DIR}"
} >"$ROOT/system-info/icpx-gcc-dir.txt"

if [[ -n "$ICPX_GCC_INSTALL_DIR" ]]; then
    echo "Using GCC install dir for icpx: $ICPX_GCC_INSTALL_DIR"
else
    echo "icpx default C++ compile check passed."
fi

echo "OS setup completed."
echo "Inventory: $ROOT/system-info/baseline.txt"
if [[ ! -r /dev/dri/renderD128 || ! -w /dev/dri/renderD128 ]]; then
    echo "Log out and back in so render/video group membership applies to this session."
elif ! id -nG | grep -qw video; then
    echo "NOTE: this session can access /dev/dri/renderD128, but the user is not in the video group."
fi
echo "Next: ./03-compile-llama-sycl.sh"
