import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  buildSignatureMessage,
  computeSigningKeyId,
  isEd25519Supported,
  isMonaryoError,
  verifyResponseSignature,
  SIGNATURE_MAX_CLOCK_SKEW_MS,
  SIGNATURE_VERSION,
} from '@monaryo/sdk';
import { signatureVectors, signerFromSeed } from './signing.ts';

const vectors = signatureVectors();
const publicKeyBytes = new Uint8Array(Buffer.from(vectors.publicKey, 'base64'));
const now = Number(vectors.timestamp);

function inputOf(vector: any) {
  return {
    method: vector.method,
    pathAndQuery: vector.pathAndQuery,
    nonce: vector.nonce,
    status: vector.status,
    signature: vector.signature,
    keyId: vector.keyId,
    timestamp: vector.timestamp,
    body: vector.body,
  };
}

describe('imza test vektörleri (contracts/examples/sdk-signature-v1.vectors.json)', () => {
  it('ortam Ed25519 destekler ve sürüm vektörle aynıdır', async () => {
    assert.equal(await isEd25519Supported(), true);
    assert.equal(SIGNATURE_VERSION, vectors.signatureVersion);
  });

  it('keyId açık anahtardan ve test tohumundan aynı hesaplanır', async () => {
    assert.equal(await computeSigningKeyId(vectors.publicKey), vectors.keyId);
    assert.equal(await computeSigningKeyId(publicKeyBytes), vectors.keyId);
    const signer = signerFromSeed(vectors.testSeed);
    assert.equal(signer.publicKey, vectors.publicKey);
    assert.equal(signer.keyId, vectors.keyId);
  });

  for (const vector of vectors.cases) {
    it(`${vector.name}: ileti birebir kurulur ve sonuç ${vector.valid ? 'verified' : 'failed'}`, async () => {
      const message = await buildSignatureMessage(inputOf(vector));
      assert.equal(message, vector.message);
      assert.ok(message.endsWith(vector.bodySha256));
      const outcome = await verifyResponseSignature(inputOf(vector), (keyId) => (keyId === vectors.keyId ? publicKeyBytes : null), now);
      assert.equal(outcome.result, vector.valid ? 'verified' : 'failed');
      assert.equal(outcome.reason, vector.valid ? null : 'invalid_signature');
    });
  }

  it('geçerli vaka bayt dizisi gövdeyle de doğrulanır', async () => {
    const vector = vectors.cases[0];
    const outcome = await verifyResponseSignature(
      { ...inputOf(vector), body: new TextEncoder().encode(vector.body) },
      () => publicKeyBytes,
      now,
    );
    assert.equal(outcome.result, 'verified');
  });
});

describe('imza doğrulama kuralları', () => {
  const valid = vectors.cases[0];
  const resolve = () => publicKeyBytes;

  it('5 dakikayı aşan saat kayması failed (clock_skew); sınırda geçerli', async () => {
    for (const offset of [SIGNATURE_MAX_CLOCK_SKEW_MS + 1, -(SIGNATURE_MAX_CLOCK_SKEW_MS + 1)]) {
      const outcome = await verifyResponseSignature(inputOf(valid), resolve, now + offset);
      assert.deepEqual(outcome, { result: 'failed', reason: 'clock_skew' });
    }
    const edge = await verifyResponseSignature(inputOf(valid), resolve, now + SIGNATURE_MAX_CLOCK_SKEW_MS);
    assert.equal(edge.result, 'verified');
  });

  it('eksik başlıklar failed (missing_headers)', async () => {
    for (const field of ['signature', 'keyId', 'timestamp'] as const) {
      const outcome = await verifyResponseSignature({ ...inputOf(valid), [field]: null }, resolve, now);
      assert.deepEqual(outcome, { result: 'failed', reason: 'missing_headers' });
    }
  });

  it('biçim dışı başlıklar failed (invalid_headers)', async () => {
    for (const patch of [{ signature: 'AAAA' }, { signature: '***' }, { keyId: 'XYZ' }, { timestamp: '12a' }]) {
      const outcome = await verifyResponseSignature({ ...inputOf(valid), ...patch }, resolve, now);
      assert.deepEqual(outcome, { result: 'failed', reason: 'invalid_headers' });
    }
  });

  it('anahtar bulunamazsa failed (unknown_key); yanlış anahtar invalid_signature', async () => {
    assert.deepEqual(await verifyResponseSignature(inputOf(valid), () => null, now), { result: 'failed', reason: 'unknown_key' });
    const other = new Uint8Array(Buffer.from(signerFromSeed(Buffer.alloc(32, 7).toString('base64')).publicKey, 'base64'));
    assert.deepEqual(await verifyResponseSignature(inputOf(valid), () => other, now), { result: 'failed', reason: 'invalid_signature' });
  });

  it('farklı yöntem, yol, durum ya da nonce imzayı bozar', async () => {
    for (const patch of [{ method: 'POST' }, { pathAndQuery: '/sdk/v1/subscribers/%24anon%3A3f1c' }, { status: 201 }, { nonce: '' }]) {
      const outcome = await verifyResponseSignature({ ...inputOf(valid), ...patch }, resolve, now);
      assert.equal(outcome.result, 'failed');
    }
  });

  it('computeSigningKeyId 32 bayt olmayan anahtarı reddeder', async () => {
    await assert.rejects(computeSigningKeyId('AAAA'), (e: unknown) => isMonaryoError(e) && e.code === 'configuration_error');
  });
});
