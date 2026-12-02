#!/usr/bin/env bash
# Project-bootstrap Review Suite eval runner (Phase 0 / 1a).
#
# Usage:
#   bash evals/run_eval.sh              # full deterministic suite
#   bash evals/run_eval.sh structure
#   bash evals/run_eval.sh artifacts
#   bash evals/run_eval.sh baseline
#   bash evals/run_eval.sh all
#
# Writes: evals/runs/<timestamp>/summary.txt
# Requires: python3 with pyyaml, or uv (supplies pyyaml on the fly)

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SUITE_ARG="${1:-all}"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
RUN_ROOT="evals/runs/${TS}-${SUITE_ARG}"
mkdir -p "$RUN_ROOT"

echo "project-bootstrap eval: suite=${SUITE_ARG}" | tee "$RUN_ROOT/meta.txt"
echo "root=$ROOT" | tee -a "$RUN_ROOT/meta.txt"
echo "time=$TS" | tee -a "$RUN_ROOT/meta.txt"

# The scorer needs PyYAML. Homebrew Python refuses `pip install --user` (PEP 668),
# so borrow it through uv when the system python lacks it.
PY=(python3)
if ! python3 -c "import yaml" 2>/dev/null; then
  if command -v uv >/dev/null 2>&1; then
    PY=(uv run -q --with pyyaml python3)
  else
    echo "Installing PyYAML for scorer..." | tee -a "$RUN_ROOT/meta.txt"
    python3 -m pip install --user pyyaml -q
  fi
fi

set +e
"${PY[@]}" evals/scripts/score_suite.py "$SUITE_ARG" | tee "$RUN_ROOT/summary.txt"
RC=${PIPESTATUS[0]}
set -e

"${PY[@]}" evals/scripts/score_suite.py "$SUITE_ARG" --json >"$RUN_ROOT/summary.json" || true

echo "exit=$RC" | tee -a "$RUN_ROOT/meta.txt"
echo "Wrote $RUN_ROOT"
exit "$RC"
