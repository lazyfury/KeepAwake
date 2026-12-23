#!/bin/bash
# Runs the test suite. The Command Line Tools ship Swift Testing as a framework
# outside the default framework search path, so we add the paths explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
DEV="/Library/Developer/CommandLineTools/Library/Developer"
FW="$DEV/Frameworks"
LIB="$DEV/usr/lib"
if [ -d "$FW/Testing.framework" ]; then
  exec swift test \
    -Xswiftc -F"$FW" \
    -Xlinker -F"$FW" \
    -Xlinker -rpath -Xlinker "$FW" \
    -Xlinker -rpath -Xlinker "$LIB" \
    "$@"
else
  exec swift test "$@"
fi
