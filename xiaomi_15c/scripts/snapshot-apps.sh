#!/usr/bin/env bash
# Write current device package lists into lists/ (refresh after a setup run).
set -euo pipefail
# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

need_adb
adb_sh devices | grep -q $'\tdevice$' || {
  echo "FAIL: no device" >&2
  exit 1
}

ts="$(date -u +%Y%m%dT%H%M%SZ)"
out_all="$LISTS/packages-all.txt"
out_3p="$LISTS/packages-third-party.txt"
out_dis="$LISTS/packages-disabled.txt"
meta="$LISTS/snapshot-meta.txt"

adb_sh shell pm list packages --user 0 | sed 's/package://' | tr -d '\r' | sort >"$out_all"
adb_sh shell pm list packages -3 --user 0 | sed 's/package://' | tr -d '\r' | sort >"$out_3p"
adb_sh shell pm list packages -d --user 0 | sed 's/package://' | tr -d '\r' | sort >"$out_dis"

{
  echo "utc=$ts"
  echo "model=$(adb_sh shell getprop ro.product.model | tr -d '\r')"
  echo "device=$(adb_sh shell getprop ro.product.device | tr -d '\r')"
  echo "name=$(adb_sh shell getprop ro.product.name | tr -d '\r')"
  echo "incremental=$(adb_sh shell getprop ro.build.version.incremental | tr -d '\r')"
  echo "fingerprint=$(adb_sh shell getprop ro.build.fingerprint | tr -d '\r')"
  echo "all=$(wc -l <"$out_all")"
  echo "third=$(wc -l <"$out_3p")"
  echo "disabled=$(wc -l <"$out_dis")"
} >"$meta"

echo "wrote $out_all $out_3p $out_dis $meta"
cat "$meta"
result "snapshot OK"
