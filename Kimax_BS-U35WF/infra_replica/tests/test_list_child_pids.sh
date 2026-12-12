#!/usr/bin/env bash
# Unit: list_child_pids from common.sh
set -euo pipefail
. "$(dirname "$0")/lib.sh"

printf '\n--- test_list_child_pids ---\n'

# shellcheck disable=SC1090
. "$INFRA_LIB_DIR/common.sh"

/bin/sleep 60 &
child=$!
found=$(list_child_pids $$)
kill "$child" 2>/dev/null || true
wait "$child" 2>/dev/null || true

if echo "$found" | grep -qx "$child"; then
	PASS=$((PASS + 1))
	printf '  PASS list_child_finds_sleep\n'
else
	FAIL=$((FAIL + 1))
	printf '  FAIL list_child_finds_sleep (want %s in <%s>)\n' "$child" "$found"
fi

empty=$(PATH=/usr/bin:/bin bash -c '
. "$0"
list_child_pids $$
' "$INFRA_LIB_DIR/common.sh")
if [ -z "$empty" ]; then
	PASS=$((PASS + 1))
	printf '  PASS list_child_empty\n'
else
	FAIL=$((FAIL + 1))
	printf '  FAIL list_child_empty (got <%s>)\n' "$empty"
fi

summary test_list_child_pids
