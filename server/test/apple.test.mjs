// The subscription checker, against Apple's real certificates, Apple's bad ones, and signed test purchases.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { verifyChain, verifyEntitlement } from '../src/apple.js';
import { mintTransaction, sha256Hex } from './mint.mjs';

const { test: chain, appleReal, appleVectors } = JSON.parse(readFileSync(new URL('./fixtures.json', import.meta.url)));

const APPLE_ROOT_G3 = '63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179';
const env = {
  APPLE_ROOT_SHA256: chain.rootSha256,
  BUNDLE_ID: 'com.example.kitted',
  PRODUCT_IDS: 'com.example.kitted.pro.weekly,com.example.kitted.pro.yearly',
  STORE_ENVIRONMENTS: 'Sandbox,Production',
};

test("Apple's real signing chain passes", async () => {
  const key = await verifyChain([appleReal.leaf, appleReal.intermediate, appleReal.root], APPLE_ROOT_G3, appleReal.effectiveDate);
  assert.equal(key.type, 'public');
  assert.equal(key.algorithm.namedCurve, 'P-256');
});

test("Apple's real chain is refused once its signing certificate has expired", async () => {
  const later = appleReal.effectiveDate + 5 * 365 * 86_400_000;
  await assert.rejects(verifyChain([appleReal.leaf, appleReal.intermediate, appleReal.root], APPLE_ROOT_G3, later), /certificate dates/);
});

test('the pinned root is the real Apple root in these certificates', async () => {
  assert.equal(await sha256Hex(appleReal.root), APPLE_ROOT_G3);
});

test("Apple's test chain passes and its bad-marker certificates fail", async () => {
  const pin = await sha256Hex(appleVectors.root);
  const at = Date.UTC(2024, 0, 1);
  await verifyChain([appleVectors.leaf, appleVectors.intermediate, appleVectors.root], pin, at);
  await assert.rejects(
    verifyChain([appleVectors.leafBadMarker, appleVectors.intermediate, appleVectors.root], pin, at),
    /signing certificate marker missing/,
  );
  await assert.rejects(
    verifyChain([appleVectors.leafForBadIntermediate, appleVectors.intermediateBadMarker, appleVectors.root], pin, at),
    /intermediate marker missing/,
  );
});

test('mismatched certificates fail', async () => {
  const pin = await sha256Hex(appleVectors.root);
  const at = Date.UTC(2024, 0, 1);
  // Apple's real signing certificate, presented under a chain that didn't issue it.
  await assert.rejects(verifyChain([appleReal.leaf, appleVectors.intermediate, appleVectors.root], pin, at), /certificate dates|not signed/);
  await assert.rejects(verifyChain([chain.leaf, chain.intermediate], chain.rootSha256, Date.now()), /chain length/);
});

test('a real signed purchase passes', async () => {
  const result = await verifyEntitlement(await mintTransaction(), env);
  assert.deepEqual(result, { ok: true, subscription: '2000000123456789', sandbox: false });
});

test('a TestFlight purchase passes and is marked as Sandbox', async () => {
  const result = await verifyEntitlement(await mintTransaction({ environment: 'Sandbox' }), env);
  assert.deepEqual(result, { ok: true, subscription: '2000000123456789', sandbox: true });
});

test('each kind of bad purchase fails with its reason', async () => {
  const cases = [
    [{ bundleId: 'com.someone.else' }, 'wrong app'],
    [{ productId: 'com.example.kitted.credits' }, 'wrong product'],
    [{ type: 'Consumable' }, 'wrong type'],
    [{ environment: 'Xcode' }, 'environment Xcode'],
    [{ revocationDate: Date.now() - 1000 }, 'refunded'],
    [{ expiresDate: Date.now() - 1000 }, 'expired'],
    [{ originalTransactionId: '' }, 'no transaction id'],
  ];
  for (const [change, reason] of cases) {
    const result = await verifyEntitlement(await mintTransaction(change), env);
    assert.deepEqual(result, { ok: false, reason }, reason);
  }
});

test('an edited purchase fails, even with a valid chain', async () => {
  const jws = await mintTransaction();
  const [header, , signature] = jws.split('.');
  const forged = Buffer.from(JSON.stringify({
    bundleId: env.BUNDLE_ID, productId: 'com.example.kitted.pro.yearly', type: 'Auto-Renewable Subscription',
    environment: 'Production', expiresDate: Date.now() + 1e10, signedDate: Date.now(), originalTransactionId: 'stolen',
  })).toString('base64url');
  assert.deepEqual(await verifyEntitlement(`${header}.${forged}.${signature}`, env), { ok: false, reason: 'bad signature' });
});

test('a chain that does not end at the pinned root fails', async () => {
  const jws = await mintTransaction();
  assert.deepEqual(await verifyEntitlement(jws, { ...env, APPLE_ROOT_SHA256: APPLE_ROOT_G3 }), { ok: false, reason: 'unknown root' });
});

test('without an override, only the real Apple root is trusted', async () => {
  const { APPLE_ROOT_SHA256, ...production } = env;
  // A fresh payload, so the earlier cached result can't answer for it.
  const jws = await mintTransaction({ originalTransactionId: 'not-cached' });
  assert.deepEqual(await verifyEntitlement(jws, production), { ok: false, reason: 'unknown root' });
});

test('a signing certificate without the marker fails', async () => {
  const jws = await mintTransaction({}, [chain.leafUnmarked, chain.intermediate, chain.root]);
  assert.deepEqual(await verifyEntitlement(jws, env), { ok: false, reason: 'signing certificate marker missing' });
});

test('a purchase signed by someone else fails', async () => {
  const { privateKey } = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign']);
  const jws = await mintTransaction({}, undefined, privateKey);
  assert.deepEqual(await verifyEntitlement(jws, env), { ok: false, reason: 'bad signature' });
});

test('garbage never throws', async () => {
  for (const junk of ['', 'a.b', 'a.b.c', '!!!.###.$$$', 'x'.repeat(20_000)]) {
    const result = await verifyEntitlement(junk, env);
    assert.equal(result.ok, false);
  }
});

test('expiry is checked every time, not just the first', async () => {
  const jws = await mintTransaction({ expiresDate: Date.now() + 60_000, originalTransactionId: 'short-lived' });
  assert.equal((await verifyEntitlement(jws, env)).ok, true);
  assert.deepEqual(await verifyEntitlement(jws, env, Date.now() + 120_000), { ok: false, reason: 'expired' });
});
