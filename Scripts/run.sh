#!/bin/bash
# Rebuilds and relaunches dist/KeepAwake.app (development convenience).
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/bundle.sh
pkill -x KeepAwakeApp 2>/dev/null || true
sleep 0.3
open "$PWD/dist/KeepAwake.app"
