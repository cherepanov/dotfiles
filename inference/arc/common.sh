#!/usr/bin/env bash
# Shared paths and checks for the Intel Arc inference setup scripts.

ROOT="${ROOT:-$HOME/llm-intel}"
REPO="${REPO:-$ROOT/llama.cpp}"
MODELS="${MODELS:-$ROOT/models}"
HF_VENV="${HF_VENV:-$ROOT/hf-venv}"
OV_VENV="${OV_VENV:-$ROOT/ov-venv}"
ONEAPI_SETVARS="${ONEAPI_SETVARS:-/opt/intel/oneapi/setvars.sh}"
GGUF_REPO="${GGUF_REPO:-bartowski/Qwen2.5-Coder-7B-Instruct-GGUF}"
GGUF_FILE="${GGUF_FILE:-Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf}"
HF_MODEL="${HF_MODEL:-Qwen/Qwen2.5-Coder-7B-Instruct}"
MODEL="${MODEL:-$MODELS/$GGUF_FILE}"
OV_MODEL_DIR="${OV_MODEL_DIR:-$MODELS/qwen-openvino}"
# Keep Hugging Face downloads inside the runtime tree. The default
# ~/.cache/huggingface/hub has root-owned .locks and blobs on this machine.
HF_HOME="${HF_HOME:-$ROOT/hf-home}"
export HF_HOME
export HUGGINGFACE_HUB_CACHE="${HUGGINGFACE_HUB_CACHE:-$HF_HOME/hub}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

require_sudo() {
    if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
        return 0
    fi
    need_cmd sudo
    if sudo -n true >/dev/null 2>&1; then
        return 0
    fi
    if [[ -t 0 && -t 1 ]]; then
        sudo -v
        return 0
    fi
    die "sudo needs a password, and this session is non-interactive. Re-run from a terminal."
}

pkg_installed() {
    dpkg -s "$1" >/dev/null 2>&1
}

prefer_system_intel_libs() {
    # /usr/local/lib is searched before /usr/lib. A leftover IGC there can
    # shadow the newer distro/PPA compiler and make SYCL JIT fail with
    # "The program was built for 1 devices".
    if [[ -e /usr/local/lib/libigc.so.2 || -e /usr/local/lib/libigdfcl.so.2 || -e /usr/local/lib/libopencl-clang2.so.16 ]]; then
        export LD_LIBRARY_PATH="/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        echo "NOTE: preferring system Intel GPU compiler libraries over /usr/local/lib."
    fi
}

load_oneapi() {
    [[ -f "$ONEAPI_SETVARS" ]] || die "$ONEAPI_SETVARS not found. Run 01-install-packages.sh first."
    # oneAPI setvars is not nounset-safe, and a second source in the same
    # shell returns 3 unless --force is passed.
    set +u
    # shellcheck disable=SC1090
    source "$ONEAPI_SETVARS" --force >/dev/null
    set -u
    command -v icpx >/dev/null 2>&1 || die "oneAPI environment loaded, but icpx is still missing."
    prefer_system_intel_libs
}

require_sycl_gpu() {
    local sycl_out
    need_cmd sycl-ls
    echo "=== SYCL devices ==="
    sycl_out="$(sycl-ls)"
    printf '%s\n' "$sycl_out"
    grep -qi 'level_zero:gpu' <<<"$sycl_out" || die "no Level Zero GPU was enumerated by SYCL."
}

icpx_compiles() {
    local extra=("$@")
    local src out
    src="$(mktemp --suffix=.cpp)"
    out="$(mktemp)"
    cat >"$src" <<'EOF'
#include <iostream>
int main() { std::cout << "ok\n"; }
EOF
    if icpx "${extra[@]}" "$src" -o "$out" >/dev/null 2>&1; then
        rm -f "$src" "$out"
        return 0
    fi
    rm -f "$src" "$out"
    return 1
}

detect_icpx_gcc_dir() {
    ICPX_GCC_INSTALL_DIR=""
    need_cmd icpx
    if icpx_compiles; then
        return 0
    fi

    local dir
    for dir in /usr/lib/gcc/x86_64-linux-gnu/*; do
        [[ -d "$dir" ]] || continue
        if icpx_compiles --gcc-install-dir="$dir"; then
            ICPX_GCC_INSTALL_DIR="$dir"
            echo "icpx needs --gcc-install-dir=$dir"
            return 0
        fi
    done
    die "icpx cannot compile C++. Install matching libstdc++-*-dev headers and retry."
}

cmake_compiler_flags() {
    CMAKE_SYCL_FLAGS=(
        -DCMAKE_BUILD_TYPE=Release
        -DCMAKE_C_COMPILER=icx
        -DCMAKE_CXX_COMPILER=icpx
        -DGGML_SYCL=ON
        -DGGML_SYCL_F16=ON
        -DLLAMA_BUILD_SERVER=ON
        -DLLAMA_BUILD_TESTS=ON
        -DLLAMA_OPENSSL=ON
    )
    if [[ -n "${ICPX_GCC_INSTALL_DIR:-}" ]]; then
        CMAKE_SYCL_FLAGS+=(
            "-DCMAKE_C_FLAGS=--gcc-install-dir=${ICPX_GCC_INSTALL_DIR}"
            "-DCMAKE_CXX_FLAGS=--gcc-install-dir=${ICPX_GCC_INSTALL_DIR}"
        )
    fi
}
