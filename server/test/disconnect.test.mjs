// The app hanging up mid-render: lost signal, a locked phone, or the Cancel button.
// Runs the real Worker from the real wrangler.toml, behind a small front Worker that makes the call and cuts it off.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, test } from 'node:test';
import { startFakeGoogle } from './fake-google.mjs';

const SERVER_DIR = fileURLToPath(new URL('..', import.meta.url));
const SECRET = 'test-app-secret';

function freePort() {
  return new Promise((resolve) => {
    const probe = createServer();
    probe.listen(0, '127.0.0.1', () => {
      const { port } = probe.address();
      probe.close(() => resolve(port));
    });
  });
}

function headers() {
  const id = randomUUID();
  return { 'x-kitted-device': `${id}.${createHmac('sha256', SECRET).update(id).digest('hex')}` };
}

function renderBody() {
  const line = JSON.stringify({ prompt: 'Make it satin black', aspect: '3:2', size: '2K' });
  return Buffer.concat([Buffer.from(`${line}\n`), Buffer.from([0xff, 0xd8, 0xff, 0xe0]), randomBytes(2000)]);
}

let fake, url, child, persist;
let output = '';

before(async () => {
  fake = await startFakeGoogle();
  const port = await freePort();
  persist = mkdtempSync(join(tmpdir(), 'kitted-worker-'));
  // With two Workers, --var only reaches the first. These come through the environment so the real one gets them.
  const vars = { GEMINI_API_KEY: 'test', KITTED_APP_SECRET: SECRET, GEMINI_BASE: fake.url, FREE_DAILY_SPEND_CAP_USD: '0.07' };
  child = spawn(process.execPath, [
    join(SERVER_DIR, 'node_modules/wrangler/bin/wrangler.js'), 'dev',
    '-c', 'test/front/wrangler.toml', '-c', 'wrangler.toml',
    '--port', String(port), '--ip', '127.0.0.1', '--inspector-port', String(await freePort()), '--persist-to', persist,
    '--show-interactive-dev-session=false',
  ], {
    cwd: SERVER_DIR,
    env: { ...process.env, ...vars, WRANGLER_SEND_METRICS: 'false', CLOUDFLARE_INCLUDE_PROCESS_ENV: 'true' },
    stdio: ['ignore', 'pipe', 'pipe'],
    detached: process.platform !== 'win32',
  });
  for (const stream of [child.stdout, child.stderr]) {
    stream.on('data', (chunk) => { output = (output + chunk).slice(-3000); });
  }
  url = `http://127.0.0.1:${port}`;
  for (let i = 0; i < 120; i++) {
    try {
      if ((await fetch(`${url}/`)).status === 404) return;
    } catch {}
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`worker did not start\n${output}`);
});

after(async () => {
  // Wrangler starts more programs, so the whole tree has to go. On Linux and Mac it runs in its own process group.
  try {
    if (process.platform === 'win32') execFileSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore' });
    else process.kill(-child.pid, 'SIGKILL');
  } catch {}
  try {
    rmSync(persist, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
  } catch {}
  await fake?.close();
});

async function until(check, what) {
  for (let i = 0; i < 100; i++) {
    if (await check()) return;
    await new Promise((r) => setTimeout(r, 100));
  }
  assert.fail(`timed out waiting: ${what}`);
}

test('hanging up mid-render gives the render back, stops Google, and keeps the spend', async () => {
  const device = headers();
  fake.answer = () => 'hold';

  const started = fetch(`${url}/cancel-after?ms=800`, { method: 'POST', headers: device, body: renderBody() });
  await until(() => fake.calls.length === 1, 'the render to reach Google');
  const during = await (await fetch(`${url}/v1/status`, { headers: device })).json();
  assert.equal(during.used, 1, 'it counts while running');

  await (await started).text();
  await until(async () => (await (await fetch(`${url}/v1/status`, { headers: device })).json()).used === 0, 'the render to come back');
  await until(() => fake.cutOff === 1, 'the call to Google to be cut off');
  assert.equal(fake.calls.length, 1, 'no other model gets tried for someone who left');

  // Google may still bill the call that got cut off. 5.54 + 5.54 cents is over this 7 cent cap, so a second one is paused.
  const next = await fetch(`${url}/v1/render`, { method: 'POST', headers: headers(), body: renderBody() });
  assert.deepEqual(await next.json(), { error: 'paused' });
});
