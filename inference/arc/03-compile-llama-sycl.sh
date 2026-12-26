#!/usr/bin/env bash
# Clone and build llama.cpp with the SYCL backend.
set -Eeuo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_cmd git
need_cmd cmake
mkdir -p "$ROOT"

load_oneapi
need_cmd icx
need_cmd icpx
need_cmd sycl-ls
require_sycl_gpu
detect_icpx_gcc_dir
cmake_compiler_flags

if [[ -d "$REPO/.git" ]]; then
    git -C "$REPO" pull --ff-only
else
    git clone https://github.com/ggml-org/llama.cpp.git "$REPO"
fi

cd "$REPO"
git rev-parse HEAD | tee "$ROOT/llama-commit.txt"

cmake -B build "${CMAKE_SYCL_FLAGS[@]}"
cmake --build build --parallel "$(nproc)"

test -x build/bin/llama-server
test -x build/bin/llama-bench
test -x build/bin/llama-completion || test -x build/bin/llama-cli

if [[ -x build/bin/llama-ls-sycl-device ]]; then
    echo "=== llama.cpp SYCL devices ==="
    ./build/bin/llama-ls-sycl-device
fi

echo "Build completed."
echo "Server: $REPO/build/bin/llama-server"
echo "Benchmark: $REPO/build/bin/llama-bench"
echo "Next: ./04-install-openvino-hf.sh"
