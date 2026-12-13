#!/usr/bin/env bash
# Checks .github/workflows before pushing. Same checks as the "Lint workflows" CI job.
# Needs actionlint: `brew install actionlint` (Mac). CI downloads a pinned release instead.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

status=0
if grep -RnE '^\s*pull_request_target\s*:?' .github/workflows; then
  echo "error: pull_request_target is blocked by default in public repos; use pull_request" >&2
  status=1
fi

ACTIONLINT="${ACTIONLINT:-actionlint}"
if ! command -v "$ACTIONLINT" >/dev/null 2>&1; then
  echo "error: actionlint not found (brew install actionlint)" >&2
  exit 1
fi
"$ACTIONLINT" || status=1
exit "$status"
