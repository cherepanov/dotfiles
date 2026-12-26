# Unexpected findings during Intel Arc inference setup

Date: 2026-12-25
Machine: `wh2`, Core Ultra 9 185H, Intel Arc Graphics `8086:7d55`
Guide: `intel_arc_coding_agent_inference_guide.md`
Runtime tree: `/home/ac/llm-intel`

Setup finished with GPU smoke tests passing. The items below are the places where this PC, the current OS, or the current packages diverged from the guide or from a clean install.

## Resulting working state

- llama.cpp commit `5090ef2882aa8c665218b633b840ef48afd186c0`, SYCL + Level Zero + oneDNN + F16
- GGUF: `/home/ac/llm-intel/models/Qwen2.5-Coder-7B-Instruct-Q4_K_M.gguf`
- llama.cpp SYCL `llama-bench -ngl 99`: pp128 `167.02 t/s`, tg32 `14.50 t/s`
- llama.cpp completion ran on the Arc GPU and generated code
- OpenVINO IR: `/home/ac/llm-intel/models/qwen-openvino` (INT4, 4.2 GB)
- OpenVINO GPU smoke: load `21.31s`, 64-token generate `4.28s`
- Logs: `logs/*.log`
- Smoke outputs: `/home/ac/llm-intel/results/`

Stale IGC libraries are still in `/usr/local/lib`. Until they are removed with sudo, GPU programs need:

```bash
source /opt/intel/oneapi/setvars.sh --force
export LD_LIBRARY_PATH=/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
```

The setup scripts apply that library path automatically.

## Hardware and OS differences from the guide

- The guide targets Ubuntu in general. This machine is Ubuntu 26.10 (`stonking`) on kernel `7.4.0-070400-generic`.
- The kernel GPU driver is `xe`. The guide's `intel_gpu_top` command reports: `Detected Xe device which is not supported by intel_gpu_top. Please use 'gputop' tool instead.`
- `intel_gpu_top` and `gputop` on this PATH are local copies in `~/.local/bin`, even though `intel-gpu-tools` is installed.
- `gputop` runs without sudo here and shows DRM minor 1 / 128, GT0 up to 2350 MHz.
- Installed RAM reports as `60Gi`, while the guide's target is 64 GB or more.
- `lspci` names the iGPU `Meteor Lake-P [Intel Arc Graphics] [8086:7d55]`. SYCL reports 128 compute units and about 61077M global memory because this is shared system RAM.
- An Intel NPU is present (`00:0b.0`, `8086:7d1d`). The current setup path does not use it.
- PCI IDs on this 185H also include several `Core Ultra 200` labels. That is how this firmware/kernel enumerates the chip.

## Privileges, groups, and device access

- This agent session cannot use sudo: `sudo -n true` fails with `interactive authentication is required`. Interactive `sudo -v` / `pkexec` hang when there is no TTY password prompt.
- Because of that, `01-install-packages.sh` skipped apt, and `02-setup-os.sh` skipped `usermod -aG render,video`.
- The user is in `render` and is not in `video`.
- `/dev/dri/renderD128` is `root:render` and `/dev/dri/card1` is `root:video`, and both have an ACL granting `user:ac:rw-`. GPU compute worked through that ACL.
- `sudo dmidecode` / `lshw` memory inventory from the earlier machine check also needed a password, so DIMM details were not collected.

## Package and toolchain surprises

- apt package `cmake` is missing. `cmake` on PATH is the pip wrapper at `~/.local/bin/cmake`.
- apt package `ninja-build` is missing. The llama.cpp build used `make`.
- apt package `libcurl4-openssl-dev` is missing. `libcurl4-gnutls-dev` is installed, and llama.cpp linked with OpenSSL support anyway.
- `gcc-16` is installed, `libstdc++-16-dev` is missing, and `/usr/include/c++` only has `15`. Default `gcc` is Ubuntu 15.3.0.
- `icpx` warns that a future compiler will prefer `/usr/lib/gcc/x86_64-linux-gnu/15` over `.../16` because 16 has no libstdc++ headers.
- A default `icpx` C++ compile failed until `--gcc-install-dir=/usr/lib/gcc/x86_64-linux-gnu/15` was added. The scripts detect and pass that flag.
- System Python is 3.14.8. The Hugging Face and OpenVINO venvs are both 3.14.
- `ccache` is not installed. CMake warned about that and continued.

## oneAPI environment

- Compiler is oneAPI DPC++/C++ 2026.3.0 (`2026.3.0.20261206`).
- oneDNN is 2026.1, MKL is 2026.3, and older pieces remain installed, including oneAPI base toolkit 2025.3, CMake/TBB 2023.3, and DPCT 2025.3.
- The current shell already has oneAPI variables, and `PKG_CONFIG_PATH` / `DIAGUTIL_PATH` / `MANPATH` contain many duplicated oneAPI entries from repeated `setvars.sh` sourcing.
- `source /opt/intel/oneapi/setvars.sh` returns exit code 3 in that already-initialized environment. `source ... --force` returns 0. The scripts use `--force`.
- `sycl-ls | grep -q level_zero:gpu` failed under `pipefail` because `grep -q` closed the pipe early. The scripts now capture `sycl-ls` output, then grep it.
- After the IGC library-path workaround, `sycl-ls` OpenCL order changed from CPU-then-GPU to GPU-then-CPU. Level Zero still enumerates `Intel(R) Arc(TM) Graphics`.

## Stale Intel GPU compiler in `/usr/local/lib`

This was the blocker for llama.cpp GPU inference.

- Distro/PPA IGC: `/usr/lib/x86_64-linux-gnu/libigc.so.2` -> `libigc.so.2.43.10+0` from `libigc2 2.43.10-1~26.04`
- Compute runtime packages: `intel-opencl-icd` and `libze-intel-gpu1` `26.44.40734.11-1~26.04~ppa1`
- Leftover packages `intel-igc-core-2` and `intel-igc-opencl-2` version `2.30.1` installed files under `/usr/local/lib`:
  - `libigc.so.2` -> `libigc.so.2.30.1+1771512351` (dated 2026-02-19)
  - `libigdfcl.so.2` -> `libigdfcl.so.2.30.1+1771512351`
  - `libopencl-clang2.so.16`
  - `libiga64.so.2`
- `/usr/local/lib` is searched before `/usr/lib`, so SYCL JIT loaded IGC 2.30.1.
- Symptom: `llama-bench -ngl 99` aborted with SIGABRT. The SYCL kernel build failed with `The program was built for 1 devices` and an empty IGC build log. A trivial SYCL program failed the same way.
- Workarounds that did not fix it: disabling SYCL V2, forcing the OpenCL selector, clearing the SYCL cache.
- Workaround that did fix it: prepend `/usr/lib/x86_64-linux-gnu` to `LD_LIBRARY_PATH`. The trivial JIT then printed `Intel(R) Arc(TM) Graphics` and `result=42`, and llama.cpp GPU inference ran.
- The leftover `/usr/local` libraries were left in place because this session has no sudo. `01-install-packages.sh` will move them aside if sudo is available later.

## llama.cpp build and runtime

- CMake warned: `Detection of IntelSYCL failed. The package might be broken or incompatible.` The build still found SYCL through `icpx` and completed.
- CMake also reported `Could NOT find mkl_sycl_distributed_dft`. That optional MKL component was unused.
- Build log: `logs/03-compile-llama-sycl.log` (local, not committed)
- First failed `05` run hid the llama-bench log because stdout was redirected and the script aborted before `cat`. `05-download-and-test-models.sh` now prints the bench log on failure.
- Loading the Qwen GGUF warns: `control-looking token: 128247 '</s>' was not control-type; this is probably a bug in the model. its type will be overridden`
- `llama-completion` defaulted to `n_ctx = 32768` and `n_threads = 6` on a 22-thread CPU.
- `llama-bench` prompt processing was about 167 t/s, while the short `llama-completion` prompt eval reported about 3.7 t/s on 9 tokens. The completion path is a poor proxy for prefill throughput.
- The 48-token completion smoke test stops mid-function, which is expected for that token cap. Output is in `/home/ac/llm-intel/results/llama-sycl-completion.txt`.

## Hugging Face and OpenVINO Python environment

- Unauthenticated Hugging Face Hub downloads. Both GGUF and OpenVINO export printed: `Please set a HF_TOKEN to enable higher rate limits and faster downloads.`
- The `hf` CLI also printed: `The hf-cli skill is not installed. Run hf skills add -g`.
- Default `~/.cache/huggingface/hub/.locks` and `~/.cache/huggingface/hub/blobs` are owned by `root:root` and are not writable by `ac`. OpenVINO export failed with:
  `PermissionError: [Errno 13] Permission denied: '/home/ac/.cache/huggingface/hub/.locks/models--Qwen--Qwen2.5-Coder-7B-Instruct'`
- The scripts now set `HF_HOME=/home/ac/llm-intel/hf-home`. That cache is about 15 GB after the FP16 Qwen download.
- Default PyPI `torch` pulled CUDA 13 / NVIDIA wheels onto this Intel-only machine. The venv was repaired to `torch 2.15.0+cpu`.
- An unpinned CPU torch install resolved to 2.16, which violated `optimum-intel` `torch<2.16`. `nncf` also needed `networkx<=3.6.1`. Current pins: `torch==2.15.0+cpu`, `torchvision==0.29.2`, `networkx==3.6.1`.
- `04-install-openvino-hf.sh` now installs CPU torch before `optimum-intel[openvino]` so a re-run does not download the CUDA stack first.
- Current OpenVINO venv is about 1.7 GB, `pip check` is clean, and no NVIDIA/CUDA/Triton packages remain.
- OpenVINO versions in use: `openvino` / `openvino-genai` / tokenizers `2026.5.1`, `optimum-intel 2.4.1`, `nncf 3.5.0`.
- OpenVINO sees `CPU` and `GPU`.
- INT4 export downloaded the original FP16 Hugging Face weights first (about 15 GB, roughly 14.5 minutes unauthenticated), then wrote a 4.2 GB IR.
- Export warnings observed and ignored:
  - `torch_dtype` is deprecated; use `dtype`
  - `loss_type=None` is unrecognized; default `ForCausalLMLoss`
  - several Torch `TracerWarning` messages during OpenVINO tracing
- NNCF INT4 report: 86% of layers `int4_asym` group size 128, 14% `int8_asym`, 0% float except one leftover layer.
- The 64-token OpenVINO GPU smoke test also stops mid-function. Output is in `/home/ac/llm-intel/results/openvino-gpu-smoke.txt`.

## Script behavior that exists because of the findings above

- Privileged steps skip when sudo is unavailable and the machine is already usable.
- Package install accepts the cmake/make/gnutls substitutes already present.
- `setvars.sh --force` is required.
- SYCL GPU detection does not use `sycl-ls | grep -q`.
- `icpx` gets `--gcc-install-dir` when the default compile fails.
- Runtime prefers system IGC over `/usr/local/lib` when the stale libraries are present.
- Hugging Face downloads go to `/home/ac/llm-intel/hf-home`.
- OpenVINO uses pinned CPU torch and `networkx==3.6.1`.

## Remaining privileged cleanup

These still need a sudo password in a real terminal:

```bash
sudo mv /usr/local/lib/libigc.so.2* /usr/local/lib/libigdfcl.so.2* \
        /usr/local/lib/libopencl-clang2.so* /usr/local/lib/libiga64.so.2* \
        /usr/local/lib/igc2 /usr/local/lib/igc-stale-backup-20261225/
sudo ldconfig
sudo usermod -aG render,video "$USER"
sudo chown -R "$USER:$USER" /home/ac/.cache/huggingface
sudo apt install -y cmake ninja-build libcurl4-openssl-dev libstdc++-16-dev
```

After the IGC move, new shells no longer need the `LD_LIBRARY_PATH` override.
