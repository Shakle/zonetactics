#!/bin/bash
# Usage: run_thread_stack_test.sh <build-source>  (the engine checkout with src/xrCore/Threading/ThreadUtil.*)
set -euo pipefail
SRC="${1:?build-source directory}"
HERE="$(cd "$(dirname "$0")" && pwd -P)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# the macOS block of ThreadUtil.cpp with RunThreadOnLargeStack, exactly as the engine compiles it
python3 - "$SRC/src/xrCore/Threading/ThreadUtil.cpp" "$WORK/thread_util_apple_block.inc" <<'EOF'
import sys
text = open(sys.argv[1]).read()
start = text.index('#if defined(XR_PLATFORM_APPLE)\nnamespace\n{')
end = text.index('#endif', text.index('ThreadId(const std::thread& thread)', start))
open(sys.argv[2], 'w').write(text[start + len('#if defined(XR_PLATFORM_APPLE)\n'):end])
EOF
clang++ -std=c++17 -O1 -Wall -I"$SRC/src" -I"$WORK" "$HERE/thread_stack_test.cpp" -o "$WORK/thread_stack_test"
"$WORK/thread_stack_test"
