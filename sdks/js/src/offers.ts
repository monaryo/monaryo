// Mağaza teklifleri için web yardımcıları (sözleşme 3.8). Web'de mağaza satın alması olmadığından yalnız teklif
// kodlarının kullanım adresi anlamlıdır.
import type { StoreOffer } from './types.js';

function isHttpsUrl(value: string): boolean {
  try {
    return new URL(value).protocol === 'https:';
  } catch {
    return false;
  }
}

/**
 * Teklif kodunun kullanım adresi: `redemptionUrl` (yalnız `https`), Google teklifinde yoksa
 * `https://play.google.com/redeem?code=<kod>`. Teklif `offer_code` değilse ya da adres kurulamıyorsa `null`.
 */
export function offerRedemptionUrl(offer: StoreOffer): string | null {
  if (!offer || offer.kind !== 'offer_code') return null;
  if (offer.redemptionUrl && isHttpsUrl(offer.redemptionUrl)) return offer.redemptionUrl;
  if (offer.store === 'google' && offer.code) return `https://play.google.com/redeem?code=${encodeURIComponent(offer.code)}`;
  return null;
}
