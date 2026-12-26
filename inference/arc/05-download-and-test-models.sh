#!/usr/bin/env bash
# Download the baseline coding model and smoke-test llama.cpp SYCL and OpenVINO GPU.
set -Eeuo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_cmd python3
mkdir -p "$MODELS" "$ROOT/results" "$HF_HOME"

avail_kb="$(df -Pk "$ROOT" | awk 'NR==2 {print $4}')"
if (( avail_kb < 30 * 1024 * 1024 )); then
    die "need at least 30 GiB free under $ROOT for the GGUF, Hugging Face weights, and OpenVINO IR."
fi

[[ -x "$HF_VENV/bin/hf" ]] || die "Hugging Face CLI missing. Run 04-install-openvino-hf.sh first."
[[ -x "$REPO/build/bin/llama-bench" ]] || die "llama-bench missing. Run 03-compile-llama-sycl.sh first."
[[ -x "$OV_VENV/bin/python" ]] || die "OpenVINO venv missing. Run 04-install-openvino-hf.sh first."

echo "=== download GGUF ==="
# shellcheck disable=SC1091
source "$HF_VENV/bin/activate"
hf download \
    "$GGUF_REPO" \
    "$GGUF_FILE" \
    --local-dir "$MODELS"
deactivate
[[ -f "$MODEL" ]] || die "model not found after download: $MODEL"
ls -lh "$MODEL"

load_oneapi
require_sycl_gpu

BENCH_LOG="$ROOT/results/llama-sycl-smoke.log"
echo "=== llama.cpp SYCL GPU smoke test ==="
if ! "$REPO/build/bin/llama-bench" \
    -m "$MODEL" \
    -ngl 99 \
    -p 128 \
    -n 32 \
    -r 1 \
    >"$BENCH_LOG" 2>&1; then
    cat "$BENCH_LOG"
    die "llama-bench GPU smoke test failed. See $BENCH_LOG"
fi
cat "$BENCH_LOG"

if ! grep -Eiq 'sycl|level_zero|Arc' "$BENCH_LOG"; then
    die "llama-bench output did not mention the SYCL/Arc GPU backend. See $BENCH_LOG"
fi

COMPLETION="$REPO/build/bin/llama-completion"
if [[ -x "$COMPLETION" ]]; then
    echo "=== llama.cpp completion smoke test ==="
    COMPLETION_ARGS=(-m "$MODEL" -ngl 99 -n 48 -p "Write a Python function that adds two integers.")
    if "$COMPLETION" --help 2>&1 | grep -Eq -- '-no-cnv|--no-conversation'; then
        COMPLETION_ARGS+=(-no-cnv)
    fi
    "$COMPLETION" "${COMPLETION_ARGS[@]}" | tee "$ROOT/results/llama-sycl-completion.txt"
fi

echo "=== OpenVINO INT4 export ==="
prefer_system_intel_libs
# shellcheck disable=SC1091
source "$OV_VENV/bin/activate"
if [[ ! -f "$OV_MODEL_DIR/openvino_model.xml" ]]; then
    optimum-cli export openvino \
        --model "$HF_MODEL" \
        --weight-format int4 \
        "$OV_MODEL_DIR"
fi

echo "=== OpenVINO GPU smoke test ==="
python - "$OV_MODEL_DIR" <<'PY' | tee "$ROOT/results/openvino-gpu-smoke.txt"
import sys
import time
import openvino as ov
import openvino_genai as ov_genai

model_dir = sys.argv[1]
core = ov.Core()
if "GPU" not in core.available_devices:
    raise SystemExit("OpenVINO GPU device is not available")

prompt = (
    "You are a senior software engineer. "
    "Write a Python function that reverses a UTF-8 string."
)

start = time.perf_counter()
pipe = ov_genai.LLMPipeline(model_dir, "GPU")
load_seconds = time.perf_counter() - start

start = time.perf_counter()
result = pipe.generate(prompt, max_new_tokens=64)
generation_seconds = time.perf_counter() - start

print(result)
print(f"Load time: {load_seconds:.2f}s")
print(f"Generation time: {generation_seconds:.2f}s")
if not str(result).strip():
    raise SystemExit("OpenVINO GPU generation returned empty output")
PY
deactivate

echo "Model download and smoke tests completed."
echo "GGUF: $MODEL"
echo "OpenVINO IR: $OV_MODEL_DIR"
echo "Results: $ROOT/results"
