#!/usr/bin/env bash
# Unit: infra_replica backoff helper (watchdog cold-start + window).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_backoff ---\n'

. "$PKG_DIR/files/usr/lib/infra_replica/backoff.sh"

# Cold start: failures hit max but LAST_FAILURE=0 must still backoff when now≈0+small
# (regression: old code used LAST_SUCCESS=0 → now-0 ≫ backoff → never waited)
set +e
in_backoff 3 1000 1100 3 300
ec=$?
set -e
assert_eq "backoff_active_in_window" "0" "$ec"

set +e
in_backoff 3 1000 1400 3 300
ec=$?
set -e
assert_eq "backoff_expired_after_window" "1" "$ec"

set +e
in_backoff 2 1000 1050 3 300
ec=$?
set -e
assert_eq "backoff_below_max_retries" "1" "$ec"

# Cold-start shaped: last_failure just set to "now" after 3 fails; next tick still backs off
now=1700000000
set +e
in_backoff 3 "$now" "$((now + 10))" 3 300
ec=$?
set -e
assert_eq "backoff_cold_start_uses_last_failure" "0" "$ec"

# Old buggy clock: measuring from epoch 0 would look "expired" immediately
set +e
in_backoff 3 0 "$now" 3 300
ec=$?
set -e
assert_eq "backoff_from_epoch_zero_expired" "1" "$ec"

summary test_backoff
