#!/usr/bin/env bash
# Runs the app in the simulator against the real Worker code, with a fake Google behind it. Nothing is deployed and
# nothing costs money. Needs a Mac with Xcode, `npm ci` done in server/, and any photo of a car at the path below.
#   bash tools/e2e.sh
#   SIMULATOR="iPhone 16" bash tools/e2e.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SIMULATOR=${SIMULATOR:-iPhone 17}
PHOTO=/tmp/kitted-test-car.jpg
[ -f "$PHOTO" ] || { echo "Put a photo of a car at $PHOTO first."; exit 1; }

# The Worker has to know the same signing secret as the app that gets built below.
SECRET=$(sed -n 's/.*appSecret = "\([^"]*\)".*/\1/p' App/ServerConfig.swift)
WORK=$(mktemp -d)
export WRANGLER_SEND_METRICS=false

node server/test/fake-google.mjs 8788 > "$WORK/google.log" 2>&1 &
GOOGLE=$!
(cd server && exec node node_modules/wrangler/bin/wrangler.js dev --port 8787 --ip 127.0.0.1 \
  --persist-to "$WORK/data" --show-interactive-dev-session=false \
  --var GEMINI_API_KEY:fake --var "KITTED_APP_SECRET:$SECRET" \
  --var GEMINI_BASE:http://127.0.0.1:8788/v1beta --var FREE_RENDERS:3) > "$WORK/worker.log" 2>&1 &
WORKER=$!
trap 'kill "$WORKER" "$GOOGLE" 2>/dev/null || true; wait 2>/dev/null || true; rm -rf "$WORK"' EXIT

READY=
for _ in $(seq 60); do
  # The Worker answers 404 on its root once it is up.
  if [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' http://127.0.0.1:8787/ || true)" = 404 ]; then READY=1; break; fi
  sleep 1
done
[ -n "$READY" ] || { echo "The Worker did not start:"; cat "$WORK/worker.log"; exit 1; }

xcodebuild test -project Kitted.xcodeproj -scheme Kitted \
  -destination "platform=iOS Simulator,name=$SIMULATOR" \
  -only-testing:KittedUITests/FlowTests/test30_e2e_localServer
