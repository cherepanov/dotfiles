#!/usr/bin/env bash
# Remove / disable packages from lists. Skips anything in keep.txt.
# Usage: debloat.sh [--dry-run]
set -euo pipefail
# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

DRY=0
[[ "${1:-}" == "--dry-run" ]] && DRY=1

need_adb
adb_sh devices | grep -q $'\tdevice$' || {
  echo "FAIL: no device" >&2
  exit 1
}

declare -A KEEP=()
while read -r p; do
  [[ -n "$p" ]] && KEEP["$p"]=1
done < <(pkg_lines "$LISTS/keep.txt")

uninstall_one() {
  local pkg="$1"
  if [[ -n "${KEEP[$pkg]:-}" ]]; then
    echo "SKIP $pkg (keep.txt)"
    return
  fi
  if [[ "$DRY" -eq 1 ]]; then
    echo "DRY  uninstall $pkg"
    return
  fi
  if ! adb_sh shell pm path --user 0 "$pkg" >/dev/null 2>&1; then
    echo "GONE $pkg (already absent)"
    return
  fi
  local out
  out="$(adb_sh shell pm uninstall -k --user 0 "$pkg" 2>&1 | tr -d '\r')"
  if [[ "$out" == "Success" ]]; then
    echo "OK   uninstall $pkg"
  else
    echo "FAIL uninstall $pkg → $out"
    return 1
  fi
}

disable_one() {
  local pkg="$1"
  if [[ -n "${KEEP[$pkg]:-}" ]]; then
    echo "SKIP $pkg (keep.txt)"
    return
  fi
  if [[ "$DRY" -eq 1 ]]; then
    echo "DRY  disable $pkg"
    return
  fi
  if ! adb_sh shell pm path --user 0 "$pkg" >/dev/null 2>&1 \
    && ! adb_sh shell pm list packages -u --user 0 2>/dev/null | grep -q "package:$pkg"; then
    # try uninstall path first already gone
    if adb_sh shell pm list packages -d --user 0 "$pkg" 2>/dev/null | grep -q .; then
      echo "OK   $pkg already disabled"
      return
    fi
  fi
  local out
  out="$(adb_sh shell pm uninstall -k --user 0 "$pkg" 2>&1 | tr -d '\r' || true)"
  if [[ "$out" == "Success" ]]; then
    echo "OK   uninstall $pkg"
    return
  fi
  out="$(adb_sh shell pm disable-user --user 0 "$pkg" 2>&1 | tr -d '\r')"
  echo "OK   disable $pkg → $out"
}

echo "== debloat uninstall =="
fail=0
while read -r pkg; do
  uninstall_one "$pkg" || {
    echo "INFO fallback disable $pkg"
    disable_one "$pkg" || fail=1
  }
done < <(pkg_lines "$LISTS/debloat.txt")

echo "== disable list =="
while read -r pkg; do
  disable_one "$pkg" || fail=1
done < <(pkg_lines "$LISTS/disable.txt")

if [[ "$fail" -ne 0 ]]; then
  result "debloat finished with errors"
  exit 1
fi
result "debloat OK"
