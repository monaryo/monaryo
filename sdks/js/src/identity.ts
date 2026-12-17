import { MonaryoError } from './errors.js';

export const ANONYMOUS_PREFIX = '$anon:';
const APP_USER_ID_PATTERN = /^[A-Za-z0-9._:@-]{1,128}$/;
const ANONYMOUS_PATTERN = /^\$anon:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isAnonymousAppUserId(appUserId: string): boolean {
  return appUserId.startsWith(ANONYMOUS_PREFIX);
}

/** Geliştiricinin verdiği kimlik sözleşme bölüm 2'deki kurala uyuyor mu? */
export function isValidAppUserId(appUserId: string): boolean {
  return APP_USER_ID_PATTERN.test(appUserId);
}

/** SDK'nın ürettiği biçimde bir anonim kimlik mi? */
export function isValidAnonymousAppUserId(appUserId: string): boolean {
  return ANONYMOUS_PATTERN.test(appUserId);
}

export function assertAppUserId(appUserId: unknown, { allowAnonymous }: { allowAnonymous: boolean }): string {
  if (typeof appUserId === 'string') {
    if (isValidAppUserId(appUserId)) return appUserId;
    if (allowAnonymous && isValidAnonymousAppUserId(appUserId)) return appUserId;
  }
  throw new MonaryoError({
    code: 'invalid_app_user_id',
    status: 0,
    message: 'Monaryo: appUserId 1–128 karakter olmalı ve yalnız [A-Za-z0-9._:@-] içermeli',
  });
}

interface CryptoLike {
  randomUUID?: () => string;
  getRandomValues?: <T extends ArrayBufferView>(array: T) => T;
}

/** RFC 4122 v4 UUID üretir. Web Crypto yoksa yalnız anonim kimlik için Math.random'a düşer. */
export function uuidV4(): string {
  const crypto = (globalThis as { crypto?: CryptoLike }).crypto;
  if (crypto?.randomUUID) return crypto.randomUUID();
  const bytes = new Uint8Array(16);
  if (crypto?.getRandomValues) {
    crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256);
  }
  bytes[6] = (bytes[6]! & 0x0f) | 0x40;
  bytes[8] = (bytes[8]! & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export function generateAnonymousAppUserId(): string {
  return `${ANONYMOUS_PREFIX}${uuidV4()}`;
}
