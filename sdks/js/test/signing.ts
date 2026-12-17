// İmzalı yanıt testleri için Ed25519 imzalayıcı (yalnız testte node:crypto kullanılır).
import { createHash, createPrivateKey, createPublicKey, generateKeyPairSync, sign, type KeyObject } from 'node:crypto';
import { readFileSync } from 'node:fs';
import type { RecordedCall } from './helpers.ts';

const PKCS8_ED25519_PREFIX = Buffer.from('302e020100300506032b657004220420', 'hex');

export interface TestSigner {
  privateKey: KeyObject;
  /** Standart base64, 32 bayt. */
  publicKey: string;
  keyId: string;
}

function signerFrom(privateKey: KeyObject): TestSigner {
  const raw = createPublicKey(privateKey).export({ format: 'der', type: 'spki' }).subarray(-32);
  return { privateKey, publicKey: raw.toString('base64'), keyId: createHash('sha256').update(raw).digest('hex').slice(0, 16) };
}

/** Sözleşme test vektörlerindeki tohumdan imzalayıcı. */
export function signerFromSeed(seedBase64: string): TestSigner {
  const der = Buffer.concat([PKCS8_ED25519_PREFIX, Buffer.from(seedBase64, 'base64')]);
  return signerFrom(createPrivateKey({ key: der, format: 'der', type: 'pkcs8' }));
}

/** Rastgele yeni anahtar (döndürme testleri). */
export function randomSigner(): TestSigner {
  return signerFrom(generateKeyPairSync('ed25519').privateKey);
}

export function signatureVectors(): any {
  return JSON.parse(readFileSync(new URL('../../../contracts/examples/sdk-signature-v1.vectors.json', import.meta.url), 'utf8'));
}

export interface SignOptions {
  /** Varsayılan `Date.now()`. */
  timestamp?: number;
  /** İletiye istekteki yerine bu nonce konur (yeniden oynatma). */
  nonce?: string;
  /** İmzadan sonra gövdeyi değiştirir. */
  tamperedBody?: string;
  /** Başlıklardan hangileri gönderilmez. */
  omit?: Array<'signature' | 'keyId' | 'timestamp'>;
  /** Yanıtta bildirilen anahtar kimliği (imzalayanınkinden farklı olabilir). */
  keyId?: string;
}

/** Sunucunun yaptığı gibi yanıtı imzalar: ileti isteğin nonce'u, yöntemi ve tam yoluyla kurulur. */
export function signedJson(signer: TestSigner, call: RecordedCall, status: number, body: unknown, options: SignOptions = {}): Response {
  const text = body === undefined ? '' : JSON.stringify(body);
  const url = new URL(call.url);
  const timestamp = String(options.timestamp ?? Date.now());
  const keyId = options.keyId ?? signer.keyId;
  const nonce = options.nonce ?? call.headers['x-monaryo-nonce'] ?? '';
  const message = [
    'monaryo-sdk-signature-v1',
    keyId,
    nonce,
    `${call.method} ${url.pathname}${url.search}`,
    String(status),
    timestamp,
    createHash('sha256').update(text).digest('hex'),
  ].join('\n');
  const signature = sign(null, Buffer.from(message), signer.privateKey).toString('base64');
  const headers: Record<string, string> = { 'content-type': 'application/json' };
  const omit = new Set(options.omit ?? []);
  if (!omit.has('signature')) headers['x-monaryo-signature'] = signature;
  if (!omit.has('keyId')) headers['x-monaryo-signature-key-id'] = keyId;
  if (!omit.has('timestamp')) headers['x-monaryo-signature-timestamp'] = timestamp;
  return new Response(options.tamperedBody ?? (status === 204 ? null : text), { status, headers });
}
