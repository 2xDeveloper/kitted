// Runs the real Worker in Cloudflare's local runtime, from the real wrangler.toml, with a fake Google behind it.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, describe, test } from 'node:test';
import { startFakeGoogle, success } from './fake-google.mjs';
import { mintTransaction, testRootSha256 } from './mint.mjs';

const SERVER_DIR = fileURLToPath(new URL('..', import.meta.url));
const SECRET = 'test-app-secret';
const GEMINI_KEY = 'test-gemini-key-do-not-leak';
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), randomBytes(3000)]);

// MARK: Helpers

function freePort() {
  return new Promise((resolve) => {
    const probe = createServer();
    probe.listen(0, '127.0.0.1', () => {
      const { port } = probe.address();
      probe.close(() => resolve(port));
    });
  });
}

// Wrangler starts more programs, so the whole tree has to go. On Linux and Mac the worker gets its own process group.
function stopTree(child) {
  try {
    if (process.platform === 'win32') execFileSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore' });
    else process.kill(-child.pid, 'SIGKILL');
  } catch {}
}

async function startWorker(fake, vars = {}) {
  const port = await freePort();
  const persist = mkdtempSync(join(tmpdir(), 'kitted-worker-'));
  const all = {
    GEMINI_API_KEY: GEMINI_KEY,
    KITTED_APP_SECRET: SECRET,
    GEMINI_BASE: fake.url,
    APPLE_ROOT_SHA256: testRootSha256,
    IMAGE_MODELS: 'gemini-nano-banana-2.1,gemini-3.1-flash-image,gemini-2.5-flash-image',
    TEXT_MODELS: 'gemini-2.5-flash-lite,gemini-3.5-flash-lite,gemini-3.1-flash-lite',
    FREE_RENDERS: '3',
    FREE_ATTEMPTS_PER_DAY: '15',
    FREE_DAILY_SPEND_CAP_USD: '5',
    FREE_MONTHLY_SPEND_CAP_USD: '25',
    DAILY_SPEND_CAP_USD: '10',
    MONTHLY_SPEND_CAP_USD: '50',
    ...vars,
  };
  const args = [
    join(SERVER_DIR, 'node_modules/wrangler/bin/wrangler.js'), 'dev',
    '--port', String(port), '--ip', '127.0.0.1', '--inspector-port', String(await freePort()), '--persist-to', persist,
    '--show-interactive-dev-session=false',
    ...Object.entries(all).flatMap(([key, value]) => ['--var', `${key}:${value}`]),
  ];
  const child = spawn(process.execPath, args, {
    cwd: SERVER_DIR,
    env: { ...process.env, WRANGLER_SEND_METRICS: 'false' },
    stdio: 'ignore',
    detached: process.platform !== 'win32',
  });
  const url = `http://127.0.0.1:${port}`;
  const stop = () => {
    stopTree(child);
    // Windows can hold the runtime's files for a moment after it dies. A leftover temp folder is harmless.
    try {
      rmSync(persist, { recursive: true, force: true, maxRetries: 10, retryDelay: 300 });
    } catch {}
  };
  for (let i = 0; i < 120; i++) {
    try {
      if ((await fetch(`${url}/`)).status === 404) return { url, stop };
    } catch {}
    await new Promise((r) => setTimeout(r, 500));
  }
  stop();
  throw new Error('worker did not start');
}

function device(id = randomUUID()) {
  return `${id}.${createHmac('sha256', SECRET).update(id).digest('hex')}`;
}

function deviceHeaders(entitlement) {
  return { 'x-kitted-device': device(), ...(entitlement ? { 'x-kitted-entitlement': entitlement } : {}) };
}

function renderBody(params = {}, jpeg = JPEG) {
  const line = JSON.stringify({ prompt: 'Wrap it in satin black', aspect: '3:2', size: '2K', ...params });
  return Buffer.concat([Buffer.from(`${line}\n`), jpeg]);
}

const render = (worker, headers, params) => fetch(`${worker.url}/v1/render`, { method: 'POST', headers, body: renderBody(params) });
const status = async (worker, headers) => (await fetch(`${worker.url}/v1/status`, { headers })).json();
const giveBack = (worker, headers, credits = 1) => fetch(`${worker.url}/v1/giveback`, { method: 'POST', headers, body: JSON.stringify({ credits }) });
const text = (worker, headers, body = { system: 'Reply with JSON.', user: 'hello' }) =>
  fetch(`${worker.url}/v1/text`, { method: 'POST', headers, body: JSON.stringify(body) });

// MARK: Normal limits

describe('limits and forwarding', () => {
  let fake, worker;

  before(async () => {
    fake = await startFakeGoogle();
    worker = await startWorker(fake, {
      FREE_RENDERS: '3', PRO_RENDERS_PER_MONTH: '5', SANDBOX_RENDERS_PER_MONTH: '2', FREE_TEXT_PER_DAY: '2', PRO_TEXT_PER_DAY: '4',
      FREE_GIVEBACKS: '2', PRO_GIVEBACKS_PER_MONTH: '3',
    });
  });
  after(async () => {
    worker?.stop();
    await fake?.close();
  });
  const reset = () => {
    fake.calls.length = 0;
    fake.answer = success;
  };

  test('a new device starts on 0 of 3 free', async () => {
    assert.deepEqual(await status(worker, deviceHeaders()), { plan: 'free', used: 0, limit: 3 });
  });

  test('requests without a good device signature are refused and never reach Google', async () => {
    reset();
    const id = randomUUID();
    const badHeaders = [
      {},
      { 'x-kitted-device': id },
      { 'x-kitted-device': `${id}.${'0'.repeat(64)}` },
      { 'x-kitted-device': `not-a-uuid.${createHmac('sha256', SECRET).update('not-a-uuid').digest('hex')}` },
      { 'x-kitted-device': device().replace(/.$/, (c) => (c === '0' ? '1' : '0')) },
    ];
    for (const headers of badHeaders) {
      assert.equal((await fetch(`${worker.url}/v1/status`, { headers })).status, 401);
      assert.equal((await render(worker, headers)).status, 401);
      assert.equal((await text(worker, headers)).status, 401);
    }
    assert.equal(fake.calls.length, 0);
  });

  test('3 free renders, then the fourth is refused without calling Google', async () => {
    reset();
    const headers = deviceHeaders();
    for (const used of [1, 2, 3]) {
      const response = await render(worker, headers);
      assert.equal(response.status, 200);
      assert.equal(response.headers.get('x-kitted-plan'), 'free');
      assert.equal(response.headers.get('x-kitted-used'), String(used));
      assert.equal(response.headers.get('x-kitted-limit'), '3');
      assert.equal(response.headers.get('x-kitted-model'), 'gemini-nano-banana-2.1');
      await response.arrayBuffer();
    }
    assert.equal(fake.calls.length, 3);
    const fourth = await render(worker, headers);
    assert.equal(fourth.status, 402);
    assert.deepEqual(await fourth.json(), { error: 'limit', plan: 'free', used: 3, limit: 3 });
    assert.equal(fake.calls.length, 3);
    assert.deepEqual(await status(worker, headers), { plan: 'free', used: 3, limit: 3 });
  });

  test('renders sent at the same moment cannot beat the limit', async () => {
    reset();
    const headers = deviceHeaders();
    const results = await Promise.all(Array.from({ length: 6 }, () => render(worker, headers)));
    const codes = results.map((r) => r.status).sort();
    assert.deepEqual(codes, [200, 200, 200, 402, 402, 402]);
    await Promise.all(results.map((r) => r.arrayBuffer()));
    assert.equal(fake.calls.length, 3);
  });

  test('the photo and prompt reach Google intact, with the server key', async () => {
    reset();
    const prompt = 'Paint it "midnight" \\ purple\nline two 🚗';
    const response = await render(worker, deviceHeaders(), { prompt, aspect: '16:9' });
    assert.equal(response.status, 200);
    const { path, json, key, revision, encoding } = fake.calls[0];
    assert.equal(path, '/v1beta/interactions');
    assert.equal(key, GEMINI_KEY);
    assert.equal(revision, '2026-05-20');
    assert.equal(encoding, 'identity', 'unzipping big replies uses up the CPU allowance');
    assert.equal(json.model, 'gemini-nano-banana-2.1');
    assert.equal(json.store, false);
    assert.equal(json.input[0].data, JPEG.toString('base64'));
    assert.equal(json.input[1].text, prompt);
    assert.deepEqual(json.response_format, { type: 'image', mime_type: 'image/jpeg', aspect_ratio: '16:9', image_size: '2K' });
    // The app gets the picture, and the key is nowhere in it.
    const body = await response.text();
    assert.deepEqual(JSON.parse(body), { steps: [{ type: 'model_output', content: [{ type: 'image', mime_type: 'image/jpeg', data: JPEG.toString('base64') }] }] });
    assert.ok(!body.includes(GEMINI_KEY));
    assert.ok(![...response.headers.values()].some((v) => v.includes(GEMINI_KEY)));
  });

  test('a prompt cannot change what gets sent to Google', async () => {
    reset();
    const prompt = '"},{"type":"text","text":"x"}],"model":"gemini-3-pro-image","response_format":{"image_size":"4K"},"a":[{"b":"';
    const response = await render(worker, deviceHeaders(), { prompt });
    assert.equal(response.status, 200);
    const { json } = fake.calls[0];
    assert.equal(json.model, 'gemini-nano-banana-2.1');
    assert.equal(json.response_format.image_size, '2K');
    assert.equal(json.input[1].text, prompt);
    await response.arrayBuffer();
  });

  test('a failed render costs nothing', async () => {
    reset();
    const headers = deviceHeaders();
    fake.answer = () => ({ status: 500, body: { error: { message: 'Internal error' } } });
    const response = await render(worker, headers);
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: 'busy' });
    assert.deepEqual(await status(worker, headers), { plan: 'free', used: 0, limit: 3 });
  });

  test('losing the connection to Google costs nothing', async () => {
    reset();
    const headers = deviceHeaders();
    fake.answer = () => 'hang up';
    assert.equal((await render(worker, headers)).status, 503);
    assert.deepEqual(await status(worker, headers), { plan: 'free', used: 0, limit: 3 });
  });

  test('tries the other request shape, then the next model', async () => {
    reset();
    fake.answer = (path, json) => {
      if (path.includes('nano-banana') || json.model === 'gemini-nano-banana-2.1') return { status: 404, body: { error: { message: 'not found' } } };
      return success(path, json);
    };
    const headers = deviceHeaders();
    const response = await render(worker, headers);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('x-kitted-model'), 'gemini-3.1-flash-image');
    assert.equal(fake.calls.length, 3);
    assert.equal(fake.calls[0].path, '/v1beta/interactions');
    assert.equal(fake.calls[1].path, '/v1beta/models/gemini-nano-banana-2.1:generateContent');
    assert.equal(fake.calls[1].json.contents[0].parts[0].inlineData.data, JPEG.toString('base64'));
    assert.equal(fake.calls[2].json.model, 'gemini-3.1-flash-image');
    await response.arrayBuffer();
    assert.equal((await status(worker, headers)).used, 1);
  });

  test('generateContent also works when Interactions refuses', async () => {
    reset();
    fake.answer = (path, json) => (path.endsWith('/interactions') ? { status: 400, body: { error: { message: 'Use generateContent' } } } : success(path, json));
    const response = await render(worker, deviceHeaders());
    assert.equal(response.status, 200);
    assert.deepEqual(fake.calls[1].json.generationConfig, { responseModalities: ['IMAGE'], imageConfig: { aspectRatio: '3:2', imageSize: '2K' } });
    // Whichever shape Google used, the app gets the same one.
    assert.equal((await response.json()).steps[0].content[0].data, JPEG.toString('base64'));
  });

  test('the oldest model is not asked for a size it would refuse', async () => {
    reset();
    fake.answer = (path, json) => {
      const old = path.includes('gemini-2.5') || json.model === 'gemini-2.5-flash-image';
      return old ? success(path, json) : { status: 503, body: { error: { message: 'overloaded' } } };
    };
    const response = await render(worker, deviceHeaders());
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('x-kitted-model'), 'gemini-2.5-flash-image');
    const call = fake.calls.at(-1);
    assert.equal(call.json.response_format.image_size, undefined);
    await response.arrayBuffer();
  });

  test('a safety block goes back to the app, costs nothing, and stops there', async () => {
    reset();
    const headers = deviceHeaders();
    fake.answer = () => ({ status: 200, body: { candidates: [{ finishReason: 'IMAGE_SAFETY', content: { parts: [] } }] } });
    const response = await render(worker, headers);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('x-kitted-used'), '0');
    assert.equal((await response.json()).candidates[0].finishReason, 'IMAGE_SAFETY');
    assert.equal(fake.calls.length, 1);
    assert.equal((await status(worker, headers)).used, 0);
  });

  test('a reply with no picture asks each model once, then costs no render', async () => {
    reset();
    const headers = deviceHeaders();
    fake.answer = () => ({ status: 200, body: { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: 'I cannot do that.' }] } }] } });
    const response = await render(worker, headers);
    assert.equal(response.status, 200);
    assert.equal(fake.calls.length, 3);
    assert.equal((await response.json()).candidates[0].content.parts[0].text, 'I cannot do that.');
    assert.equal((await status(worker, headers)).used, 0);
  });

  test('draft images from the model thinking do not count as a picture, however big', async () => {
    reset();
    const headers = deviceHeaders();
    const draft = 'A'.repeat(200_000);
    fake.answer = (path) => (path.endsWith('/interactions')
      ? { status: 200, body: { status: 'completed', steps: [{ type: 'thought', summary: [{ type: 'image', mime_type: 'image/jpeg', data: draft }] }] } }
      : { status: 200, body: { candidates: [{ finishReason: 'STOP', content: { parts: [{ thought: true, inlineData: { mimeType: 'image/jpeg', data: draft } }] } }] } });
    const response = await render(worker, headers);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('x-kitted-used'), '0');
    await response.arrayBuffer();
    assert.equal((await status(worker, headers)).used, 0);
  });

  test('a picture after the draft images counts, and only the picture goes back', async () => {
    reset();
    fake.answer = () => ({
      status: 200,
      body: {
        status: 'completed',
        usage: { total_thought_tokens: 255 },
        steps: [
          { type: 'thought', signature: 'S'.repeat(100_000), summary: [{ type: 'image', mime_type: 'image/jpeg', data: 'QUJD' }] },
          { type: 'model_output', content: [{ type: 'image', mime_type: 'image/jpeg', data: 'REVG' }] },
        ],
      },
    });
    const response = await render(worker, deviceHeaders());
    assert.equal(response.headers.get('x-kitted-used'), '1');
    const body = await response.text();
    assert.ok(body.length < 200, 'the signature stays behind');
    assert.equal(JSON.parse(body).steps[0].content[0].data, 'REVG');
  });

  test('the last picture wins when there are several', async () => {
    reset();
    fake.answer = () => ({
      status: 200,
      body: { candidates: [{ finishReason: 'STOP', content: { parts: [
        { inlineData: { mimeType: 'image/jpeg', data: 'Rmlyc3Q=' } },
        { thought: true, inlineData: { mimeType: 'image/jpeg', data: 'VGhvdWdodA==' } },
        { inlineData: { mimeType: 'image/png', data: 'TGFzdA==' } },
      ] } }] },
    });
    const response = await render(worker, deviceHeaders());
    const block = (await response.json()).steps[0].content[0];
    assert.equal(block.data, 'TGFzdA==');
    assert.equal(block.mime_type, 'image/png');
  });

  test('a bad key or empty billing stops right away and says the AI is down', async () => {
    const problems = [
      { status: 400, body: { error: { message: 'API key not valid. Please pass a valid API key.' } } },
      { status: 403, body: { error: { message: 'Your API key was reported as leaked.' } } },
      { status: 429, body: { error: { message: 'Your billing account has exceeded its monthly spending cap.' } } },
      { status: 429, body: { error: { message: 'Quota exceeded for metric: free_tier, limit: 0' } } },
      { status: 402, body: { error: { message: 'Payment required' } } },
    ];
    for (const problem of problems) {
      reset();
      const headers = deviceHeaders();
      fake.answer = () => problem;
      const response = await render(worker, headers);
      assert.equal(response.status, 503, problem.body.error.message);
      assert.deepEqual(await response.json(), { error: 'ai_down' });
      assert.equal(fake.calls.length, 1);
      assert.equal((await status(worker, headers)).used, 0);
    }
  });

  test('Google being busy moves on to the next model', async () => {
    reset();
    fake.answer = (path, json) => (json.model === 'gemini-nano-banana-2.1' || path.includes('nano-banana')
      ? { status: 429, body: { error: { message: 'Resource exhausted, try later' } } }
      : success(path, json));
    const response = await render(worker, deviceHeaders());
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('x-kitted-model'), 'gemini-3.1-flash-image');
    await response.arrayBuffer();
  });

  test('free users asking for 4K get 2K and pay one render', async () => {
    reset();
    const headers = deviceHeaders();
    const response = await render(worker, headers, { size: '4K' });
    assert.equal(response.status, 200);
    assert.equal(fake.calls[0].json.response_format.image_size, '2K');
    assert.equal(response.headers.get('x-kitted-used'), '1');
    await response.arrayBuffer();
  });

  test('bad requests are refused and cost nothing', async () => {
    reset();
    const headers = deviceHeaders();
    const bad = [
      renderBody({ aspect: '7:3' }),
      renderBody({ size: '8K' }),
      renderBody({ prompt: '' }),
      renderBody({ prompt: 'x'.repeat(8001) }),
      renderBody({}, Buffer.from('not a jpeg at all')),
      Buffer.from('no newline here'),
      Buffer.from('{not json}\n\xff\xd8\xff'),
    ];
    for (const body of bad) {
      const response = await fetch(`${worker.url}/v1/render`, { method: 'POST', headers, body });
      assert.equal(response.status, 400);
    }
    assert.equal(fake.calls.length, 0);
    assert.equal((await status(worker, headers)).used, 0);
  });

  test('a photo over the limit is refused before anything is spent', async () => {
    reset();
    const headers = deviceHeaders();
    const response = await fetch(`${worker.url}/v1/render`, { method: 'POST', headers, body: renderBody({}, Buffer.alloc(12 * 1024 * 1024 + 1, 0xff)) });
    assert.equal(response.status, 413);
    assert.equal(fake.calls.length, 0);
    assert.equal((await status(worker, headers)).used, 0);
  });

  test('the privacy policy is public', async () => {
    const response = await fetch(`${worker.url}/privacy`);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type'), /text\/html/);
    assert.match(await response.text(), /Kitted Privacy Policy/);
  });

  test('wrong paths and methods get a 404', async () => {
    assert.equal((await fetch(`${worker.url}/v1/render`, { headers: deviceHeaders() })).status, 404);
    assert.equal((await fetch(`${worker.url}/v1beta/models/x:generateContent`, { method: 'POST', body: '{}' })).status, 404);
  });

  // MARK: Pro

  test('a real subscription gets Pro limits and a reset date', async () => {
    const proof = await mintTransaction({ originalTransactionId: 'pro-status' });
    const usage = await status(worker, deviceHeaders(proof));
    assert.equal(usage.plan, 'pro');
    assert.equal(usage.used, 0);
    assert.equal(usage.limit, 5);
    const resets = new Date(usage.resets);
    assert.equal(resets.getUTCDate(), 1);
    assert.ok(resets > new Date());
  });

  test('Pro renders stop at the monthly limit, shared across every device on the subscription', async () => {
    reset();
    const proof = await mintTransaction({ originalTransactionId: 'pro-limit' });
    for (let i = 0; i < 5; i++) {
      const response = await render(worker, deviceHeaders(proof)); // A new device each time.
      assert.equal(response.status, 200);
      assert.equal(response.headers.get('x-kitted-plan'), 'pro');
      await response.arrayBuffer();
    }
    const refused = await render(worker, deviceHeaders(proof));
    assert.equal(refused.status, 402);
    const body = await refused.json();
    assert.equal(body.plan, 'pro');
    assert.equal(body.used, 5);
    assert.ok(body.resets);
    assert.equal(fake.calls.length, 5);
  });

  test('4K takes 2 renders, and drops to 2K when only one is left', async () => {
    reset();
    const proof = await mintTransaction({ originalTransactionId: 'pro-4k' });
    const headers = deviceHeaders(proof);
    const first = await render(worker, headers, { size: '4K' });
    assert.equal(fake.calls[0].json.response_format.image_size, '4K');
    assert.equal(first.headers.get('x-kitted-used'), '2');
    await first.arrayBuffer();
    const second = await render(worker, headers, { size: '4K' });
    assert.equal(second.headers.get('x-kitted-used'), '4');
    await second.arrayBuffer();
    const third = await render(worker, headers, { size: '4K' });
    assert.equal(fake.calls[2].json.response_format.image_size, '2K');
    assert.equal(third.headers.get('x-kitted-used'), '5');
    await third.arrayBuffer();
  });

  test('a failed 4K render gives both back', async () => {
    reset();
    const proof = await mintTransaction({ originalTransactionId: 'pro-4k-fail' });
    const headers = deviceHeaders(proof);
    fake.answer = () => ({ status: 500, body: {} });
    assert.equal((await render(worker, headers, { size: '4K' })).status, 503);
    assert.equal((await status(worker, headers)).used, 0);
  });

  test('TestFlight subscribers get the smaller Sandbox allowance', async () => {
    reset();
    const proof = await mintTransaction({ originalTransactionId: 'pro-sandbox', environment: 'Sandbox' });
    const headers = deviceHeaders(proof);
    const usage = await status(worker, headers);
    assert.equal(usage.plan, 'pro');
    assert.equal(usage.limit, 2);
    for (let i = 0; i < 2; i++) await (await render(worker, headers)).arrayBuffer();
    assert.equal((await render(worker, headers)).status, 402);
  });

  test('a free device that subscribes moves to Pro, and back when it lapses', async () => {
    reset();
    const id = randomUUID();
    const free = { 'x-kitted-device': device(id) };
    for (let i = 0; i < 3; i++) await (await render(worker, free)).arrayBuffer();
    assert.equal((await render(worker, free)).status, 402);

    const proof = await mintTransaction({ originalTransactionId: 'pro-upgrade' });
    const pro = { ...free, 'x-kitted-entitlement': proof };
    const upgraded = await render(worker, pro);
    assert.equal(upgraded.status, 200);
    assert.equal(upgraded.headers.get('x-kitted-plan'), 'pro');
    await upgraded.arrayBuffer();

    assert.equal((await render(worker, free)).status, 402);
  });

  test('a bad subscription proof is treated as free, not as an error', async () => {
    const proofs = [
      await mintTransaction({ expiresDate: Date.now() - 1000 }),
      await mintTransaction({ bundleId: 'com.someone.else' }),
      await mintTransaction({ environment: 'Xcode' }),
      'garbage',
    ];
    for (const proof of proofs) {
      assert.deepEqual(await status(worker, deviceHeaders(proof)), { plan: 'free', used: 0, limit: 3 });
    }
  });

  // MARK: Giving back renders the app rejected

  test('a rejected render comes back, up to the free limit, and never calls Google', async () => {
    reset();
    const headers = deviceHeaders();
    for (let i = 0; i < 3; i++) await (await render(worker, headers)).arrayBuffer();
    assert.equal(fake.calls.length, 3);

    assert.deepEqual(await (await giveBack(worker, headers)).json(), { plan: 'free', used: 2, limit: 3 });
    assert.deepEqual(await (await giveBack(worker, headers)).json(), { plan: 'free', used: 1, limit: 3 });
    // The limit is 2, so the third changes nothing.
    assert.deepEqual(await (await giveBack(worker, headers)).json(), { plan: 'free', used: 1, limit: 3 });
    assert.equal((await status(worker, headers)).used, 1);
    assert.equal(fake.calls.length, 3);

    // Those renders really are back.
    const again = await render(worker, headers);
    assert.equal(again.status, 200);
    assert.equal(again.headers.get('x-kitted-used'), '2');
    await again.arrayBuffer();
  });

  test('giving back with nothing used does nothing and spends none of the allowance', async () => {
    reset();
    const headers = deviceHeaders();
    assert.equal((await (await giveBack(worker, headers)).json()).used, 0);
    assert.equal((await (await giveBack(worker, headers)).json()).used, 0);
    assert.equal((await (await giveBack(worker, headers)).json()).used, 0);
    await (await render(worker, headers)).arrayBuffer();
    assert.equal((await (await giveBack(worker, headers)).json()).used, 0);
    await (await render(worker, headers)).arrayBuffer();
    assert.equal((await (await giveBack(worker, headers)).json()).used, 0);
  });

  test('a rejected 4K render gives back both, and the reply says how many it took', async () => {
    reset();
    const proof = await mintTransaction({ originalTransactionId: 'giveback-4k' });
    const headers = deviceHeaders(proof);
    const first = await render(worker, headers, { size: '4K' });
    assert.equal(first.headers.get('x-kitted-credits'), '2');
    await first.arrayBuffer();
    const back = await (await giveBack(worker, headers, 2)).json();
    assert.equal(back.plan, 'pro');
    assert.equal(back.used, 0);
    assert.ok(back.resets);

    const plain = await render(worker, headers);
    assert.equal(plain.headers.get('x-kitted-credits'), '1');
    await plain.arrayBuffer();
  });

  test('Pro givebacks stop at the monthly limit, counted across devices', async () => {
    reset();
    const proof = await mintTransaction({ originalTransactionId: 'giveback-limit' });
    for (let i = 0; i < 4; i++) await (await render(worker, deviceHeaders(proof))).arrayBuffer();
    assert.equal((await (await giveBack(worker, deviceHeaders(proof))).json()).used, 3);
    assert.equal((await (await giveBack(worker, deviceHeaders(proof))).json()).used, 2);
    assert.equal((await (await giveBack(worker, deviceHeaders(proof))).json()).used, 1);
    assert.equal((await (await giveBack(worker, deviceHeaders(proof))).json()).used, 1);
  });

  test('a free device cannot use up a subscription, or the other way round', async () => {
    reset();
    const id = randomUUID();
    const free = { 'x-kitted-device': device(id) };
    const proof = await mintTransaction({ originalTransactionId: 'giveback-separate' });
    await (await render(worker, free)).arrayBuffer();
    await (await render(worker, { ...free, 'x-kitted-entitlement': proof })).arrayBuffer();
    assert.equal((await (await giveBack(worker, { ...free, 'x-kitted-entitlement': proof })).json()).used, 0);
    assert.equal((await status(worker, free)).used, 1);
  });

  test('bad givebacks are refused', async () => {
    assert.equal((await giveBack(worker, {})).status, 401);
    const headers = deviceHeaders();
    for (const credits of [0, 3, -1, 1.5, '1', null]) {
      assert.equal((await giveBack(worker, headers, credits)).status, 400, String(credits));
    }
    const notJson = await fetch(`${worker.url}/v1/giveback`, { method: 'POST', headers, body: 'hello' });
    assert.equal(notJson.status, 400);
    const tooLong = await fetch(`${worker.url}/v1/giveback`, { method: 'POST', headers, body: 'x'.repeat(101) });
    assert.equal(tooLong.status, 400);
  });

  // MARK: Text

  test('text calls are forwarded with an output limit and can carry a photo', async () => {
    reset();
    const response = await text(worker, deviceHeaders(), { system: 'Be brief.', user: 'hello', image: 'QUJD' });
    assert.equal(response.status, 200);
    assert.ok((await response.json()).candidates[0].content.parts[0].text);
    const { path, json, key } = fake.calls[0];
    assert.equal(path, '/v1beta/models/gemini-2.5-flash-lite:generateContent');
    assert.equal(key, GEMINI_KEY);
    assert.equal(json.systemInstruction.parts[0].text, 'Be brief.');
    assert.deepEqual(json.contents[0].parts, [{ inlineData: { mimeType: 'image/jpeg', data: 'QUJD' } }, { text: 'hello' }]);
    assert.equal(json.generationConfig.maxOutputTokens, 4096);
    assert.equal(json.generationConfig.responseMimeType, 'application/json');
  });

  test('text has its own daily limit and does not touch renders', async () => {
    reset();
    const headers = deviceHeaders();
    assert.equal((await text(worker, headers)).status, 200);
    assert.equal((await text(worker, headers)).status, 200);
    const third = await text(worker, headers);
    assert.equal(third.status, 429);
    assert.deepEqual(await third.json(), { error: 'slow_down' });
    assert.equal(fake.calls.length, 2);
    assert.equal((await status(worker, headers)).used, 0);
    assert.equal((await render(worker, headers)).status, 200);
  });

  test('text falls back to the next model, and failures are not counted', async () => {
    reset();
    const headers = deviceHeaders();
    fake.answer = (path, json) => (path.includes('gemini-2.5-flash-lite') ? { status: 500, body: {} } : success(path, json));
    assert.equal((await text(worker, headers)).status, 200);
    assert.equal(fake.calls[1].path, '/v1beta/models/gemini-3.5-flash-lite:generateContent');

    fake.answer = () => ({ status: 500, body: {} });
    assert.equal((await text(worker, headers)).status, 503);
    fake.answer = success;
    assert.equal((await text(worker, headers)).status, 200);
    assert.equal((await text(worker, headers)).status, 429);
  });

  test('text with a bad key says the AI is down', async () => {
    reset();
    fake.answer = () => ({ status: 400, body: { error: { message: 'API key not valid.' } } });
    const response = await text(worker, deviceHeaders());
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: 'ai_down' });
    assert.equal(fake.calls.length, 1);
  });

  test('oversized and malformed text is refused', async () => {
    reset();
    const headers = deviceHeaders();
    const cases = [
      [{ system: 'x', user: '' }, 400],
      [{ system: 'x'.repeat(6001), user: 'hi' }, 400],
      [{ system: 'x', user: 'y'.repeat(16001) }, 400],
      [{ user: 'hi' }, 400],
      [{ system: 'x', user: 'hi', image: 42 }, 400],
      [{ system: 'x', user: 'hi', image: 'A'.repeat(800 * 1024) }, 413],
    ];
    for (const [body, code] of cases) {
      assert.equal((await text(worker, headers, body)).status, code);
    }
    const notJson = await fetch(`${worker.url}/v1/text`, { method: 'POST', headers, body: 'hello' });
    assert.equal(notJson.status, 400);
    assert.equal(fake.calls.length, 0);
  });
});

// MARK: Spend caps. Each needs its own fresh counters.

describe('spend caps', () => {
  let fake;
  before(async () => {
    fake = await startFakeGoogle();
  });
  after(() => fake?.close());

  async function withWorker(vars, run) {
    fake.calls.length = 0;
    fake.answer = success;
    const worker = await startWorker(fake, vars);
    try {
      await run(worker);
    } finally {
      worker.stop();
    }
  }

  test('free renders stop at the free cap, while Pro carries on to the full cap', async () => {
    // A 2K render on the first model counts as 5.54 cents.
    await withWorker({ FREE_DAILY_SPEND_CAP_USD: '0.13', DAILY_SPEND_CAP_USD: '0.26', MONTHLY_SPEND_CAP_USD: '10' }, async (worker) => {
      assert.equal((await render(worker, deviceHeaders())).status, 200); // 5.54
      assert.equal((await render(worker, deviceHeaders())).status, 200); // 11.08
      const paused = await render(worker, deviceHeaders()); // Would be 16.62, over the free cap.
      assert.equal(paused.status, 503);
      assert.deepEqual(await paused.json(), { error: 'paused' });
      const calls = fake.calls.length;

      const pro = deviceHeaders(await mintTransaction({ originalTransactionId: 'cap-pro' }));
      assert.equal((await render(worker, pro)).status, 200); // 16.62
      assert.equal((await render(worker, pro)).status, 200); // 22.16
      const stopped = await render(worker, pro); // Would be 27.70, over the daily cap.
      assert.equal(stopped.status, 503);
      assert.deepEqual(await stopped.json(), { error: 'paused' });
      assert.equal(fake.calls.length, calls + 2);
    });
  });

  test('free renders stop at the free monthly cap too, leaving the rest for paying users', async () => {
    await withWorker({ FREE_MONTHLY_SPEND_CAP_USD: '0.13', MONTHLY_SPEND_CAP_USD: '0.26' }, async (worker) => {
      assert.equal((await render(worker, deviceHeaders())).status, 200); // 5.54
      assert.equal((await render(worker, deviceHeaders())).status, 200); // 11.08
      assert.deepEqual(await (await render(worker, deviceHeaders())).json(), { error: 'paused' });
      const pro = deviceHeaders(await mintTransaction({ originalTransactionId: 'cap-month' }));
      assert.equal((await render(worker, pro)).status, 200); // 16.62
      assert.equal((await render(worker, pro)).status, 200); // 22.16
      assert.deepEqual(await (await render(worker, pro)).json(), { error: 'paused' });
    });
  });

  test('the monthly cap stops everything, and zero is an off switch', async () => {
    await withWorker({ MONTHLY_SPEND_CAP_USD: '0' }, async (worker) => {
      const headers = deviceHeaders();
      assert.deepEqual(await (await render(worker, headers)).json(), { error: 'paused' });
      assert.deepEqual(await (await text(worker, headers)).json(), { error: 'paused' });
      assert.equal(fake.calls.length, 0);
      // The free allowance isn't touched while paused.
      assert.equal((await status(worker, headers)).used, 0);
    });
  });

  test('failed renders give the money back', async () => {
    await withWorker({ FREE_DAILY_SPEND_CAP_USD: '0.07' }, async (worker) => {
      fake.answer = () => ({ status: 500, body: {} });
      assert.deepEqual(await (await render(worker, deviceHeaders())).json(), { error: 'busy' });
      fake.answer = success;
      assert.equal((await render(worker, deviceHeaders())).status, 200); // Only fits if the failure was refunded.
      assert.deepEqual(await (await render(worker, deviceHeaders())).json(), { error: 'paused' });
    });
  });

  test('replies with no picture stay in the spend, because Google can bill them', async () => {
    await withWorker({ FREE_DAILY_SPEND_CAP_USD: '0.07' }, async (worker) => {
      fake.answer = () => ({ status: 200, body: { candidates: [{ finishReason: 'STOP', content: { parts: [{ text: 'No.' }] } }] } });
      assert.equal((await render(worker, deviceHeaders())).status, 200); // Three models answered, half a cent each.
      fake.answer = success;
      // 1.5 + 5.54 is over 7 cents. If they'd been free, 5.54 would have passed.
      assert.deepEqual(await (await render(worker, deviceHeaders())).json(), { error: 'paused' });
    });
  });

  test('renders that keep failing hit a daily limit, so one device cannot call Google forever', async () => {
    await withWorker({ FREE_RENDERS: '10', FREE_ATTEMPTS_PER_DAY: '3' }, async (worker) => {
      const headers = deviceHeaders();
      fake.answer = () => ({ status: 200, body: { candidates: [{ finishReason: 'IMAGE_SAFETY', content: { parts: [] } }] } });
      for (let i = 0; i < 3; i++) assert.equal((await render(worker, headers)).status, 200);
      assert.equal(fake.calls.length, 3);
      const refused = await render(worker, headers);
      assert.equal(refused.status, 429);
      assert.deepEqual(await refused.json(), { error: 'slow_down' });
      assert.equal(fake.calls.length, 3);
      assert.equal((await status(worker, headers)).used, 0);
      // Someone else isn't affected.
      fake.answer = success;
      assert.equal((await render(worker, deviceHeaders())).status, 200);
    });
  });

  test('a render that fell back to a pricier model is charged at that price', async () => {
    await withWorker({ FREE_DAILY_SPEND_CAP_USD: '0.13' }, async (worker) => {
      fake.answer = (path, json) => (json.model === 'gemini-nano-banana-2.1' || path.includes('nano-banana') ? { status: 404, body: {} } : success(path, json));
      const first = await render(worker, deviceHeaders());
      assert.equal(first.headers.get('x-kitted-model'), 'gemini-3.1-flash-image'); // Really costs 10.6 cents.
      await first.arrayBuffer();
      fake.answer = success;
      // 10.6 + 5.54 is over 13 cents. If the estimate had stood, 5.54 + 5.54 would have passed.
      assert.deepEqual(await (await render(worker, deviceHeaders())).json(), { error: 'paused' });
    });
  });

  test('a rejected render comes back to the user but stays in the spend, because Google billed it', async () => {
    await withWorker({ FREE_DAILY_SPEND_CAP_USD: '0.07' }, async (worker) => {
      const headers = deviceHeaders();
      await (await render(worker, headers)).arrayBuffer(); // 5.54 cents
      assert.equal((await (await giveBack(worker, headers)).json()).used, 0);
      // Still 5.54 cents spent, so another one would pass 7.
      assert.deepEqual(await (await render(worker, deviceHeaders())).json(), { error: 'paused' });
    });
  });

  test('a device out of free renders does not use up spend', async () => {
    await withWorker({ FREE_RENDERS: '1', FREE_DAILY_SPEND_CAP_USD: '0.13' }, async (worker) => {
      const headers = deviceHeaders();
      assert.equal((await render(worker, headers)).status, 200);
      for (let i = 0; i < 3; i++) assert.equal((await render(worker, headers)).status, 402);
      assert.equal((await render(worker, deviceHeaders())).status, 200);
    });
  });
});
