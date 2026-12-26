# inference/arc

Local LLM inference on an Intel Arc iGPU (Meteor Lake) under Ubuntu: llama.cpp with SYCL, plus OpenVINO GenAI.

Models, builds, and Python venvs live in `~/llm-intel` (override with `ROOT`), not in this repo.

## Setup

Run from a terminal, since it asks for the sudo password:

```bash
~/dotfiles/inference/arc/run-all.sh
```

| Script | What it does |
|--------|--------------|
| `01-install-packages.sh` | apt packages, Intel GPU runtime, oneAPI; moves stale IGC libraries out of `/usr/local/lib` |
| `02-setup-os.sh` | `render`/`video` groups, hardware inventory, SYCL check |
| `03-compile-llama-sycl.sh` | clones or updates llama.cpp and builds it with SYCL |
| `04-install-openvino-hf.sh` | Hugging Face CLI and OpenVINO venvs |
| `05-download-and-test-models.sh` | downloads Qwen2.5-Coder-7B and runs GPU smoke tests |
| `common.sh` | shared paths and checks, sourced by the others |

## Start a model

```bash
~/dotfiles/inference/arc/start-model.sh [--port PORT] <modelname-or-hf-link>
```

Downloads the GGUF if needed and serves an OpenAI-compatible API at `http://127.0.0.1:8080/v1`. When there are several options, Enter accepts the recommended one.

## Docs

- `intel_arc_coding_agent_inference_guide.md`: the guide these scripts follow
- `unexpected-findings.md`: problems hit during the first setup (2026-12-25) and their fixes

`logs/` is local output and is not committed.
