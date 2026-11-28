#!/usr/bin/env bash
# Runs every check: unit tests, shellcheck (when installed), end-to-end smoke test.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
PY=python3; python3 -c 1 >/dev/null 2>&1 || PY=python
rc=0

echo "== unit tests"
"$PY" -W ignore -m unittest discover -s tests || rc=1

echo "== shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -x recon.sh install.sh tests/smoke.sh tests/run.sh && echo "clean" || rc=1
else
    echo "shellcheck not installed: skipped (pip install shellcheck-py, or apt install shellcheck)"
fi

echo "== smoke"
bash tests/smoke.sh || rc=1

[[ $rc -eq 0 ]] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $rc
