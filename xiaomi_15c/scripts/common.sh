#!/usr/bin/env bash
# Shared helpers for xiaomi_15c scripts.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LISTS="$ROOT/lists"
APK_DIR="$ROOT/apk"
CACHE="$ROOT/.cache"

DEVICE_MODEL_EXPECT="25078RA3EY"
DEVICE_CODENAME_EXPECT="dew"

find_adb() {
  if command -v adb >/dev/null 2>&1; then
    command -v adb
    return
  fi
  for p in \
    "${HOME}/Android/Sdk/platform-tools/adb" \
    /usr/lib/android-sdk/platform-tools/adb \
    /usr/bin/adb; do
    if [[ -x "$p" ]]; then
      echo "$p"
      return
    fi
  done
  return 1
}

ADB="$(find_adb 2>/dev/null || true)"

need_adb() {
  if [[ -z "${ADB:-}" ]]; then
    echo "FAIL: adb not found (install android-sdk platform-tools)" >&2
    exit 1
  fi
}

adb_sh() {
  need_adb
  "$ADB" "$@"
}

pkg_lines() {
  # strip comments/blank from a list file → package names
  local f="$1"
  [[ -f "$f" ]] || { echo "FAIL: missing $f" >&2; exit 1; }
  awk '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ { next }
    { print $1 }
  ' "$f"
}

result() {
  echo "RESULT: $*"
}
