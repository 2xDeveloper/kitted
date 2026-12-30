# Kitted

[![build and tests](https://github.com/2xDeveloper/kitted/actions/workflows/tests.yml/badge.svg)](https://github.com/2xDeveloper/kitted/actions/workflows/tests.yml)

An iPhone app for people who want to see a car mod before they pay for it. Take a photo of your car and get it back with new paint, wheels, stance or a body kit, then plan the build with a dyno and cost lab and a shop finder.

![Four screens: the welcome page with a 3D car, the reveal with a rev counter and exhaust flame, a dyno chart at 748 wheel horsepower, and the garage](docs/screens.png)

*iPhone simulator. The 3D car is drawn by the app.*

## What it does

- Changes the paint, wheels, ride height, body parts, window tint or background in a photo of your car. Pick from a menu or type what you want. New edits build on the last one.
- Compares before and after with a handle you drag, and makes a picture to share.
- Gives a rough installed price for a change, with a button to find shops that do it.
- Lists the power mods that fit your engine, 25 in all, and shows what they would do: horsepower and torque curves, 0 to 60 and quarter mile times, weight, and a cost range for parts and labor.
- Finds wrap, paint, wheel, tint and tuning shops with Apple Maps, near you or near a city or ZIP code you type.
- Has 141 cars built in, with rounded, approximate numbers. You can add any other car and edit its numbers.
- Plays a short 3D reveal when you add a car, with sound and vibration.

## How it works

The app is SwiftUI with no outside packages, and there is no Google key in it. It sends the photo and a prompt to a small Cloudflare Worker in [`server/`](server). The Worker checks who is asking and whether the limits allow it, calls Google's Gemini image model, and sends back only the picture. The app then blends that picture into the original photo on the phone. The dyno math ([`App/Models/BuildEngine.swift`](App/Models/BuildEngine.swift)) and the 3D car ([`App/Reveal/CarGeometry.swift`](App/Reveal/CarGeometry.swift)) need no server.

- **Only the edited part comes from the AI.** Image models redraw the whole picture, so the background, light and framing all drift a little. [`App/AI/Compositor.swift`](App/AI/Compositor.swift) lines the answer up with the photo, finds the car with Apple's Vision framework, takes out the color shift, and measures which areas really changed. Everything outside those areas comes from the photo, and new shadows on the ground are added to it as shading.
- **Bad answers are thrown away and not charged.** Sometimes the model draws a different picture. If the background drifted too far, [`App/AI/RenderPipeline.swift`](App/AI/RenderPipeline.swift) drops the answer and asks the server to give the render back. The server limits how often, because it only has the app's word for it.
- **Money is reserved before it is spent.** [`server/src/ledger.js`](server/src/ledger.js) is a Durable Object that handles one request at a time. It counts renders per device or subscription and stops all AI calls at a daily or monthly spending cap. If the app hangs up in the middle of a render, [`server/src/index.js`](server/src/index.js) cancels the call to Google and gives the render back.
- **The server decides who has paid.** The app sends the signed purchase record it gets from StoreKit 2. [`server/src/apple.js`](server/src/apple.js) checks its certificates up to Apple's root, its signature, the product, refunds and the expiry date, without calling Apple.
- **The blending can be tested without a phone or an AI call.** [`tools/compositor_bench/main.swift`](tools/compositor_bench/main.swift) makes a fake edit with a known right answer, adds drift and noise like a real model does, runs the app's own code on it, and measures how much of the photo and the edit came through.

![Six panels: a photo of a red car, the AI model's grey version, the finished picture, the mask, and the changes in the AI's answer and in the finished picture](docs/compositor.jpg)

*A test edit. The grey version came from Google's Gemini app with this app's prompt. Bottom right: outside the mask, the finished picture matches the photo. Photo: Toby Parsons, CC0.*

## Run it

**Server tests.** There are 66. They use the real Worker code and a fake Google on your computer, so they need no key and cost nothing. You need Node 22.

```bash
cd server
npm ci
npm test
```

**The app with a fake AI.** Open `Kitted.xcodeproj` in Xcode 16 or newer, add the launch arguments `-mockAI -seedCar` to the scheme, and run it in a simulator (iOS 17 or newer). It needs no server this way. The fake AI only shifts the photo's colors. Apple's Vision framework cannot cut out the car in the simulator, so judge finished edits on a real iPhone.

**The UI tests.** Put any photo of a car at `/tmp/kitted-test-car.jpg`, then choose Product > Test. They use fake AI answers and a local App Store file.

**The app with your own server.**

1. In [`App/ServerConfig.swift`](App/ServerConfig.swift), set `appSecret` to a long random string.
2. In `server/`, run `npm ci`, then `npx wrangler secret put GEMINI_API_KEY`, then `bash deploy.sh`. You need a Cloudflare account and a Gemini API key.
3. Put your Worker's address in `baseURL` in the same file and run the app.

Limits, spending caps and model names are in [`server/wrangler.toml`](server/wrangler.toml).

**Mac tools.** With Xcode installed, `bash tools/render/run.sh coupe hero build/car.png` draws the 3D car, `bash tools/compositor_bench/run.sh prompts` checks the prompt rules, and `bash tools/e2e.sh` runs the app against the real Worker and a fake Google.

## Built with

Swift, SwiftUI, Core Image, Vision, SceneKit, StoreKit 2, MapKit, Core Haptics, XCTest, JavaScript, Cloudflare Workers, Durable Objects with SQLite, Google Gemini API.

## Status

Prototype, November 2026.
