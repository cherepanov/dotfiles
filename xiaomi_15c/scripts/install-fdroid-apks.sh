#!/usr/bin/env bash
# Download (verify sha256) and adb-install F-Droid APKs from lists/fdroid-apks.tsv.
# On INSTALL_FAILED_USER_RESTRICTED: push to /sdcard/Download and exit 2.
# Usage: install-fdroid-apks.sh [--download-only]
set -euo pipefail
# shellcheck source=common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

DOWNLOAD_ONLY=0
[[ "${1:-}" == "--download-only" ]] && DOWNLOAD_ONLY=1

mkdir -p "$APK_DIR" "$CACHE"

need_curl() {
  command -v curl >/dev/null 2>&1 || {
    echo "FAIL: curl required" >&2
    exit 1
  }
  command -v sha256sum >/dev/null 2>&1 || {
    echo "FAIL: sha256sum required" >&2
    exit 1
  }
}

fetch_one() {
  local pkg="$1" vcode="$2" vname="$3" url="$4" sum="$5"
  local base dest got
  base="$(basename "$url")"
  dest="$APK_DIR/$base"
  if [[ -f "$dest" ]]; then
    got="$(sha256sum "$dest" | awk '{print $1}')"
    if [[ "$got" == "$sum" ]]; then
      echo "OK   cached $base" >&2
      printf '%s\n' "$dest"
      return
    fi
    echo "WARN checksum mismatch on cache, re-download $base" >&2
  fi
  echo "GET  $url" >&2
  curl -fsSL -o "$dest.partial" "$url"
  got="$(sha256sum "$dest.partial" | awk '{print $1}')"
  if [[ "$got" != "$sum" ]]; then
    rm -f "$dest.partial"
    echo "FAIL sha256 for $base: got $got want $sum" >&2
    exit 1
  fi
  mv "$dest.partial" "$dest"
  echo "OK   downloaded $base ($vname / $vcode) pkg=$pkg" >&2
  printf '%s\n' "$dest"
}

need_curl

pushed=0
installed=0
failed=0

while IFS=$'\t' read -r pkg vcode vname url sum; do
  [[ -z "${pkg:-}" || "$pkg" =~ ^# ]] && continue
  path="$(fetch_one "$pkg" "$vcode" "$vname" "$url" "$sum")"
  if [[ "$DOWNLOAD_ONLY" -eq 1 ]]; then
    continue
  fi
  need_adb
  if ! adb_sh devices | grep -q $'\tdevice$'; then
    echo "FAIL: no device for install" >&2
    exit 1
  fi
  if adb_sh shell pm path --user 0 "$pkg" >/dev/null 2>&1; then
    echo "OK   already installed $pkg"
    installed=$((installed + 1))
    continue
  fi
  set +e
  out="$(adb_sh install -r "$path" 2>&1)"
  rc=$?
  set -e
  out_flat="$(echo "$out" | tr -d '\r')"
  if echo "$out_flat" | grep -q 'Success'; then
    echo "OK   installed $pkg"
    installed=$((installed + 1))
  elif echo "$out_flat" | grep -qi 'USER_RESTRICTED\|Install canceled by user'; then
    dest_name="$(basename "$path")"
    adb_sh push "$path" "/sdcard/Download/$dest_name" >/dev/null
    echo "NEED Install via USB OR tap /sdcard/Download/$dest_name on phone ($pkg)"
    pushed=$((pushed + 1))
  else
    echo "FAIL install $pkg: $out_flat" >&2
    failed=$((failed + 1))
  fi
done < <(awk -F'\t' '
  /^[[:space:]]*#/ { next }
  /^[[:space:]]*$/ { next }
  NF >= 5 { print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 }
' "$LISTS/fdroid-apks.tsv")

echo "installed=$installed pushed=$pushed failed=$failed"
if [[ "$failed" -ne 0 ]]; then
  result "fdroid install FAILED"
  exit 1
fi
if [[ "$pushed" -ne 0 ]]; then
  result "fdroid APKs pushed — enable Install via USB or install from Downloads"
  exit 2
fi
result "fdroid install OK"
