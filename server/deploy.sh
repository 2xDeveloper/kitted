#!/usr/bin/env bash
# Tests the Worker, puts it on Cloudflare, and gives it the signing secret that matches the app.
# Set the Gemini key once, straight to Cloudflare, so it is never saved in a file:
#   npx wrangler secret put GEMINI_API_KEY
set -euo pipefail
cd "$(dirname "$0")"

CONFIG=../App/ServerConfig.swift
SECRET=$(sed -n 's/.*appSecret = "\([^"]*\)".*/\1/p' "$CONFIG")
if [ -z "$SECRET" ] || [ "$SECRET" = "replace-with-a-long-random-string" ]; then
  echo "Set appSecret in App/ServerConfig.swift first, for example to the output of: openssl rand -hex 32"
  exit 1
fi

npm test
npx wrangler deploy
printf %s "$SECRET" | npx wrangler secret put KITTED_APP_SECRET
echo "Done. Put the Worker's address in App/ServerConfig.swift."
