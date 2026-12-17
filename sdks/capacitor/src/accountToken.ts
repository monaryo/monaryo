import { MonaryoError, MonaryoErrorCode } from './errors';

// Satın almayı aboneye bağlayan mağaza değerleri (sözleşme 7.6). Yerel SDK'lar bu değerleri her satın almada
// kendisi gönderir; buradaki işlevler gözlemci kipinde satın almayı kendi koduyla yapan uygulamalar içindir.
// SHA-256 eşzamanlı ve bağımlılıksız hesaplanır: Web Crypto her JS çalışma ortamında bulunmaz ve eşzamansızdır.

const K = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be,
  0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa,
  0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85,
  0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
  0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f,
  0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

/** Metni UTF-8 baytlarına çevirir; eşi olmayan vekil (surrogate) kod birimi U+FFFD olarak yazılır. */
function utf8(text: string): number[] {
  const bytes: number[] = [];
  for (let index = 0; index < text.length; index += 1) {
    let point = text.charCodeAt(index);
    if (point >= 0xd800 && point <= 0xdbff) {
      const next = index + 1 < text.length ? text.charCodeAt(index + 1) : 0;
      if (next >= 0xdc00 && next <= 0xdfff) {
        point = 0x10000 + ((point - 0xd800) << 10) + (next - 0xdc00);
        index += 1;
      } else {
        point = 0xfffd;
      }
    } else if (point >= 0xdc00 && point <= 0xdfff) {
      point = 0xfffd;
    }
    if (point < 0x80) {
      bytes.push(point);
    } else if (point < 0x800) {
      bytes.push(0xc0 | (point >> 6), 0x80 | (point & 0x3f));
    } else if (point < 0x10000) {
      bytes.push(0xe0 | (point >> 12), 0x80 | ((point >> 6) & 0x3f), 0x80 | (point & 0x3f));
    } else {
      bytes.push(0xf0 | (point >> 18), 0x80 | ((point >> 12) & 0x3f), 0x80 | ((point >> 6) & 0x3f), 0x80 | (point & 0x3f));
    }
  }
  return bytes;
}

/** Metnin (UTF-8) SHA-256 özeti, 32 bayt (FIPS 180-4). */
export function sha256(text: string): Uint8Array {
  const message = utf8(text);
  const bitLength = message.length * 8;
  // Doldurma: 0x80, sıfırlar ve 64 bitlik büyük uçlu uzunluk; toplam 64 baytın katı olur.
  const paddedLength = (((message.length + 8) >> 6) + 1) << 6;
  const padded = new Uint8Array(paddedLength);
  padded.set(message);
  padded[message.length] = 0x80;
  const view = new DataView(padded.buffer);
  view.setUint32(paddedLength - 8, Math.floor(bitLength / 0x100000000));
  view.setUint32(paddedLength - 4, bitLength >>> 0);

  const state = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  const w = new Uint32Array(64);
  const rotr = (value: number, bits: number) => (value >>> bits) | (value << (32 - bits));
  for (let offset = 0; offset < paddedLength; offset += 64) {
    for (let t = 0; t < 16; t += 1) w[t] = view.getUint32(offset + t * 4);
    for (let t = 16; t < 64; t += 1) {
      const w15 = w[t - 15]!;
      const w2 = w[t - 2]!;
      const s0 = rotr(w15, 7) ^ rotr(w15, 18) ^ (w15 >>> 3);
      const s1 = rotr(w2, 17) ^ rotr(w2, 19) ^ (w2 >>> 10);
      w[t] = (w[t - 16]! + s0 + w[t - 7]! + s1) | 0;
    }
    let [a, b, c, d, e, f, g, h] = state as unknown as [number, number, number, number, number, number, number, number];
    for (let t = 0; t < 64; t += 1) {
      const s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      const ch = (e & f) ^ (~e & g);
      const temp1 = (h + s1 + ch + K[t]! + w[t]!) | 0;
      const s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      const maj = (a & b) ^ (a & c) ^ (b & c);
      const temp2 = (s0 + maj) | 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) | 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) | 0;
    }
    state[0] = (state[0]! + a) | 0;
    state[1] = (state[1]! + b) | 0;
    state[2] = (state[2]! + c) | 0;
    state[3] = (state[3]! + d) | 0;
    state[4] = (state[4]! + e) | 0;
    state[5] = (state[5]! + f) | 0;
    state[6] = (state[6]! + g) | 0;
    state[7] = (state[7]! + h) | 0;
  }
  const digest = new Uint8Array(32);
  const out = new DataView(digest.buffer);
  for (let index = 0; index < 8; index += 1) out.setUint32(index * 4, state[index]!);
  return digest;
}

function hex(bytes: Uint8Array): string {
  let text = '';
  for (const byte of bytes) text += byte.toString(16).padStart(2, '0');
  return text;
}

function requireAppUserId(appUserId: unknown, method: string): string {
  if (typeof appUserId !== 'string' || appUserId.length === 0) {
    throw new MonaryoError({ code: MonaryoErrorCode.InvalidAppUserId, message: `Monaryo: ${method} boş olmayan bir appUserId ister.` });
  }
  return appUserId;
}

/**
 * Bir kullanıcının satın almalarında StoreKit'e verilen `appAccountToken` değeri (sözleşme 7.6): `appUserId`'nin
 * (UTF-8) SHA-256 özetinin ilk 16 baytından üretilen küçük harfli UUID; 7. baytın üst dört biti `0101` (sürüm 5),
 * 9. baytın üst iki biti `10` yapılır.
 *
 * SDK bunu her satın almada kendisi gönderir. Gözlemci kipinde satın almayı kendi StoreKit kodunuzla yapıyorsanız aynı
 * değeri `Product.PurchaseOption.appAccountToken(_:)` ile verin; böylece uygulama dışında tamamlanan satın almalar
 * mağaza bildirimiyle doğru aboneye yazılır. Kimlik, SDK'nın kullandığı kimlikle (bkz. `getAppUserId()`) aynı olmalıdır.
 *
 * @throws {MonaryoError} `appUserId` boş ya da metin değilse `invalid_app_user_id`.
 */
export function appAccountToken(appUserId: string): string {
  const bytes = sha256(requireAppUserId(appUserId, 'appAccountToken')).slice(0, 16);
  bytes[6] = (bytes[6]! & 0x0f) | 0x50;
  bytes[8] = (bytes[8]! & 0x3f) | 0x80;
  const text = hex(bytes);
  return `${text.slice(0, 8)}-${text.slice(8, 12)}-${text.slice(12, 16)}-${text.slice(16, 20)}-${text.slice(20)}`;
}

/**
 * Bir kullanıcının satın almalarında Play Billing'e verilen `obfuscatedAccountId` değeri (sözleşme 7.6):
 * `appUserId`'nin (UTF-8) SHA-256 özeti, 64 küçük harfli onaltılık karakter.
 *
 * SDK bunu her satın almada kendisi gönderir. Gözlemci kipinde satın almayı kendi Play Billing kodunuzla yapıyorsanız
 * aynı değeri `BillingFlowParams.Builder.setObfuscatedAccountId(...)` ile verin.
 *
 * @throws {MonaryoError} `appUserId` boş ya da metin değilse `invalid_app_user_id`.
 */
export function obfuscatedAccountId(appUserId: string): string {
  return hex(sha256(requireAppUserId(appUserId, 'obfuscatedAccountId')));
}
