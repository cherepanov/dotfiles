#!/usr/bin/env bash
# Assert host has tools needed for Redmi 15C post-flash setup.
set -euo pipefail
# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

fail=0
warn=0

ok() { echo "OK   $1"; }
bad() { echo "FAIL $1"; fail=1; }
maybe() { echo "WARN $1"; warn=1; }

echo "== host tools =="

if ADB_BIN="$(find_adb)"; then
  ok "adb: $ADB_BIN ($("$ADB_BIN" version 2>/dev/null | head -1))"
  ADB="$ADB_BIN"
else
  bad "adb missing — sudo apt install adb  OR install Android platform-tools"
fi

if command -v fastboot >/dev/null 2>&1; then
  ok "fastboot: $(command -v fastboot)"
else
  maybe "fastboot missing (only needed for unlock/flash, not debloat)"
fi

for c in curl sha256sum; do
  if command -v "$c" >/dev/null 2>&1; then
    ok "$c"
  else
    bad "$c missing"
  fi
done

if command -v aapt >/dev/null 2>&1 || [[ -x "${HOME}/Android/Sdk/build-tools/35.0.0/aapt" ]]; then
  ok "aapt (optional, for labeling APKs)"
else
  maybe "aapt not found (optional)"
fi

# udev / plugdev hint
if [[ -e /dev/bus/usb ]]; then
  ok "usb subsystem present"
else
  maybe "/dev/bus/usb missing?"
fi

echo
if [[ "$fail" -ne 0 ]]; then
  result "host NOT ready"
  exit 1
fi
if [[ "$warn" -ne 0 ]]; then
  result "host looks ready (with warnings)"
  exit 0
fi
result "host looks ready"
