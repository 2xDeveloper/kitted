/** The privacy policy, served at /privacy. App Store Connect and the paywall link to it. */
export const PRIVACY_HTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Kitted Privacy Policy</title>
<style>
  body { font: 16px/1.55 -apple-system, system-ui, sans-serif; max-width: 640px; margin: 0 auto; padding: 32px 20px 60px; color: #111; background: #fff; }
  h1 { font-size: 28px; margin: 0 0 4px; }
  h2 { font-size: 18px; margin: 28px 0 6px; }
  p, li { margin: 0 0 10px; }
  .date { color: #666; margin-bottom: 24px; }
  @media (prefers-color-scheme: dark) { body { color: #eee; background: #0b0c0e; } .date { color: #999; } }
</style>
</head>
<body>
<h1>Kitted Privacy Policy</h1>
<p class="date">Last updated November 6, 2026</p>

<p>Kitted lets you see changes to a photo of your car. This page explains what data that takes.</p>

<h2>What stays on your iPhone</h2>
<p>Your garage, your photos, your renders and your chat history are stored on your iPhone. We don't have copies.</p>

<h2>What leaves your iPhone</h2>
<p>When you ask for a render or chat with the build advisor, your photo and what you typed go through Kitted's server to Google's Gemini API, which does the editing. Our server passes them along and doesn't store or log them.</p>
<p>Photos can contain things other than your car, like license plates or people, so choose them with that in mind.</p>
<p>Google handles this data under its paid Gemini API terms. It doesn't use it to improve its products, and it may keep it for a limited time to detect abuse and meet legal requirements. See <a href="https://ai.google.dev/gemini-api/terms">Google's terms</a>.</p>

<h2>What our server keeps</h2>
<ul>
  <li>A random device ID made by the app, which isn't tied to your name or Apple account.</li>
  <li>How many renders and chats have been used, so limits work.</li>
  <li>If you subscribe, Apple's transaction ID for your subscription, so renders can be counted across your devices.</li>
</ul>
<p>We use this only to run the app. Cloudflare runs our server, and handles your IP address and other connection details as part of that. We don't store them ourselves.</p>

<h2>Location</h2>
<p>If you allow it, the Shops tab uses your location with Apple Maps to find shops near you. It isn't sent to our server.</p>

<h2>Purchases</h2>
<p>Apple handles subscriptions and payment. We never see your payment details.</p>

<h2>What we don't do</h2>
<p>We don't sell your data, show ads, or track you across other apps and websites.</p>

<h2>Your choices</h2>
<p>Deleting a car or the app removes its photos and renders from your iPhone. The counts on our server aren't linked to your name or Apple account, so we can't look them up by person.</p>

<h2>Children</h2>
<p>Kitted isn't directed at children under 13.</p>

<h2>Contact</h2>
<p>Questions go through the support link on Kitted's App Store page.</p>
</body>
</html>
`;
