#!/usr/bin/env bash
# Run all Kimax characterization suites (backup + infra_replica).
set -euo pipefail
K=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
ec=0
bash "$K/backup/tests/run.sh" || ec=1
bash "$K/infra_replica/tests/run.sh" || ec=1
exit "$ec"
