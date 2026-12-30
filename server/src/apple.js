/**
 * Checks a StoreKit 2 signed transaction (a JWS) without calling Apple: the signature must chain up to
 * Apple's root certificate, and the transaction must be an active Kitted Pro subscription.
 * Same checks as Apple's app-store-server-library in its offline mode.
 */

// SHA-256 of https://www.apple.com/certificateauthority/AppleRootCA-G3.cer
const APPLE_ROOT_G3_SHA256 = '63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179';

// Object IDs, written as the hex of their DER bytes.
const OID = {
  ecdsaSha256: '2a8648ce3d040302',
  ecdsaSha384: '2a8648ce3d040303',
  p256: '2a8648ce3d030107',
  p384: '2b81040022',
  basicConstraints: '551d13',
  appleReceiptSigning: '2a864886f76364060b01', // 1.2.840.113635.100.6.11.1, on the signing certificate
  appleIntermediate: '2a864886f76364060201', // 1.2.840.113635.100.6.2.1, on the intermediate
};
const HASHES = { [OID.ecdsaSha256]: 'SHA-256', [OID.ecdsaSha384]: 'SHA-384' };
const CURVES = { [OID.p256]: { name: 'P-256', size: 32 }, [OID.p384]: { name: 'P-384', size: 48 } };
const CLOCK_SKEW_MS = 60_000;

// MARK: DER

function tlv(der, at) {
  const tag = der[at];
  let length = der[at + 1];
  let body = at + 2;
  if (length & 0x80) {
    const count = length & 0x7f;
    if (count === 0 || count > 4) throw new Error('bad DER length');
    length = 0;
    for (let i = 0; i < count; i++) length = length * 256 + der[body++];
  }
  const end = body + length;
  if (end > der.length) throw new Error('truncated DER');
  return { tag, at, body, end };
}

function children(der, node) {
  const out = [];
  for (let at = node.body; at < node.end; ) {
    const child = tlv(der, at);
    out.push(child);
    at = child.end;
  }
  return out;
}

const hex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
const contents = (der, node) => der.subarray(node.body, node.end);
const whole = (der, node) => der.subarray(node.at, node.end);

function parseTime(der, node) {
  const s = new TextDecoder().decode(contents(der, node));
  // UTCTime is YYMMDDHHMMSSZ, GeneralizedTime is YYYYMMDDHHMMSSZ.
  const full = node.tag === 0x17 ? (Number(s.slice(0, 2)) >= 50 ? '19' : '20') + s : s;
  return Date.UTC(+full.slice(0, 4), +full.slice(4, 6) - 1, +full.slice(6, 8), +full.slice(8, 10), +full.slice(10, 12), +full.slice(12, 14));
}

function parseCertificate(der) {
  const [tbsNode, algNode, signatureNode] = children(der, tlv(der, 0));
  const fields = children(der, tbsNode);
  const [, , issuer, validity, subject, spki, ...rest] = fields[0].tag === 0xa0 ? fields.slice(1) : fields;
  const [notBefore, notAfter] = children(der, validity);
  const [, curveNode] = children(der, children(der, spki)[0]);
  const curve = CURVES[hex(contents(der, curveNode))];
  if (!curve) throw new Error('unknown curve');
  const hash = HASHES[hex(contents(der, children(der, algNode)[0]))];
  if (!hash) throw new Error('unknown signature algorithm');

  const extensions = new Map();
  const extensionsNode = rest.find((n) => n.tag === 0xa3);
  if (extensionsNode) {
    for (const ext of children(der, tlv(der, extensionsNode.body))) {
      const parts = children(der, ext);
      extensions.set(hex(contents(der, parts[0])), { der, value: parts[parts.length - 1] });
    }
  }

  return {
    tbs: whole(der, tbsNode),
    hash,
    signature: contents(der, signatureNode).subarray(1), // A BIT STRING starts with a count of unused bits.
    issuer: hex(contents(der, issuer)),
    subject: hex(contents(der, subject)),
    notBefore: parseTime(der, notBefore),
    notAfter: parseTime(der, notAfter),
    spki: whole(der, spki),
    curve,
    extensions,
  };
}

function isCertificateAuthority(cert) {
  const constraints = cert.extensions.get(OID.basicConstraints);
  if (!constraints) return false;
  const { der, value } = constraints;
  const [first] = children(der, tlv(der, value.body));
  return first?.tag === 0x01 && der[first.body] !== 0;
}

/** WebCrypto wants r and s side by side at a fixed width. Certificates store them as DER. */
function rawSignature(der, size) {
  const out = new Uint8Array(size * 2);
  children(der, tlv(der, 0)).forEach((node, i) => {
    let value = contents(der, node);
    while (value.length > size && value[0] === 0) value = value.subarray(1);
    if (value.length > size) throw new Error('bad signature size');
    out.set(value, (i + 1) * size - value.length);
  });
  return out;
}

// MARK: Chain

const publicKey = (cert) => crypto.subtle.importKey('spki', cert.spki, { name: 'ECDSA', namedCurve: cert.curve.name }, false, ['verify']);

async function signedBy(cert, issuer) {
  if (cert.issuer !== issuer.subject) return false;
  return crypto.subtle.verify(
    { name: 'ECDSA', hash: cert.hash },
    await publicKey(issuer),
    rawSignature(cert.signature, issuer.curve.size),
    cert.tbs,
  );
}

/** x5c: base64 certificates, signing certificate first. Returns the signing key if the chain holds up. */
export async function verifyChain(x5c, rootSha256, atMs) {
  if (x5c.length !== 3) throw new Error('chain length');
  const ders = x5c.map((b) => Uint8Array.from(atob(b), (c) => c.charCodeAt(0)));
  if (hex(new Uint8Array(await crypto.subtle.digest('SHA-256', ders[2]))) !== rootSha256) throw new Error('unknown root');

  const [leaf, intermediate, root] = ders.map(parseCertificate);
  for (const cert of [leaf, intermediate, root]) {
    if (atMs < cert.notBefore - CLOCK_SKEW_MS || atMs > cert.notAfter + CLOCK_SKEW_MS) throw new Error('certificate dates');
  }
  if (!isCertificateAuthority(intermediate)) throw new Error('intermediate is not a CA');
  if (!leaf.extensions.has(OID.appleReceiptSigning)) throw new Error('signing certificate marker missing');
  if (!intermediate.extensions.has(OID.appleIntermediate)) throw new Error('intermediate marker missing');
  if (!(await signedBy(intermediate, root))) throw new Error('intermediate not signed by root');
  if (!(await signedBy(leaf, intermediate))) throw new Error('signing certificate not signed by intermediate');
  return publicKey(leaf);
}

// MARK: Transaction

const base64Url = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
const utf8 = new TextDecoder();

// The crypto only has to run once per transaction. The dates below are checked on every call.
const verified = new Map();

async function verifiedPayload(jws, rootSha256) {
  const hit = verified.get(jws);
  if (hit) return hit;
  const parts = jws.split('.');
  if (parts.length !== 3) throw new Error('not a JWS');
  const header = JSON.parse(utf8.decode(base64Url(parts[0])));
  if (header.alg !== 'ES256' || !Array.isArray(header.x5c)) throw new Error('bad header');
  const payload = JSON.parse(utf8.decode(base64Url(parts[1])));

  // Judged by the date it was signed, because signing certificates expire before a yearly plan does.
  const key = await verifyChain(header.x5c, rootSha256, payload.signedDate);
  const signed = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const good = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, base64Url(parts[2]), signed);
  if (!good) throw new Error('bad signature');

  if (verified.size >= 500) verified.clear();
  verified.set(jws, payload);
  return payload;
}

const listOf = (value) => String(value ?? '').split(',').map((s) => s.trim()).filter(Boolean);

/** Returns { ok: true, subscription } for an active Pro subscription, or { ok: false, reason }. */
export async function verifyEntitlement(jws, env, now = Date.now()) {
  try {
    if (jws.length > 16_384) throw new Error('too long');
    const tx = await verifiedPayload(jws, env.APPLE_ROOT_SHA256 || APPLE_ROOT_G3_SHA256);
    if (tx.bundleId !== env.BUNDLE_ID) throw new Error('wrong app');
    if (!listOf(env.PRODUCT_IDS).includes(tx.productId)) throw new Error('wrong product');
    if (tx.type !== 'Auto-Renewable Subscription') throw new Error('wrong type');
    if (!listOf(env.STORE_ENVIRONMENTS).includes(tx.environment)) throw new Error(`environment ${tx.environment}`);
    if (tx.revocationDate) throw new Error('refunded');
    if (!(tx.expiresDate > now)) throw new Error('expired');
    if (!tx.originalTransactionId) throw new Error('no transaction id');
    return { ok: true, subscription: String(tx.originalTransactionId), sandbox: tx.environment === 'Sandbox' };
  } catch (error) {
    return { ok: false, reason: error.message };
  }
}
