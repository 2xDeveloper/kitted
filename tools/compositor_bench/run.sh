#!/usr/bin/env bash
# Compiles the app's framing, prompt and compositor code into a command line tool and runs it. Needs a Mac with Xcode.
#   bash tools/compositor_bench/run.sh prompts
#   bash tools/compositor_bench/run.sh sim car.jpg paint normal build/paint
# main.swift explains every command.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOL="$ROOT/build/compositor_bench"
mkdir -p "$ROOT/build"
swiftc -O -swift-version 5 -module-name compositor_bench \
  "$ROOT/tools/compositor_bench/main.swift" \
  "$ROOT/App/AI/Compositor.swift" "$ROOT/App/AI/EditPrompt.swift" "$ROOT/App/AI/RenderFraming.swift" \
  -o "$TOOL"
exec "$TOOL" "$@"
