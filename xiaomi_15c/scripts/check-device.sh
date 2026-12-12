#!/usr/bin/env bash
# Assert phone is on ADB and matches Redmi 15C (dew). Optional: verify desired apps.
set -euo pipefail
# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_adb

echo "== adb devices =="
adb_sh devices -l

serial="$(adb_sh devices | awk '/\tdevice$/{print $1; exit}')"
if [[ -z "$serial" ]]; then
  echo "FAIL: no authorized device (enable USB debugging, accept RSA prompt)" >&2
  result "device NOT ready"
  exit 1
fi

model="$(adb_sh shell getprop ro.product.model | tr -d '\r')"
device="$(adb_sh shell getprop ro.product.device | tr -d '\r')"
name="$(adb_sh shell getprop ro.product.name | tr -d '\r')"
fp="$(adb_sh shell getprop ro.build.fingerprint | tr -d '\r')"
inc="$(adb_sh shell getprop ro.build.version.incremental | tr -d '\r')"
usb="$(adb_sh shell getprop sys.usb.config | tr -d '\r')"

echo "== identity =="
echo "serial=$serial"
echo "model=$model device=$device name=$name"
echo "build=$inc"
echo "fingerprint=$fp"
echo "usb=$usb"

fail=0
if [[ "$model" != "$DEVICE_MODEL_EXPECT" ]]; then
  echo "FAIL: expected model $DEVICE_MODEL_EXPECT, got $model" >&2
  fail=1
fi
if [[ "$device" != "$DEVICE_CODENAME_EXPECT" ]]; then
  echo "FAIL: expected device $DEVICE_CODENAME_EXPECT, got $device" >&2
  fail=1
fi

if [[ "${1:-}" == "--desired" ]]; then
  echo "== desired user apps =="
  missing=0
  while read -r pkg; do
    [[ -z "$pkg" ]] && continue
    if adb_sh shell pm path --user 0 "$pkg" >/dev/null 2>&1; then
      echo "OK   $pkg"
    else
      # disabled still "installed"
      if adb_sh shell pm list packages -d --user 0 "$pkg" 2>/dev/null | grep -q .; then
        echo "OK   $pkg (disabled)"
      else
        echo "MISS $pkg"
        missing=1
      fi
    fi
  done < <(pkg_lines "$LISTS/desired-user-apps.txt")
  if [[ "$missing" -ne 0 ]]; then
    fail=1
  fi
fi

if [[ "$fail" -ne 0 ]]; then
  result "device NOT ready"
  exit 1
fi
result "device looks ready"
