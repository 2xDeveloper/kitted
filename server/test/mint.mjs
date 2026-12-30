// Signs test purchases with the throwaway chain in fixtures.json, shaped like what StoreKit hands the app.
import { readFileSync } from 'node:fs';

const { test: chain } = JSON.parse(readFileSync(new URL('./fixtures.json', import.meta.url)));

const url = (data) => Buffer.from(data).toString('base64url');

async function leafKey() {
  return crypto.subtle.importKey('pkcs8', Buffer.from(chain.leafKey, 'base64'), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
}

export async function mintTransaction(change = {}, x5c = [chain.leaf, chain.intermediate, chain.root], key) {
  const now = Date.now();
  const payload = {
    transactionId: '2000000999999999',
    originalTransactionId: '2000000123456789',
    bundleId: 'com.example.kitted',
    productId: 'com.example.kitted.pro.yearly',
    type: 'Auto-Renewable Subscription',
    environment: 'Production',
    purchaseDate: now - 1000,
    originalPurchaseDate: now - 1000,
    expiresDate: now + 7 * 86_400_000,
    signedDate: now,
    ...change,
  };
  const body = `${url(JSON.stringify({ alg: 'ES256', x5c }))}.${url(JSON.stringify(payload))}`;
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key ?? (await leafKey()), new TextEncoder().encode(body));
  return `${body}.${url(new Uint8Array(signature))}`;
}

export async function sha256Hex(base64) {
  const digest = await crypto.subtle.digest('SHA-256', Buffer.from(base64, 'base64'));
  return Buffer.from(digest).toString('hex');
}

export const testRootSha256 = chain.rootSha256;
