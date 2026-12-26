#!/usr/bin/env bash
# Create Python environments for Hugging Face downloads and OpenVINO GenAI.
set -Eeuo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_cmd python3
mkdir -p "$ROOT" "$MODELS" "$HF_HOME"

HF_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}/huggingface"
if [[ -d "$HF_CACHE_HOME" && ! -w "$HF_CACHE_HOME/hub/.locks" ]]; then
    echo "=== repair Hugging Face cache ownership ==="
    require_sudo
    sudo chown -R "$USER:$USER" "$HF_CACHE_HOME"
fi

echo "=== Hugging Face CLI ==="
python3 -m venv "$HF_VENV"
# shellcheck disable=SC1091
source "$HF_VENV/bin/activate"
pip install -U pip huggingface_hub
need_cmd hf
hf version || hf --help >/dev/null
deactivate

echo "=== OpenVINO GenAI ==="
python3 -m venv "$OV_VENV"
# shellcheck disable=SC1091
source "$OV_VENV/bin/activate"
pip install -U pip
pip install openvino-genai huggingface_hub
# Pin CPU torch first so optimum-intel does not pull CUDA wheels on this Intel-only machine.
# Versions match what optimum-intel 2.4.1 and nncf 3.5.0 currently accept.
pip install "torch==2.15.0" "torchvision==0.29.2" --index-url https://download.pytorch.org/whl/cpu
pip install "optimum-intel[openvino]"
if python -c 'import torch,sys; sys.exit(0 if "+cpu" in torch.__version__ else 1)'; then
    :
else
    pip install --force-reinstall "torch==2.15.0" "torchvision==0.29.2" --index-url https://download.pytorch.org/whl/cpu
fi
pip install "networkx==3.6.1"

prefer_system_intel_libs
python - <<'PY'
import openvino as ov

core = ov.Core()
print("Available devices:")
for device in core.available_devices:
    print(device)
if "GPU" not in core.available_devices:
    raise SystemExit("OpenVINO GPU device is not available")
PY

python - <<'PY'
import openvino_genai  # noqa: F401
print("openvino_genai import ok")
PY

need_cmd optimum-cli
deactivate

echo "OpenVINO and Hugging Face CLI install completed."
echo "HF venv: $HF_VENV"
echo "OpenVINO venv: $OV_VENV"
echo "Next: ./05-download-and-test-models.sh"
