#!/usr/bin/env bash
# Run the Intel Arc inference setup scripts in order.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"
require_sudo

STEPS=(
    01-install-packages.sh
    02-setup-os.sh
    03-compile-llama-sycl.sh
    04-install-openvino-hf.sh
    05-download-and-test-models.sh
)

for step in "${STEPS[@]}"; do
    path="$SCRIPT_DIR/$step"
    [[ -x "$path" ]] || chmod +x "$path"
    echo
    echo "======== $step ========"
    "$path"
done

echo
echo "All setup steps completed."
echo "llama-server example:"
echo "  source /opt/intel/oneapi/setvars.sh --force"
echo "  # If /usr/local/lib still has an older IGC, prefer the system compiler:"
echo "  export LD_LIBRARY_PATH=/usr/lib/x86_64-linux-gnu\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
echo "  $HOME/llm-intel/llama.cpp/build/bin/llama-server --model $HOME/llm-intel/models/Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf --alias qwen-coder --n-gpu-layers 99 --ctx-size 8192 --parallel 1 --jinja --host 127.0.0.1 --port 8080"
