#!/usr/bin/env bash
# Full post-flash setup for Redmi 15C (dew): host → device → debloat → F-Droid APKs → verify.
# Does NOT flash firmware. Ask before destructive steps is handled by the skill.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$DIR/common.sh"

DRY=0
SKIP_INSTALL=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --skip-install) SKIP_INSTALL=1 ;;
    -h | --help)
      echo "Usage: setup.sh [--dry-run] [--skip-install]"
      exit 0
      ;;
  esac
done

echo "==== A host ===="
"$DIR/check-host.sh"

echo "==== B device ===="
"$DIR/check-device.sh"

echo "==== C ads (manual reminders) ===="
cat <<'EOF'
On phone (once per fresh HyperOS):
  1. Settings → search Authorization & revocation → revoke msa
  2. Privacy → Ad services → off personalized ads
  3. Per-app: Security / Themes / Downloads / File Manager → kill Show ads / recommendations
  4. Connection & sharing → Private DNS → hostname: dns.adguard-dns.com
  5. Developer options → Install via USB (needed for adb install)
EOF

echo "==== D debloat ===="
if [[ "$DRY" -eq 1 ]]; then
  "$DIR/debloat.sh" --dry-run
else
  "$DIR/debloat.sh"
fi

if [[ "$SKIP_INSTALL" -eq 0 ]]; then
  echo "==== E F-Droid APKs ===="
  if [[ "$DRY" -eq 1 ]]; then
    "$DIR/install-fdroid-apks.sh" --download-only
  else
    set +e
    "$DIR/install-fdroid-apks.sh"
    rc=$?
    set -e
    if [[ "$rc" -eq 2 ]]; then
      echo "Waiting: install pushed APKs on phone, then re-run: $DIR/install-fdroid-apks.sh"
    elif [[ "$rc" -ne 0 ]]; then
      exit "$rc"
    fi
  fi
fi

echo "==== F snapshot + desired ===="
if [[ "$DRY" -eq 0 ]]; then
  "$DIR/snapshot-apps.sh" || true
  "$DIR/check-device.sh" --desired || true
fi

result "setup cycle finished"
