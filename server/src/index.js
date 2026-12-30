import { verifyEntitlement } from './apple.js';
import { PRIVACY_HTML } from './privacy.js';

export { Ledger } from './ledger.js';

/**
 * Kitted's AI server. Holds the Gemini key, forwards the app's calls, and stops them at the limits.
 *
 *   GET  /v1/status  how many renders this device or subscription has used
 *   POST /v1/render  one line of JSON (prompt, aspect, size), a newline, then the JPEG's raw bytes
 *   POST /v1/text    JSON (system, user, optional base64 image)
 *   POST /v1/giveback  JSON (credits), for a render the app rejected
 *   GET  /privacy    the privacy policy
 *
 * Photos and prompts pass through and are never stored or logged.
 */

const GOOGLE = 'https://generativelanguage.googleapis.com/v1beta';
const API_REVISION = '2026-05-20';

const MAX_RENDER_BYTES = 12 * 1024 * 1024; // Google takes 20 MB per request, base64 adds a third, and memory is tight.
const MAX_TEXT_BYTES = 800 * 1024;
const MAX_PROMPT_CHARS = 8000;
const MAX_SYSTEM_CHARS = 6000;
const MAX_USER_CHARS = 16000;
const MAX_OUTPUT_TOKENS = 4096;
const TIME_BUDGET_MS = 140_000; // The app gives up at 150 seconds.

const ASPECTS = new Set(['1:1', '5:4', '4:3', '3:2', '16:9', '21:9', '4:5', '3:4', '2:3', '9:16']);
const SIZES = new Set(['1K', '2K', '4K']);

// Dollars per image from Google's price page, Nov 2026.
const IMAGE_USD = {
  'gemini-nano-banana-2.1': { '1K': 0.0336, '2K': 0.0504, '4K': 0.113 },
  'gemini-3.1-flash-image': { '1K': 0.067, '2K': 0.101, '4K': 0.151 },
  'gemini-2.5-flash-image': { '1K': 0.039, '2K': 0.039, '4K': 0.039 },
};
const UNPRICED_IMAGE_USD = 0.25; // The cap should overcount a model nobody priced here, not undercount it.
// Google also bills the photo and prompt going in and the model's thinking, which can't be turned off.
// One measured 2K render came to 0.41 cents for these (1465 tokens in, 255 thinking), so this leaves a little room.
const IMAGE_EXTRAS_USD = 0.005;
const TEXT_USD = 0.001;

const extrasMicros = Math.round(IMAGE_EXTRAS_USD * 1e6);
const imageMicros = (model, size) => Math.round((IMAGE_USD[model]?.[size] ?? UNPRICED_IMAGE_USD) * 1e6) + extrasMicros;

const encoder = new TextEncoder();
const decoder = new TextDecoder();

export default {
  async fetch(request, env, ctx) {
    try {
      const { pathname } = new URL(request.url);
      if (pathname === '/v1/status' && request.method === 'GET') return await status(request, env);
      if (pathname === '/v1/render' && request.method === 'POST') return await render(request, env, ctx);
      if (pathname === '/v1/text' && request.method === 'POST') return await text(request, env);
      if (pathname === '/v1/giveback' && request.method === 'POST') return await giveBack(request, env);
      if (pathname === '/privacy' && request.method === 'GET') {
        return new Response(PRIVACY_HTML, { headers: { 'content-type': 'text/html; charset=utf-8' } });
      }
      return reply(404, { error: 'not_found' });
    } catch (error) {
      console.error('unhandled', error?.message);
      return reply(500, { error: 'server' });
    }
  },
};

// MARK: Routes

async function status(request, env) {
  const who = await identify(request, env);
  if (!who) return reply(401, { error: 'bad_device' });
  const used = await ledger(env).rendersUsed(who.subject, who.plan);
  return reply(200, usage(who, used, renderLimit(who, env)));
}

async function render(request, env, ctx) {
  const who = await identify(request, env);
  if (!who) return reply(401, { error: 'bad_device' });
  if (!hasAllowedLength(request, MAX_RENDER_BYTES)) return reply(413, { error: 'too_big' });

  const job = parseRender(new Uint8Array(await request.arrayBuffer()));
  if (!job) return reply(400, { error: 'bad_request' });
  if (who.plan !== 'pro' && job.size === '4K') job.size = '2K';

  const models = listOf(env.IMAGE_MODELS);
  const book = ledger(env);
  const ticket = await book.reserve({
    subject: who.subject,
    plan: who.plan,
    kind: 'render',
    credits: job.size === '4K' ? 2 : 1,
    micros: imageMicros(models[0], job.size),
    limit: renderLimit(who, env),
    attemptLimit: num(who.plan === 'pro' ? env.PRO_ATTEMPTS_PER_DAY : env.FREE_ATTEMPTS_PER_DAY, 0),
    caps: caps(env),
  });
  if (!ticket.ok) return denied(ticket, who);
  if (job.size === '4K' && ticket.credits < 2) job.size = '2K';

  // waitUntil keeps this going if the app hangs up, so the ledger always gets settled.
  const work = finishRender(env, book, ticket, who, models, job, request.signal);
  ctx.waitUntil(work);
  return work;
}

async function finishRender(env, book, ticket, who, models, job, hungUp) {
  let outcome;
  try {
    outcome = await generateImage(env, models, job, hungUp);
  } catch (error) {
    // Whatever went wrong, the ledger still has to be settled.
    console.error('render failed', error?.message);
    outcome = { kind: 'busy', answered: 0 };
  }
  if (outcome.kind === 'image' && !hungUp.aborted) {
    await book.settle(ticket, imageMicros(outcome.model, job.size));
    return passThrough(pictureReply(outcome.picture), {
      'x-kitted-model': outcome.model,
      'x-kitted-credits': String(ticket.credits),
      ...usageHeaders(who, ticket.used, ticket.limit),
    });
  }

  // The user got no picture, so they get the render back. Google may still bill a call that was cut off,
  // and any reply that came back without a picture, so those stay in the spend.
  const keep = hungUp.aborted ? ticket.micros : outcome.answered * extrasMicros;
  const after = await book.refund(ticket, keep);
  // Google answered but sent no picture, usually a safety block. The app knows how to explain those.
  if (outcome.kind === 'no_image') return passThrough(outcome.body, usageHeaders(who, after.used, after.limit));
  return reply(503, { error: outcome.kind === 'account' ? 'ai_down' : 'busy' });
}

/** Sometimes the AI redraws the whole picture. Only the app can tell, because it does the compositing. */
async function giveBack(request, env) {
  const who = await identify(request, env);
  if (!who) return reply(401, { error: 'bad_device' });
  if (!hasAllowedLength(request, 100)) return reply(400, { error: 'bad_request' });
  let credits;
  try {
    ({ credits } = JSON.parse(await request.text()));
  } catch {
    return reply(400, { error: 'bad_request' });
  }
  if (credits !== 1 && credits !== 2) return reply(400, { error: 'bad_request' });

  const limit = num(who.plan === 'pro' ? env.PRO_GIVEBACKS_PER_MONTH : env.FREE_GIVEBACKS, 0);
  const used = await ledger(env).giveBack({ subject: who.subject, plan: who.plan, credits, limit });
  return reply(200, usage(who, used, renderLimit(who, env)));
}

async function text(request, env) {
  const who = await identify(request, env);
  if (!who) return reply(401, { error: 'bad_device' });
  if (!hasAllowedLength(request, MAX_TEXT_BYTES)) return reply(413, { error: 'too_big' });

  let input;
  try {
    input = JSON.parse(await request.text());
  } catch {
    return reply(400, { error: 'bad_request' });
  }
  const { system, user, image } = input ?? {};
  const valid =
    typeof system === 'string' && system.length <= MAX_SYSTEM_CHARS &&
    typeof user === 'string' && user.length > 0 && user.length <= MAX_USER_CHARS &&
    (image === undefined || image === null || typeof image === 'string');
  if (!valid) return reply(400, { error: 'bad_request' });

  const book = ledger(env);
  const ticket = await book.reserve({
    subject: who.subject,
    plan: who.plan,
    kind: 'text',
    credits: 1,
    micros: Math.round(TEXT_USD * 1e6),
    limit: num(who.plan === 'pro' ? env.PRO_TEXT_PER_DAY : env.FREE_TEXT_PER_DAY, 0),
    caps: caps(env),
  });
  if (!ticket.ok) return denied(ticket, who);

  const parts = [{ text: user }];
  if (image) parts.unshift({ inlineData: { mimeType: 'image/jpeg', data: image } });
  const body = JSON.stringify({
    systemInstruction: { parts: [{ text: system }] },
    contents: [{ role: 'user', parts }],
    generationConfig: { responseMimeType: 'application/json', temperature: 0.5, maxOutputTokens: MAX_OUTPUT_TOKENS },
  });

  let kind = 'busy';
  for (const model of listOf(env.TEXT_MODELS)) {
    const outcome = await callGoogle(env, `models/${model}:generateContent`, {}, body, 30_000);
    if (outcome.ok) return passThrough(outcome.body, {});
    if (outcome.kind === 'account') {
      kind = 'account';
      break;
    }
  }
  await book.refund(ticket);
  return reply(503, { error: kind === 'account' ? 'ai_down' : 'busy' });
}

// MARK: Who is asking

async function identify(request, env) {
  const device = await checkDevice(request.headers.get('x-kitted-device'), env);
  if (!device) return null;

  const proof = request.headers.get('x-kitted-entitlement');
  if (proof) {
    const result = await verifyEntitlement(proof, env);
    if (result.ok) return { plan: 'pro', subject: `s:${result.subscription}`, sandbox: result.sandbox };
    console.warn('subscription rejected:', result.reason);
  }
  return { plan: 'free', subject: `d:${device}` };
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
let secretKey; // Imported once per secret value.

/** The header is "<uuid>.<HMAC of the uuid>". Without the app's secret, nobody can invent new devices. */
async function checkDevice(header, env) {
  if (!header || !env.KITTED_APP_SECRET) return null;
  const [id, signature] = header.split('.');
  if (!UUID.test(id ?? '') || !/^[0-9a-f]{64}$/.test(signature ?? '')) return null;
  if (secretKey?.value !== env.KITTED_APP_SECRET) {
    const key = await crypto.subtle.importKey('raw', encoder.encode(env.KITTED_APP_SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify']);
    secretKey = { value: env.KITTED_APP_SECRET, key };
  }
  const bytes = Uint8Array.from(signature.match(/../g), (h) => parseInt(h, 16));
  return (await crypto.subtle.verify('HMAC', secretKey.key, bytes, encoder.encode(id))) ? id : null;
}

// MARK: Limits

const ledger = (env) => env.LEDGER.get(env.LEDGER.idFromName('main'));
const num = (value, fallback) => {
  const n = Number(value);
  return Number.isFinite(n) ? n : fallback;
};
const listOf = (value) => String(value ?? '').split(',').map((s) => s.trim()).filter(Boolean);
const dollars = (value) => Math.round(num(value, 0) * 1e6);

const renderLimit = (who, env) => {
  if (who.plan !== 'pro') return num(env.FREE_RENDERS, 0);
  return num(who.sandbox ? env.SANDBOX_RENDERS_PER_MONTH : env.PRO_RENDERS_PER_MONTH, 0);
};
const caps = (env) => ({
  freeDay: dollars(env.FREE_DAILY_SPEND_CAP_USD),
  freeMonth: dollars(env.FREE_MONTHLY_SPEND_CAP_USD),
  day: dollars(env.DAILY_SPEND_CAP_USD),
  month: dollars(env.MONTHLY_SPEND_CAP_USD),
});

/** When a Pro allowance starts over: the first of next month, UTC. */
function nextMonth() {
  const now = new Date();
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1)).toISOString();
}

function usage(who, used, limit) {
  return { plan: who.plan, used, limit, ...(who.plan === 'pro' ? { resets: nextMonth() } : {}) };
}

function usageHeaders(who, used, limit) {
  const u = usage(who, used, limit);
  return {
    'x-kitted-plan': u.plan,
    'x-kitted-used': String(u.used),
    'x-kitted-limit': String(u.limit),
    ...(u.resets ? { 'x-kitted-resets': u.resets } : {}),
  };
}

function denied(ticket, who) {
  if (ticket.why === 'paused') {
    console.warn('spend cap reached');
    return reply(503, { error: 'paused' });
  }
  if (ticket.why === 'slow_down') return reply(429, { error: 'slow_down' });
  return reply(402, { error: 'limit', ...usage(who, ticket.used, ticket.limit) });
}

// MARK: Google

function hasAllowedLength(request, max) {
  const length = Number(request.headers.get('content-length'));
  return length > 0 && length <= max;
}

function parseRender(bytes) {
  if (bytes.length > MAX_RENDER_BYTES) return null;
  const newline = bytes.subarray(0, 64 * 1024).indexOf(0x0a);
  if (newline < 0) return null;
  let params;
  try {
    params = JSON.parse(decoder.decode(bytes.subarray(0, newline)));
  } catch {
    return null;
  }
  const { prompt, aspect, size } = params ?? {};
  const jpeg = bytes.subarray(newline + 1);
  const isJpeg = jpeg[0] === 0xff && jpeg[1] === 0xd8 && jpeg[2] === 0xff;
  if (!isJpeg || typeof prompt !== 'string' || !prompt || prompt.length > MAX_PROMPT_CHARS) return null;
  if (!ASPECTS.has(aspect) || !SIZES.has(size)) return null;
  return { prompt, aspect, size, jpeg };
}

/** Both of Google's request shapes. Its docs lead with Interactions, and older models also take generateContent. */
function imageRequests(model, { prompt, aspect, size }) {
  const text = JSON.stringify(prompt);
  const sized = !model.startsWith('gemini-2.5'); // That model has one size and rejects the setting.
  const format = { type: 'image', mime_type: 'image/jpeg', aspect_ratio: aspect, ...(sized ? { image_size: size } : {}) };
  const config = { responseModalities: ['IMAGE'], imageConfig: { aspectRatio: aspect, ...(sized ? { imageSize: size } : {}) } };
  return [
    {
      path: 'interactions',
      headers: { 'Api-Revision': API_REVISION },
      head: `{"model":${JSON.stringify(model)},"store":false,"input":[{"type":"image","mime_type":"image/jpeg","data":"`,
      tail: `"},{"type":"text","text":${text}}],"response_format":${JSON.stringify(format)}}`,
    },
    {
      path: `models/${model}:generateContent`,
      headers: {},
      head: '{"contents":[{"role":"user","parts":[{"inlineData":{"mimeType":"image/jpeg","data":"',
      tail: `"}},{"text":${text}}]}],"generationConfig":${JSON.stringify(config)}}`,
    },
  ];
}

/** Builds the bytes directly. Big strings cost far more CPU, and the free plan allows only 10 ms a request. */
function joinBody(head, base64, tail) {
  const start = encoder.encode(head);
  const end = encoder.encode(tail);
  const out = new Uint8Array(start.length + base64.length + end.length);
  out.set(start);
  encoder.encodeInto(base64, out.subarray(start.length));
  out.set(end, start.length + base64.length);
  return out;
}

async function generateImage(env, models, job, hungUp) {
  const base64 = job.jpeg.toBase64();
  job.jpeg = null; // Big photos take a lot of the 128 MB, and this copy isn't needed any more.
  const deadline = Date.now() + TIME_BUDGET_MS;
  let noImage = null;
  let answered = 0; // Replies that came back without a picture. Google can bill for those.

  for (const model of models) {
    for (const request of imageRequests(model, job)) {
      const left = deadline - Date.now();
      if (left < 1000 || hungUp.aborted) return { kind: 'busy', answered };
      const outcome = await callGoogle(env, request.path, request.headers, joinBody(request.head, base64, request.tail), left, hungUp);
      if (outcome.kind === 'timeout' || outcome.kind === 'account') return { kind: outcome.kind, answered };
      if (outcome.ok) {
        const parsed = parseJSON(outcome.body);
        const picture = finalPicture(parsed);
        if (picture) {
          // Token counts only, to check the price estimate above against what Google bills.
          console.log('render tokens', model, JSON.stringify(parsed.usage ?? parsed.usageMetadata ?? null));
          return { kind: 'image', model, picture, answered };
        }
        answered += 1;
        noImage = outcome.body;
        if (isBlocked(parsed)) return { kind: 'no_image', body: noImage, answered };
        break; // This model answered and didn't draw. Asking it the other way won't change that.
      }
      if (outcome.overloaded) break; // The other request shape goes to the same busy model.
    }
  }
  return noImage ? { kind: 'no_image', body: noImage, answered } : { kind: 'busy', answered };
}

async function callGoogle(env, path, headers, body, timeoutMs, hungUp) {
  let response;
  let bytes;
  try {
    response = await fetch(`${env.GEMINI_BASE || GOOGLE}/${path}`, {
      method: 'POST',
      // Unzipping a reply of several megabytes is most of a request's CPU, and the free plan allows only 10 ms.
      headers: { 'content-type': 'application/json', 'accept-encoding': 'identity', 'x-goog-api-key': env.GEMINI_API_KEY ?? '', ...headers },
      body,
      // Hanging up stops Google's work too, so nobody pays for a render nobody is waiting for.
      signal: hungUp ? AbortSignal.any([AbortSignal.timeout(timeoutMs), hungUp]) : AbortSignal.timeout(timeoutMs),
    });
    bytes = await response.arrayBuffer();
  } catch (error) {
    console.warn('google unreachable', path, error?.name);
    return { ok: false, kind: error?.name === 'TimeoutError' ? 'timeout' : 'failed' };
  }
  if (response.ok) return { ok: true, body: bytes };

  const message = decoder.decode(bytes.slice(0, 1000));
  console.warn('google refused', path, response.status, message.slice(0, 300));
  if (isAccountProblem(response.status, message)) {
    console.error('Gemini key or billing problem. Check Google AI Studio.', response.status);
    return { ok: false, kind: 'account' };
  }
  return { ok: false, kind: 'failed', overloaded: response.status === 429 || response.status >= 500 };
}

/** A bad key or an empty balance fails on every model, so there's no point trying the others. */
function isAccountProblem(status, message) {
  const text = message.toLowerCase();
  return status === 401 || status === 402 ||
    ['api key', 'api_key', 'billing', 'spending cap', 'spend cap', 'limit: 0'].some((s) => text.includes(s));
}

function parseJSON(bytes) {
  try {
    return JSON.parse(decoder.decode(bytes));
  } catch {
    return null;
  }
}

/**
 * Finds the finished picture in either of Google's reply shapes, last one first.
 * The draft images Google shows while thinking don't count.
 */
function finalPicture(value) {
  if (Array.isArray(value)) {
    for (let i = value.length - 1; i >= 0; i--) {
      const found = finalPicture(value[i]);
      if (found) return found;
    }
    return null;
  }
  if (!value || typeof value !== 'object' || value.thought === true || value.type === 'thought') return null;
  const inline = value.inlineData ?? value.inline_data;
  if (typeof inline?.data === 'string' && inline.data) return { data: inline.data, mime: inline.mimeType ?? inline.mime_type };
  if (value.type === 'image' && typeof value.data === 'string' && value.data) return { data: value.data, mime: value.mime_type };
  for (const key of ['candidates', 'content', 'parts', 'steps', 'output', 'outputs', 'output_image']) {
    const found = finalPicture(value[key]);
    if (found) return found;
  }
  return null;
}

/**
 * Only the picture goes back to the phone. Google's reply also carries a thought signature, measured at 4.7 MB
 * against 2.8 MB for the picture, and the app has no use for it.
 */
function pictureReply({ data, mime }) {
  const type = JSON.stringify(typeof mime === 'string' && mime.startsWith('image/') ? mime : 'image/jpeg');
  return `{"steps":[{"type":"model_output","content":[{"type":"image","mime_type":${type},"data":"${data}"}]}]}`;
}

function isBlocked(json) {
  if (json?.promptFeedback?.blockReason) return true;
  return /SAFETY|PROHIBITED|RECITATION/.test(json?.candidates?.[0]?.finishReason ?? '');
}

// MARK: Replies

function reply(status, body) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
}

function passThrough(bytes, headers) {
  return new Response(bytes, { status: 200, headers: { 'content-type': 'application/json', 'cache-control': 'no-store', ...headers } });
}
