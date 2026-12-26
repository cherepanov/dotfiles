#!/usr/bin/env bash
# Install OS, Intel GPU, and oneAPI packages required by the inference guide.
set -Eeuo pipefail

# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_cmd apt-get
need_cmd dpkg

export DEBIAN_FRONTEND=noninteractive

BASE_PACKAGES=(
    build-essential
    cmake
    ninja-build
    git
    curl
    wget
    pkg-config
    ca-certificates
    gnupg
    python3
    python3-venv
    python3-pip
    pciutils
    clinfo
    intel-gpu-tools
    libssl-dev
    libze-dev
)

missing=()
for pkg in "${BASE_PACKAGES[@]}"; do
    pkg_installed "$pkg" || missing+=("$pkg")
done

if apt-cache show libcurl4-openssl-dev >/dev/null 2>&1; then
    pkg_installed libcurl4-openssl-dev || missing+=(libcurl4-openssl-dev)
elif ! pkg_installed libcurl4-gnutls-dev; then
    missing+=(libcurl4-gnutls-dev)
fi
if (pkg_installed gcc-16 || [[ -d /usr/lib/gcc/x86_64-linux-gnu/16 ]]) && ! pkg_installed libstdc++-16-dev; then
    missing+=(libstdc++-16-dev)
fi
if (pkg_installed gcc-15 || [[ -d /usr/lib/gcc/x86_64-linux-gnu/15 ]]) && ! pkg_installed libstdc++-15-dev; then
    missing+=(libstdc++-15-dev)
fi

GPU_PACKAGES=()
for pkg in intel-opencl-icd libze-intel-gpu1 libze1 intel-ocloc; do
    if apt-cache show "$pkg" >/dev/null 2>&1 && ! pkg_installed "$pkg"; then
        GPU_PACKAGES+=("$pkg")
        missing+=("$pkg")
    fi
done

ONEAPI_PACKAGES=()
if ! pkg_installed intel-oneapi-compiler-dpcpp-cpp; then
    ONEAPI_PACKAGES+=(intel-oneapi-compiler-dpcpp-cpp)
    missing+=(intel-oneapi-compiler-dpcpp-cpp)
fi
if apt-cache show intel-oneapi-dnnl-devel >/dev/null 2>&1 && ! pkg_installed intel-oneapi-dnnl-devel; then
    ONEAPI_PACKAGES+=(intel-oneapi-dnnl-devel)
    missing+=(intel-oneapi-dnnl-devel)
fi

stale_igc=0
for stale in /usr/local/lib/libigc.so.2 /usr/local/lib/libigdfcl.so.2 /usr/local/lib/libopencl-clang2.so.16 /usr/local/lib/libiga64.so.2 /usr/local/lib/igc2; do
    [[ -e "$stale" ]] && stale_igc=1
done

need_oneapi_repo=0
if [[ ! -f "$ONEAPI_SETVARS" ]] || ! apt-cache show intel-oneapi-compiler-dpcpp-cpp >/dev/null 2>&1; then
    need_oneapi_repo=1
fi

if ((${#missing[@]} == 0)) && ((stale_igc == 0)) && ((need_oneapi_repo == 0)) && [[ -f "$ONEAPI_SETVARS" ]]; then
    echo "Required packages are already present; skipping apt install."
    echo "Package install completed."
    echo "Next: ./02-setup-os.sh"
    exit 0
fi

require_sudo

if ((stale_igc)); then
    echo "=== move stale Intel GPU compiler libraries ==="
    backup="/usr/local/lib/igc-stale-backup-$(date +%Y%m%d)"
    sudo mkdir -p "$backup"
    sudo mv /usr/local/lib/libigc.so.2* /usr/local/lib/libigdfcl.so.2* /usr/local/lib/libopencl-clang2.so* /usr/local/lib/libiga64.so.2* "$backup"/
    if [[ -d /usr/local/lib/igc2 ]]; then
        sudo mv /usr/local/lib/igc2 "$backup"/
    fi
    sudo ldconfig
    echo "Moved stale /usr/local/lib Intel compiler libraries to $backup"
fi

if ((${#missing[@]} == 0)) && ((need_oneapi_repo == 0)) && [[ -f "$ONEAPI_SETVARS" ]]; then
    echo "Package install completed."
    echo "Next: ./02-setup-os.sh"
    exit 0
fi

echo "Missing packages: ${missing[*]:-none}"

echo "=== apt update ==="
sudo apt-get update

echo "=== base packages ==="
sudo apt-get install -y "${BASE_PACKAGES[@]}"

if apt-cache show libcurl4-openssl-dev >/dev/null 2>&1; then
    sudo apt-get install -y libcurl4-openssl-dev
else
    sudo apt-get install -y libcurl4-gnutls-dev
fi

if pkg_installed gcc-16 || [[ -d /usr/lib/gcc/x86_64-linux-gnu/16 ]]; then
    sudo apt-get install -y libstdc++-16-dev
fi
if pkg_installed gcc-15 || [[ -d /usr/lib/gcc/x86_64-linux-gnu/15 ]]; then
    sudo apt-get install -y libstdc++-15-dev
fi

if ((${#GPU_PACKAGES[@]})); then
    echo "=== Intel GPU compute runtime ==="
    sudo apt-get install -y "${GPU_PACKAGES[@]}"
fi

if ((need_oneapi_repo)); then
    echo "=== Intel oneAPI apt repository ==="
    sudo install -d -m 0755 /usr/share/keyrings
    wget -qO- https://apt.repos.intel.com/intel-gpg-keys/GPG-PUB-KEY-INTEL-SW-PRODUCTS.PUB \
        | gpg --dearmor \
        | sudo tee /usr/share/keyrings/oneapi-archive-keyring.gpg >/dev/null
    echo "deb [signed-by=/usr/share/keyrings/oneapi-archive-keyring.gpg] https://apt.repos.intel.com/oneapi all main" \
        | sudo tee /etc/apt/sources.list.d/oneAPI.list >/dev/null
    sudo apt-get update
fi

echo "=== oneAPI compiler and DNN library ==="
ONEAPI_INSTALL=(intel-oneapi-compiler-dpcpp-cpp)
if apt-cache show intel-oneapi-dnnl-devel >/dev/null 2>&1; then
    ONEAPI_INSTALL+=(intel-oneapi-dnnl-devel)
fi
sudo apt-get install -y "${ONEAPI_INSTALL[@]}"

[[ -f "$ONEAPI_SETVARS" ]] || die "oneAPI install finished but $ONEAPI_SETVARS is missing."

echo "Package install completed."
echo "Next: ./02-setup-os.sh"
