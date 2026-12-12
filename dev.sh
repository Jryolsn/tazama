#!/usr/bin/env bash
# Run the TV app with hot reload on the device in .devrc (TV_IP), or a running emulator.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/tools/dev/env.sh"

echo "Running on $DEVICE_ID (r = hot reload, R = hot restart, q = quit)"
# Uses the Flutter pinned in .fvmrc through fvm; falls back to flutter on PATH.
if command -v fvm >/dev/null; then flutter=(fvm flutter); else flutter=(flutter); fi
exec "${flutter[@]}" run -d "$DEVICE_ID" --flavor github "$@"
