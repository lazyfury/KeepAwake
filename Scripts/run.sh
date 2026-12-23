#!/bin/bash
# Rebuilds and relaunches dist/AgentHelper.app (development convenience).
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/bundle.sh
pkill -x AgentHelperApp 2>/dev/null || true
pkill -x KeepAwakeApp 2>/dev/null || true
sleep 0.3
open "$PWD/dist/AgentHelper.app"
