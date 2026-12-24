#!/bin/bash
# Usage: run_gl_texture_probe.sh <build-source> <file.dds>...
# Builds gl_texture_probe.cpp against the engine's GLI and Homebrew SDL2 and runs it on the given files.
set -euo pipefail
SRC="${1:?build-source directory}"; shift
HERE="$(cd "$(dirname "$0")" && pwd -P)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
BREW="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
clang++ -std=c++17 -O1 -w -fdelayed-template-parsing -Wno-missing-template-arg-list-after-template-kw -DGL_SILENCE_DEPRECATION \
    -I"$SRC/Externals/gli" -I"$SRC/Externals/gli/external" -I"$BREW/include/SDL2" \
    "$HERE/gl_texture_probe.cpp" -L"$BREW/lib" -lSDL2 -framework OpenGL -o "$WORK/gl_texture_probe"
"$WORK/gl_texture_probe" "$@"
