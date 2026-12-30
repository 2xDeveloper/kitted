#!/usr/bin/env bash
# Compiles the app's 3D car code into a command line tool and draws one picture. Needs a Mac with Xcode.
#   bash tools/render/run.sh coupe hero build/car.png
#   bash tools/render/run.sh truck side build/truck.png 0.5 1 0.4     half revealed, with the wire frame and particles
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOL="$ROOT/build/render"
mkdir -p "$ROOT/build"
swiftc -O -swift-version 5 -module-name render \
  "$ROOT/tools/render/main.swift" \
  "$ROOT/App/Reveal/CarGeometry.swift" "$ROOT/App/Reveal/CarRig.swift" "$ROOT/App/Models/BodyStyle.swift" \
  -o "$TOOL"
exec "$TOOL" "$@"
