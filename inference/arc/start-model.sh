#!/usr/bin/env bash
# Download and start one llama.cpp model from a local name or Hugging Face link.
set -Eeuo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

usage() {
    echo "Usage: $0 [--port PORT] <modelname-or-hf-link>" >&2
    exit 1
}

PORT=8080
REQUEST=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --port)
            [[ $# -ge 2 ]] || usage
            PORT="$2"
            shift 2
            ;;
        --port=*)
            PORT="${1#--port=}"
            shift
            ;;
        -h|--help)
            usage
            ;;
        --)
            shift
            break
            ;;
        -*)
            usage
            ;;
        *)
            [[ -z "$REQUEST" ]] || usage
            REQUEST="$1"
            shift
            ;;
    esac
done
[[ -n "$REQUEST" ]] || usage
[[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT >= 1 && PORT <= 65535 )) || die "invalid port: $PORT"

[[ -x "$HF_VENV/bin/hf" ]] || die "Hugging Face CLI missing. Run 04-install-openvino-hf.sh first."
[[ -x "$REPO/build/bin/llama-server" ]] || die "llama-server missing. Run 03-compile-llama-sycl.sh first."
mkdir -p "$MODELS" "$HF_HOME"

hf_python() {
    "$HF_VENV/bin/python" "$@"
}

parse_hf_request() {
    local raw="$1"
    HF_REPO=""
    HF_FILE=""
    raw="${raw%%\?*}"
    raw="${raw%/}"
    if [[ "$raw" =~ ^https?://(huggingface\.co|hf\.co)/([^/]+)/([^/]+)(/blob/[^/]+/(.+))?$ ]]; then
        HF_REPO="${BASH_REMATCH[2]}/${BASH_REMATCH[3]}"
        HF_FILE="${BASH_REMATCH[5]:-}"
        return 0
    fi
    if [[ "$raw" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
        HF_REPO="$raw"
        return 0
    fi
    return 1
}

find_local_models() {
    local needle="$1"
    local path
    LOCAL_MATCHES=()
    if [[ -f "$needle" && "$needle" == *.gguf ]]; then
        LOCAL_MATCHES+=("$needle")
        return 0
    fi
    if [[ -f "$MODELS/$needle" ]]; then
        LOCAL_MATCHES+=("$MODELS/$needle")
        return 0
    fi
    if [[ -f "$MODELS/${needle}.gguf" ]]; then
        LOCAL_MATCHES+=("$MODELS/${needle}.gguf")
        return 0
    fi
    shopt -s nullglob
    for path in "$MODELS"/*"$needle"*.gguf; do
        LOCAL_MATCHES+=("$path")
    done
    shopt -u nullglob
}

list_gguf_options() {
    local repo="$1"
    hf_python - "$repo" <<'PY'
import sys
from huggingface_hub import HfApi

repo = sys.argv[1]
info = HfApi().model_info(repo, files_metadata=True)
groups = {}
for sibling in info.siblings:
    name = sibling.rfilename
    lower = name.lower()
    if not lower.endswith(".gguf") or "mmproj" in lower or "/" in name:
        continue
    size = sibling.size or 0
    label = name[:-5]
    is_shard = False
    parts = label.rsplit("-", 3)
    if len(parts) == 4 and parts[1].isdigit() and parts[2] == "of" and parts[3].isdigit():
        label = parts[0]
        is_shard = True
    entry = groups.setdefault(label, {"full": None, "shards": []})
    if is_shard:
        entry["shards"].append((name, size))
    else:
        entry["full"] = (name, size)

if not groups:
    raise SystemExit(0)

for label in sorted(groups):
    full = groups[label]["full"]
    shards = sorted(groups[label]["shards"])
    if full is not None:
        files = [full[0]]
        size = full[1]
    else:
        files = [name for name, _ in shards]
        size = sum(item[1] for item in shards)
    print(f"{label}\t{size}\t{'|'.join(files)}")
PY
}

search_gguf_repos() {
    local query="$1"
    hf_python - "$query" <<'PY'
import sys
from huggingface_hub import HfApi

query = sys.argv[1]
seen = set()
for model in HfApi().list_models(search=f"{query} GGUF", limit=12):
    model_id = model.id
    if "gguf" not in model_id.lower() or model_id in seen:
        continue
    seen.add(model_id)
    print(model_id)
PY
}

bytes_to_gib() {
    awk -v b="$1" 'BEGIN { printf "%.1f", b / 1024 / 1024 / 1024 }'
}

quant_rank() {
    local label="${1^^}"
    case "$label" in
        *Q4_K_M*) echo 10 ;;
        *Q4_K_S*) echo 20 ;;
        *IQ4_XS*) echo 30 ;;
        *Q5_K_M*) echo 40 ;;
        *Q5_K_S*) echo 50 ;;
        *Q4_0*|*Q4_1*) echo 60 ;;
        *Q6_K*) echo 70 ;;
        *Q3_K_M*) echo 80 ;;
        *Q3_K_L*) echo 90 ;;
        *IQ3*) echo 100 ;;
        *Q8_0*) echo 110 ;;
        *Q2*) echo 120 ;;
        *F16*|*BF16*) echo 130 ;;
        *F32*) echo 140 ;;
        *) echo 150 ;;
    esac
}

choose_index() {
    local prompt="$1"
    local recommended="$2"
    local count="$3"
    local reply
    if [[ -t 0 ]]; then
        read -r -p "$prompt [$recommended, Enter accepts recommended]: " reply
    else
        echo "$prompt [$recommended, Enter accepts recommended]: $recommended" >&2
        reply=""
    fi
    reply="${reply//$'\r'/}"
    reply="${reply#"${reply%%[![:space:]]*}"}"
    reply="${reply%"${reply##*[![:space:]]}"}"
    [[ -n "$reply" ]] || reply="$recommended"
    [[ "$reply" =~ ^[0-9]+$ ]] || die "choice must be a number"
    (( reply >= 1 && reply <= count )) || die "choice out of range: $reply"
    CHOICE_INDEX="$reply"
}

recommend_option() {
    local budget_bytes="$1"
    shift
    local best_fit="" best_fit_rank=999
    local best_any="" best_any_rank=999
    local i=1
    local label size rank
    for row in "$@"; do
        IFS=$'\t' read -r label size _ <<<"$row"
        rank="$(quant_rank "$label")"
        if (( rank < best_any_rank )); then
            best_any_rank="$rank"
            best_any="$i"
        fi
        if (( size <= budget_bytes && rank < best_fit_rank )); then
            best_fit_rank="$rank"
            best_fit="$i"
        fi
        i=$((i + 1))
    done
    RECOMMENDED_INDEX="${best_fit:-$best_any}"
}

print_pc_hint() {
    local avail_gib total_gib
    total_gib="$(awk '/MemTotal/ { printf "%.0f", $2 / 1024 / 1024 }' /proc/meminfo)"
    avail_gib="$(awk '/MemAvailable/ { printf "%.0f", $2 / 1024 / 1024 }' /proc/meminfo)"
    echo "This PC: Intel Arc iGPU with shared system RAM, ${total_gib} GiB total, ${avail_gib} GiB available."
    echo "Best fit: Q4_K_M when it fits. It keeps enough RAM for the OS and an 8K context. Q5_K_M is fine for small models that still leave about 10 GiB free."
}

select_gguf_from_repo() {
    local repo="$1"
    local requested_file="${2:-}"
    local rows=()
    local row label size files
    local i recommended budget_bytes avail_kb

    mapfile -t rows < <(list_gguf_options "$repo")
    ((${#rows[@]})) || return 1

    if [[ -n "$requested_file" ]]; then
        for row in "${rows[@]}"; do
            IFS=$'\t' read -r label size files <<<"$row"
            if [[ "$files" == "$requested_file" || "$files" == *"$requested_file"* ]]; then
                SELECTED_REPO="$repo"
                SELECTED_FILES="$files"
                SELECTED_LABEL="$label"
                return 0
            fi
        done
        die "GGUF file not found in $repo: $requested_file"
    fi

    if ((${#rows[@]} == 1)); then
        IFS=$'\t' read -r label size files <<<"${rows[0]}"
        SELECTED_REPO="$repo"
        SELECTED_FILES="$files"
        SELECTED_LABEL="$label"
        return 0
    fi

    avail_kb="$(awk '/MemAvailable/ { print int($2) }' /proc/meminfo)"
    budget_bytes=$(( (avail_kb - 10 * 1024 * 1024) * 1024 ))
    (( budget_bytes > 0 )) || budget_bytes=$(( avail_kb * 1024 / 2 ))

    echo "Several GGUF options in $repo:"
    print_pc_hint
    recommend_option "$budget_bytes" "${rows[@]}"
    recommended="$RECOMMENDED_INDEX"
    i=1
    for row in "${rows[@]}"; do
        IFS=$'\t' read -r label size files <<<"$row"
        mark=""
        (( i == recommended )) && mark="  recommended for this PC"
        printf '  %2d) %-40s %6s GiB%s\n' "$i" "$label" "$(bytes_to_gib "$size")" "$mark"
        i=$((i + 1))
    done
    choose_index "Choose a model option" "$recommended" "${#rows[@]}"
    IFS=$'\t' read -r label size files <<<"${rows[$((CHOICE_INDEX - 1))]}"
    SELECTED_REPO="$repo"
    SELECTED_FILES="$files"
    SELECTED_LABEL="$label"
}

select_repo_then_gguf() {
    local query="$1"
    local repos=()
    local repo i recommended=1
    mapfile -t repos < <(search_gguf_repos "$query")
    ((${#repos[@]})) || die "no GGUF repository found for: $query"

    if ((${#repos[@]} > 1)); then
        recommended=1
        i=1
        for repo in "${repos[@]}"; do
            if [[ "$repo" == */"${query##*/}-GGUF" ]]; then
                recommended="$i"
                break
            fi
            i=$((i + 1))
        done
        if (( recommended == 1 )) && [[ "${repos[0]}" != */"${query##*/}-GGUF" ]]; then
            i=1
            for repo in "${repos[@]}"; do
                if [[ "$repo" == bartowski/* ]]; then
                    recommended="$i"
                    break
                fi
                i=$((i + 1))
            done
        fi

        echo "Several GGUF repositories match $query:"
        print_pc_hint
        i=1
        for repo in "${repos[@]}"; do
            mark=""
            if (( i == recommended )); then
                if [[ "$repo" == */"${query##*/}-GGUF" ]]; then
                    mark="  recommended: official GGUF repo"
                else
                    mark="  recommended for this PC"
                fi
            fi
            printf '  %2d) %s%s\n' "$i" "$repo" "$mark"
            i=$((i + 1))
        done
        choose_index "Choose a GGUF repository" "$recommended" "${#repos[@]}"
        repo="${repos[$((CHOICE_INDEX - 1))]}"
    else
        repo="${repos[0]}"
        echo "Using GGUF repository: $repo"
    fi
    select_gguf_from_repo "$repo" || die "no GGUF files found in $repo"
}

download_selected() {
    local file
    local missing=()
    IFS='|' read -r -a files <<<"$SELECTED_FILES"
    for file in "${files[@]}"; do
        [[ -f "$MODELS/$file" ]] || missing+=("$file")
    done
    if ((${#missing[@]})); then
        echo "=== download ${SELECTED_LABEL} ==="
        # shellcheck disable=SC1091
        source "$HF_VENV/bin/activate"
        hf download "$SELECTED_REPO" "${missing[@]}" --local-dir "$MODELS"
        deactivate
    else
        echo "Already downloaded: ${SELECTED_LABEL}"
    fi
    MODEL_PATH="$MODELS/${files[0]}"
    [[ -f "$MODEL_PATH" ]] || die "model file missing after download: $MODEL_PATH"
}

start_server() {
    local model_path="$1"
    local alias
    alias="$(basename "$model_path" .gguf)"
    if ss -ltn sport = :"$PORT" | grep -q ":$PORT"; then
        die "port $PORT is already in use. Stop the current server, then retry."
    fi
    load_oneapi
    require_sycl_gpu
    echo "Starting $alias"
    echo "OpenAI-compatible API: http://127.0.0.1:${PORT}/v1"
    exec "$REPO/build/bin/llama-server" \
        --model "$model_path" \
        --alias "$alias" \
        --n-gpu-layers 99 \
        --ctx-size 8192 \
        --parallel 1 \
        --jinja \
        --host 127.0.0.1 \
        --port "$PORT"
}

SELECTED_REPO=""
SELECTED_FILES=""
SELECTED_LABEL=""
MODEL_PATH=""

if parse_hf_request "$REQUEST"; then
    if ! select_gguf_from_repo "$HF_REPO" "$HF_FILE"; then
        echo "$HF_REPO has no GGUF files for llama.cpp."
        select_repo_then_gguf "${HF_REPO##*/}"
    fi
    download_selected
    start_server "$MODEL_PATH"
fi

find_local_models "$REQUEST"
if ((${#LOCAL_MATCHES[@]} == 1)); then
    start_server "${LOCAL_MATCHES[0]}"
fi
if ((${#LOCAL_MATCHES[@]} > 1)); then
    echo "Several local models match $REQUEST:"
    print_pc_hint
    i=1
    for path in "${LOCAL_MATCHES[@]}"; do
        printf '  %2d) %s\n' "$i" "$(basename "$path")"
        i=$((i + 1))
    done
    choose_index "Choose a local model" 1 "${#LOCAL_MATCHES[@]}"
    start_server "${LOCAL_MATCHES[$((CHOICE_INDEX - 1))]}"
fi

select_repo_then_gguf "$REQUEST"
download_selected
start_server "$MODEL_PATH"
