# Intel Arc Coding-Agent Inference: Installation and Benchmark Guide

## Target deployment

-   **GPU:** Intel Meteor Lake integrated Arc graphics
-   **Memory:** 64 GB or more system RAM
-   **OS:** Ubuntu
-   **Workload:** Single-user custom coding agent using an
    OpenAI-compatible API
-   **Priority:** Low latency and best practical performance

## 1. Recommendation and choice explanation

### Recommended order

1.  **llama.cpp + SYCL --- first engine to implement**
2.  **OpenVINO GenAI --- mandatory comparison candidate**
3.  **llama.cpp CPU --- fallback and baseline**
4.  **vLLM XPU --- optional experiment after compatibility checks**
5.  **SGLang --- low priority for this machine**

### Why llama.cpp SYCL first?

Meteor Lake integrated Arc is an Intel GPU, not an NVIDIA CUDA device.
vLLM's most mature deployment path and many of its best-known
optimizations are CUDA-oriented. vLLM has an Intel XPU backend, but
support and performance must be verified for the exact integrated GPU
generation.

llama.cpp is the best first experiment because:

-   Its SYCL backend targets Intel GPUs and supports heterogeneous
    CPU/GPU execution.
-   GGUF quantization makes it practical to test different model sizes
    and precisions.
-   Layer offloading allows CPU-only, partial-GPU, and full-GPU
    comparisons.
-   `llama-server` provides an OpenAI-compatible HTTP API suitable for a
    custom agent.
-   It has relatively little serving infrastructure to configure for a
    single-user deployment.

### Why benchmark OpenVINO too?

OpenVINO is Intel's inference toolkit and provides a separate GPU
execution path. It supports model conversion and weight-compression
workflows. It may outperform llama.cpp for particular model
architectures and precision formats, but conversion, operator coverage,
GPU memory behavior, and tool-calling templates must be validated. Treat
it as a measured alternative, not an assumed winner.

### Why not start with vLLM or SGLang?

This is a single-user workload. Continuous batching and high-concurrency
scheduling are less valuable than:

-   prompt-processing speed,
-   time to first token,
-   generation speed,
-   reliable tool calls,
-   memory use and stability.

vLLM and SGLang become more attractive with multiple concurrent users or
a supported discrete accelerator with a mature backend. Check their
current official hardware support before trying them on Meteor Lake.

### Hardware qualification

Meteor Lake integrated graphics uses system memory. More RAM increases
room for model weights, KV cache, the OS, and development tools; it does
**not** turn the iGPU into a discrete GPU or increase its memory
bandwidth.

Meteor Lake configurations differ in GPU execution resources. Confirm
the exact processor and GPU capabilities. The llama.cpp SYCL
documentation has warned that low-execution-unit integrated GPUs may be
too slow for practical inference. Do not assume every product marketed
as Intel Arc has the same performance.

------------------------------------------------------------------------

## 2. System inventory and prerequisites

Install basic utilities:

``` bash
sudo apt update
sudo apt install -y \
  build-essential cmake git curl wget pkg-config \
  python3 python3-venv python3-pip \
  pciutils clinfo intel-gpu-tools \
  libcurl4-openssl-dev
```

Collect hardware and OS information:

``` bash
uname -a
lsb_release -a
lscpu
free -h
lspci -nn | grep -Ei 'vga|display|3d'
ls -l /dev/dri/
groups
```

Monitor GPU activity:

``` bash
sudo intel_gpu_top
```

If the account needs access to render devices:

``` bash
sudo usermod -aG render,video "$USER"
```

Log out and back in after changing group membership.

Save an inventory:

``` bash
mkdir -p "$HOME/llm-intel/system-info"

{
  date -Is
  uname -a
  lsb_release -a 2>&1
  lscpu
  free -h
  lspci -nn
  ls -l /dev/dri/
  groups
} > "$HOME/llm-intel/system-info/baseline.txt"
```

------------------------------------------------------------------------

## 3. Install Intel oneAPI and verify SYCL

Install the required Intel oneAPI components using Intel's current
official instructions:

<https://www.intel.com/content/www/us/en/developer/tools/oneapi/oneapi-toolkit-download.html>

Required components:

-   Intel DPC++/C++ compiler (`icpx`)
-   oneAPI SYCL runtime
-   Level Zero runtime and development support
-   Compatible Intel graphics driver

The oneAPI package layout and installer names can change. Use Intel's
current Ubuntu instructions rather than relying on an old
package-install command.

Load the environment:

``` bash
source /opt/intel/oneapi/setvars.sh
```

Verify compiler and device enumeration:

``` bash
command -v icpx
icpx --version
command -v sycl-ls
sycl-ls
```

The important checkpoint is that SYCL lists an Intel GPU through Level
Zero. The exact device label varies by driver and runtime version.

If no GPU appears:

1.  Check that the Intel graphics driver and Level Zero runtime are
    installed.
2.  Check `/dev/dri` permissions.
3.  Log out and back in after group changes.
4.  Reboot if the driver was just installed or upgraded.
5.  Re-run `sycl-ls` and `sudo intel_gpu_top`.

**Do not proceed until GPU enumeration works.** A build that silently
uses CPU execution is not evidence of GPU acceleration.

------------------------------------------------------------------------

## 4. Build llama.cpp with SYCL

Create `install-llama-sycl.sh`:

``` bash
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="${HOME}/llm-intel"
REPO="${ROOT}/llama.cpp"

mkdir -p "$ROOT"

if [[ ! -f /opt/intel/oneapi/setvars.sh ]]; then
    echo "ERROR: /opt/intel/oneapi/setvars.sh not found."
    echo "Install the required Intel oneAPI components first."
    exit 1
fi

# Load the oneAPI compiler and runtime environment.
# shellcheck disable=SC1091
source /opt/intel/oneapi/setvars.sh

for cmd in icpx sycl-ls cmake git; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: required command not found: $cmd"
        exit 1
    fi
done

echo "=== SYCL devices ==="
sycl-ls

if ! sycl-ls | grep -qi 'level_zero:gpu'; then
    echo "ERROR: no Level Zero GPU was enumerated by SYCL."
    exit 1
fi

if [[ -d "$REPO/.git" ]]; then
    git -C "$REPO" pull --ff-only
else
    git clone https://github.com/ggml-org/llama.cpp.git "$REPO"
fi

cd "$REPO"
git rev-parse HEAD | tee "$ROOT/llama-commit.txt"

cmake -B build \
    -DCMAKE_BUILD_TYPE=Release \
    -DGGML_SYCL=ON \
    -DLLAMA_BUILD_SERVER=ON \
    -DLLAMA_BUILD_TESTS=ON

cmake --build build --parallel "$(nproc)"

test -x build/bin/llama-server
test -x build/bin/llama-bench

echo "Build completed."
echo "Server: $REPO/build/bin/llama-server"
echo "Benchmark: $REPO/build/bin/llama-bench"
```

Run:

``` bash
chmod +x install-llama-sycl.sh
./install-llama-sycl.sh
```

If CMake cannot find the compiler or SYCL libraries, confirm
`setvars.sh` was sourced in the same shell and consult the current
llama.cpp SYCL instructions:

<https://github.com/ggml-org/llama.cpp/blob/master/docs/backend/SYCL.md>

Backend build options can evolve. If an option is rejected by the
current source, follow the current upstream instructions rather than
adding arbitrary compiler flags.

------------------------------------------------------------------------

## 5. Download the first coding model

### Baseline: Qwen2.5-Coder-7B-Instruct

Start with a dense 7B coding model. Q4_K_M GGUF is a practical first
quantization because it balances model quality and memory footprint.

Model information:

<https://huggingface.co/Qwen/Qwen2.5-Coder-7B-Instruct>

GGUF repository:

<https://huggingface.co/bartowski/Qwen2.5-Coder-7B-Instruct-GGUF>

Create a Python environment:

``` bash
python3 -m venv "$HOME/llm-intel/hf-venv"
source "$HOME/llm-intel/hf-venv/bin/activate"
pip install -U pip huggingface_hub
```

Download Q4_K_M:

``` bash
mkdir -p "$HOME/llm-intel/models"

hf download \
  bartowski/Qwen2.5-Coder-7B-Instruct-GGUF \
  Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf \
  --local-dir "$HOME/llm-intel/models"
```

Set the model path:

``` bash
export MODEL="$HOME/llm-intel/models/Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf"
ls -lh "$MODEL"
```

### Model choices

  -----------------------------------------------------------------------------
  Model                         Intended role           Why test it
  ----------------------------- ----------------------- -----------------------
  Qwen2.5-Coder-7B-Instruct     Main coding baseline    Dense coding-oriented
                                                        model; manageable first
                                                        experiment

  DeepSeek-R1-Distill-Qwen-7B   Reasoning comparison    Tests
                                                        reasoning-oriented
                                                        behavior on debugging
                                                        and multi-step tasks

  Llama 3.1 8B Instruct         General-purpose control Provides a general
                                                        instruction model for
                                                        comparison
  -----------------------------------------------------------------------------

Model links:

-   [Qwen2.5-Coder-7B-Instruct](https://huggingface.co/Qwen/Qwen2.5-Coder-7B-Instruct)
-   [DeepSeek-R1-Distill-Qwen-7B](https://huggingface.co/deepseek-ai/DeepSeek-R1-Distill-Qwen-7B)
-   [Llama 3.1 8B
    Instruct](https://huggingface.co/meta-llama/Llama-3.1-8B-Instruct)

Llama 3.1 access may require accepting Meta's Hugging Face license
terms.

Start with Q4_K_M. If memory use and output quality permit, compare
Q5_K_M. Change one variable at a time so the benchmark identifies what
caused a difference.

Avoid starting with large mixture-of-experts models just because their
active parameter count appears small. Total weight storage, memory
traffic, and runtime support still matter.

------------------------------------------------------------------------

## 6. Benchmark llama.cpp

Use the same model for all runs. Keep the machine otherwise idle and
monitor temperatures and GPU activity.

### CPU-only baseline

``` bash
source /opt/intel/oneapi/setvars.sh
cd "$HOME/llm-intel/llama.cpp"

./build/bin/llama-bench \
  -m "$MODEL" \
  -ngl 0 \
  -p 512,2048,8192 \
  -n 128 \
  -r 5 \
  -o json \
  > "$HOME/llm-intel/cpu.json"
```

### Full GPU offload

``` bash
./build/bin/llama-bench \
  -m "$MODEL" \
  -ngl 99 \
  -p 512,2048,8192 \
  -n 128 \
  -r 5 \
  -o json \
  > "$HOME/llm-intel/gpu.json"
```

### Partial GPU offload

Run separate tests for layer counts:

``` bash
for layers in 10 20 30 40; do
  ./build/bin/llama-bench \
    -m "$MODEL" \
    -ngl "$layers" \
    -p 512,2048 \
    -n 128 \
    -r 5 \
    -o json \
    > "$HOME/llm-intel/partial-${layers}.json"
done
```

Monitor GPU activity in another terminal:

``` bash
sudo intel_gpu_top
```

Record GPU compute utilization, CPU utilization, system RAM, GPU memory
where exposed, temperature, and throttling.

### Interpret results

  -----------------------------------------------------------------------
  Result                              Likely interpretation
  ----------------------------------- -----------------------------------
  GPU is faster for generation        Offloading improves token
                                      generation

  GPU is faster for prompt processing Offloading improves context
                                      ingestion

  Partial offload wins                CPU/GPU split is better than full
                                      offload

  CPU-only wins                       GPU launch, transfer, or
                                      memory-contention costs outweigh
                                      acceleration

  Long prompts degrade sharply        Context processing or memory
                                      bandwidth is a bottleneck

  GPU utilization remains low         Workload may be CPU-bound,
                                      transfer-bound, or using an
                                      unexpected backend
  -----------------------------------------------------------------------

Do not assume `-ngl 99` means every operation runs on the GPU. Inspect
startup logs to verify actual offloading.

------------------------------------------------------------------------

## 7. Benchmark OpenVINO GenAI

OpenVINO is the second engine to test because it is designed for Intel
hardware and offers a distinct GPU execution path.

Documentation:

-   [OpenVINO documentation](https://docs.openvino.ai/)
-   [OpenVINO GenAI
    repository](https://github.com/openvinotoolkit/openvino.genai)

### Install a separate Python environment

``` bash
python3 -m venv "$HOME/llm-intel/ov-venv"
source "$HOME/llm-intel/ov-venv/bin/activate"

pip install -U pip
pip install openvino-genai optimum-intel
```

Check devices:

``` bash
python - <<'PY'
import openvino as ov

core = ov.Core()
print("Available devices:")
for device in core.available_devices:
    print(device)
PY
```

The GPU device must be listed before attempting GPU inference.

### Convert a model to OpenVINO

Use the original Hugging Face model, not the GGUF file:

``` bash
optimum-cli export openvino \
  --model Qwen/Qwen2.5-Coder-7B-Instruct \
  --weight-format int4 \
  "$HOME/llm-intel/models/qwen-openvino"
```

Conversion options and supported model architectures vary by version.
Check current Optimum Intel and OpenVINO documentation if the export
command or model path changes.

### Basic GPU smoke test

Save as `ov-test.py`:

``` python
import time
import openvino_genai as ov

model_dir = "/home/YOUR_USER/llm-intel/models/qwen-openvino"

prompt = """
You are a senior software engineer.
Review this Python function, identify edge cases,
and provide a corrected implementation:

def divide(a, b):
    return a / b
"""

start = time.perf_counter()
pipe = ov.LLMPipeline(model_dir, "GPU")
load_seconds = time.perf_counter() - start

start = time.perf_counter()
result = pipe.generate(prompt, max_new_tokens=256)
generation_seconds = time.perf_counter() - start

print(result)
print(f"Load time: {load_seconds:.2f}s")
print(f"Generation time: {generation_seconds:.2f}s")
```

Replace `YOUR_USER` with the Linux username.

Run:

``` bash
source "$HOME/llm-intel/ov-venv/bin/activate"
python "$HOME/llm-intel/ov-test.py"
```

This is a smoke test. It measures total generation time, not accurate
streaming TTFT or per-token latency. Use a streaming benchmark for the
final comparison.

### Fair comparison caveat

GGUF Q4_K_M and OpenVINO INT4 are not necessarily identical quantization
schemes. Compare model quality and actual file sizes as well as speed.
If possible, use equivalent source weights and comparable quantization
settings.

------------------------------------------------------------------------

## 8. Start the llama.cpp API server

Once the model and backend work:

``` bash
source /opt/intel/oneapi/setvars.sh

export MODEL="$HOME/llm-intel/models/Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf"

"$HOME/llm-intel/llama.cpp/build/bin/llama-server" \
  --model "$MODEL" \
  --alias qwen-coder \
  --n-gpu-layers 99 \
  --ctx-size 8192 \
  --parallel 1 \
  --jinja \
  --host 127.0.0.1 \
  --port 8080
```

Initial API configuration:

  Setting          Value
  ---------------- ---------------------------------------------------
  Base URL         `http://127.0.0.1:8080/v1`
  Model name       `qwen-coder`
  Streaming        Supported
  Parallel slots   1
  API key          Not required by default
  Tool calling     Depends on model chat template and server version

### Test a normal completion

``` bash
curl http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "qwen-coder",
    "messages": [
      {
        "role": "user",
        "content": "Write a Go function that reverses a UTF-8 string."
      }
    ],
    "temperature": 0.1,
    "max_tokens": 256
  }'
```

### Test tool calling

``` bash
curl http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "qwen-coder",
    "messages": [
      {
        "role": "user",
        "content": "Calculate 12 * 13 using the calculator tool."
      }
    ],
    "tools": [
      {
        "type": "function",
        "function": {
          "name": "calculator",
          "description": "Calculate an arithmetic expression",
          "parameters": {
            "type": "object",
            "properties": {
              "expression": {"type": "string"}
            },
            "required": ["expression"]
          }
        }
      }
    ],
    "tool_choice": "auto"
  }'
```

The model should return a structured tool call. The custom agent must
validate and execute it, then send the tool result back to the model.
The inference server does not automatically execute application tools.

Do not expose this unauthenticated local endpoint to an untrusted
network. Keep it bound to localhost unless authentication and network
controls are added.

------------------------------------------------------------------------

## 9. Coding-agent benchmark plan

A tokens-per-second benchmark alone is insufficient. Coding agents use
repeated prompts, tool schemas, repository context, and multiple model
turns.

### Workloads

  Workload                  What it tests
  ------------------------- ---------------------------------------------
  Explain one function      Short prompt latency and code comprehension
  Generate a function       Output quality and generation speed
  Edit several files        Tool calling and multi-step execution
  Diagnose a failing test   Reasoning and debugging
  Analyze a repository      Long-context prompt processing

### Metrics

  Metric                            Importance
  --------------------------------- ------------
  Time to first token (TTFT)        Very high
  Prompt processing tokens/sec      Very high
  Generation tokens/sec             Very high
  End-to-end task completion time   Very high
  Tool-call correctness             Very high
  Successful task completion rate   Very high
  Peak system RAM                   High
  GPU utilization                   High
  Model load time                   Medium

### Procedure

1.  Use the same repository snapshot for each engine.
2.  Use the same system prompt and tool definitions.
3.  Use the same model revision and comparable precision.
4.  Test short and long repository contexts.
5.  Run each test at least three times.
6.  Separate cold-start and warm-model results.
7.  Record latency and task correctness.

For a single-user deployment, prioritize TTFT, prompt processing,
generation speed, and end-to-end task completion. Aggregate multi-user
throughput is not the primary objective.

------------------------------------------------------------------------

## 10. Automate the llama.cpp benchmark suite

Save as `benchmark.sh`:

``` bash
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$HOME/llm-intel"
BIN="$ROOT/llama.cpp/build/bin"
MODEL="${MODEL:-$ROOT/models/Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf}"
RESULTS="$ROOT/results"

mkdir -p "$RESULTS"

if [[ ! -f "$MODEL" ]]; then
    echo "Model not found: $MODEL"
    exit 1
fi

if [[ -f /opt/intel/oneapi/setvars.sh ]]; then
    # shellcheck disable=SC1091
    source /opt/intel/oneapi/setvars.sh
fi

echo "Model: $MODEL"
echo "Date: $(date -Is)"

run_test() {
    local name="$1"
    local layers="$2"

    echo "Running $name (GPU layers: $layers)"

    "$BIN/llama-bench" \
        -m "$MODEL" \
        -ngl "$layers" \
        -p 512,2048,8192 \
        -n 128 \
        -r 5 \
        -o json \
        > "$RESULTS/$name.json"
}

run_test cpu 0
run_test gpu 99

for layers in 10 20 30 40; do
    run_test "partial-${layers}" "$layers"
done

echo "Results saved in: $RESULTS"
```

Run:

``` bash
chmod +x "$HOME/llm-intel/benchmark.sh"
"$HOME/llm-intel/benchmark.sh"
```

This creates JSON results for llama.cpp. OpenVINO and the custom agent
need their own comparable test harnesses.

------------------------------------------------------------------------

## 11. Final architecture and decision matrix

``` text
Custom coding agent
    |
    | OpenAI-compatible API
    v
localhost:8080
    |
    v
llama-server
    |
    v
llama.cpp / GGUF
    |
    v
SYCL + Level Zero
    |
    v
Meteor Lake integrated Arc
    |
    v
Shared system RAM
```

OpenVINO GenAI is a separate alternative runtime to benchmark against
this architecture.

  -----------------------------------------------------------------------------
  Requirement             Choice                        Explanation
  ----------------------- ----------------------------- -----------------------
  First implementation    llama.cpp SYCL                Straightforward GPU/CPU
                                                        offloading and GGUF
                                                        support

  Intel-specific          OpenVINO GenAI                Native Intel inference
  challenger                                            stack and alternative
                                                        GPU execution path

  Fallback                llama.cpp CPU                 Useful if iGPU
                                                        acceleration is slower
                                                        or unstable

  Initial model           Qwen2.5-Coder-7B-Instruct     Manageable dense coding
                                                        baseline

  Reasoning comparison    DeepSeek-R1-Distill-Qwen-7B   Tests
                                                        reasoning-oriented
                                                        behavior

  API                     llama-server                  Simple local
                                                        OpenAI-compatible
                                                        interface

  Context baseline        8K                            Limits initial memory
                                                        and latency variables

  Concurrency             1                             Matches the single-user
                                                        workload
  -----------------------------------------------------------------------------

**Final selection rule:** do not choose based on vendor claims or
results from discrete Arc GPUs. Select the engine using measurements
from the actual Meteor Lake machine and real coding-agent tasks.

------------------------------------------------------------------------

## 12. References

-   [llama.cpp](https://github.com/ggml-org/llama.cpp)
-   [llama.cpp SYCL
    backend](https://github.com/ggml-org/llama.cpp/blob/master/docs/backend/SYCL.md)
-   [llama.cpp benchmark
    tool](https://github.com/ggml-org/llama.cpp/tree/master/tools/llama-bench)
-   [Intel oneAPI
    Toolkit](https://www.intel.com/content/www/us/en/developer/tools/oneapi/oneapi-toolkit-download.html)
-   [OpenVINO documentation](https://docs.openvino.ai/)
-   [OpenVINO GenAI](https://github.com/openvinotoolkit/openvino.genai)
-   [Qwen2.5-Coder-7B-Instruct](https://huggingface.co/Qwen/Qwen2.5-Coder-7B-Instruct)
-   [DeepSeek-R1-Distill-Qwen-7B](https://huggingface.co/deepseek-ai/DeepSeek-R1-Distill-Qwen-7B)
-   [Llama 3.1 8B
    Instruct](https://huggingface.co/meta-llama/Llama-3.1-8B-Instruct)
