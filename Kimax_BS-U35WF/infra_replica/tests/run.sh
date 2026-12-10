#!/usr/bin/env bash
set -euo pipefail
ROOT=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ec=0
for t in "$ROOT"/test_*.sh; do
	bash "$t" || ec=1
done
exit "$ec"
