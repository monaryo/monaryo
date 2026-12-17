// Web ürünleri (sözleşme 3.11.1): fiyat ve dönem biçimlendirme, paywall metinleri. Fiyat her zaman sunucunun
// sağlayıcıdan okuduğu değerdir; istemci fiyat üretmez ve göndermez.
import type { PaywallPackagePrice } from './paywall-model.js';
import type { Offering, Offerings, Package, Store, StoreProduct, WebProduct } from './types.js';

/** Web ödemesiyle (sözleşme 3.11) oluşan mağaza değerleri. */
export const WEB_STORES: readonly Store[] = ['stripe', 'paddle', 'iyzico'];

/** İşlem bir web ödeme sağlayıcısından mı geldi? */
export function isWebStore(store: string): boolean {
  return (WEB_STORES as readonly string[]).includes(store);
}

type PeriodUnit = 'day' | 'week' | 'month' | 'year';

const PERIOD_UNITS: Readonly<Record<string, PeriodUnit>> = { D: 'day', W: 'week', M: 'month', Y: 'year' };

/** Tek birimli ISO 8601 dönemini çözer (`P1M`, `P7D` …); tanınmayan biçimde `null`. */
export function parseIsoPeriod(period: string | null | undefined): { count: number; unit: PeriodUnit } | null {
  const match = /^P(\d{1,4})([DWMY])$/.exec(period ?? '');
  if (!match) return null;
  const count = Number(match[1]);
  return count > 0 ? { count, unit: PERIOD_UNITS[match[2]!]! } : null;
}

/** Deneme süresi gün olarak (`P1W` → 7, `P1M` → 30); deneme yoksa 0. */
export function trialDaysOf(trialPeriod: string | null | undefined): number {
  const period = parseIsoPeriod(trialPeriod);
  if (!period) return 0;
  const days: Record<PeriodUnit, number> = { day: 1, week: 7, month: 30, year: 365 };
  return period.count * days[period.unit];
}

/** Tutarı (`birim × 1.000.000`) yerel biçimde yazar; ör. `tr` için `₺399,99`. */
export function formatWebPrice(priceMicros: number, currency: string, locale?: string | readonly string[]): string {
  const amount = priceMicros / 1_000_000;
  for (const tag of [locale as string | string[] | undefined, undefined]) {
    try {
      return new Intl.NumberFormat(tag, { style: 'currency', currency }).format(amount);
    } catch {
      // Geçersiz dil etiketi ya da para birimi: önce cihaz yereliyle, sonra düz metinle yazılır.
    }
  }
  return `${amount.toFixed(2)} ${currency}`;
}

/** Süre metni: tek birimde `ay`, `month`; çoğul sürede `3 ay`, `3 months`. `withCount` tek birimde de sayıyı yazar. */
function formatPeriod(period: { count: number; unit: PeriodUnit }, locale: string, withCount = false): string {
  try {
    const parts = new Intl.NumberFormat(locale, { style: 'unit', unit: period.unit, unitDisplay: 'long' }).formatToParts(period.count);
    if (period.count === 1 && !withCount) {
      const unit = parts.find((part) => part.type === 'unit')?.value;
      if (unit) return unit;
    }
    return parts.map((part) => part.value).join('');
  } catch {
    return period.count === 1 && !withCount ? period.unit : `${period.count} ${period.unit}${period.count > 1 ? 's' : ''}`;
  }
}

/** Paketin `StoreProduct` karşılığı. Sunucu ürün adı göndermediğinden başlık ürün kimliğidir. */
function webStoreProduct(web: WebProduct, locale: string | readonly string[] | undefined): StoreProduct {
  return {
    identifier: web.productId,
    title: web.productId,
    description: '',
    price: web.priceMicros / 1_000_000,
    priceMicros: web.priceMicros,
    currency: web.currency,
    displayPrice: formatWebPrice(web.priceMicros, web.currency, locale),
    subscriptionPeriod: web.period,
    isTestStoreProduct: false,
  };
}

/** Web fiyatı olan paketlere `product` ekler; diğer paketler aynen kalır. Girdi değiştirilmez. */
export function applyWebProducts(offerings: Offerings, locale?: string | readonly string[]): Offerings {
  const present = (pkg: Package): Package => (pkg.webProduct ? { ...pkg, product: webStoreProduct(pkg.webProduct, locale) } : pkg);
  if (!Object.values(offerings.all).some((offering) => offering.packages.some((pkg) => pkg.webProduct))) return offerings;
  const all: Record<string, Offering> = {};
  for (const [id, offering] of Object.entries(offerings.all)) all[id] = { ...offering, packages: offering.packages.map(present) };
  return { ...offerings, all, current: offerings.currentOfferingId !== null ? (all[offerings.currentOfferingId] ?? null) : null };
}

/** Web ürünlerinden paywall'un fiyat metinlerini üretir (paket kimliği → metinler). */
export function webPaywallPrices(offering: Offering, locale: string): Record<string, PaywallPackagePrice> {
  const prices: Record<string, PaywallPackagePrice> = {};
  for (const pkg of offering.packages) {
    const web = pkg.webProduct;
    if (!web) continue;
    const period = parseIsoPeriod(web.period);
    const price: PaywallPackagePrice = {
      price: formatWebPrice(web.priceMicros, web.currency, locale),
      period: period ? formatPeriod(period, locale) : '',
    };
    if (period) {
      price.productName = formatPeriod(period, locale, true);
      const months = period.unit === 'year' ? period.count * 12 : period.unit === 'month' ? period.count : 0;
      // Aylık pakette karşılık fiyatın kendisidir; yinelenmez.
      if (months > 1) {
        const month = formatPeriod({ count: 1, unit: 'month' }, locale);
        price.pricePerMonth = `${formatWebPrice(Math.round(web.priceMicros / months), web.currency, locale)}/${month}`;
      }
    }
    const trialDays = trialDaysOf(web.trialPeriod);
    if (trialDays > 0) price.trialDays = trialDays;
    prices[pkg.identifier] = price;
  }
  return prices;
}
