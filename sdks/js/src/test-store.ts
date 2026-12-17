// Test Store (sözleşme 3.9): web'in tek gerçek satın alma yolu. Paketler fiyatsız Test Store ürünleriyle sunulur.
import type { Offering, Offerings, Package, PlatformProductIds, StoreProduct } from './types.js';

const TEST_STORE_PERIODS: Readonly<Record<string, string>> = {
  $annual: 'P1Y',
  $six_month: 'P6M',
  $three_month: 'P3M',
  $two_month: 'P2M',
  $monthly: 'P1M',
  $weekly: 'P1W',
};

/**
 * Test Store ürün kimliği: Apple kimliği, yoksa Google kimliğinin `productId` kısmı (`:` öncesi). Sunucu Test Store
 * işlemini aynı kimlikle tanımlı Apple/Google ürününün haklarına bağlar. İkisi de yoksa `null`.
 */
export function testStoreProductId(ids: PlatformProductIds): string | null {
  const apple = ids['apple'];
  if (typeof apple === 'string' && apple !== '') return apple;
  const google = ids['google'];
  if (typeof google !== 'string' || google === '') return null;
  const separator = google.indexOf(':');
  return separator > 0 ? google.slice(0, separator) : google;
}

/** Hazır paket kimliğinden Test Store abonelik dönemi; ömür boyu ve özel paketlerde `null` (sunucu varsayılanı). */
export function testStorePeriod(packageIdentifier: string): string | null {
  return TEST_STORE_PERIODS[packageIdentifier] ?? null;
}

function testStorePackage(pkg: Package): Package | null {
  const identifier = testStoreProductId(pkg.platformProductIds);
  if (identifier === null) return null;
  const product: StoreProduct = {
    identifier,
    title: identifier,
    description: '',
    price: null,
    priceMicros: null,
    currency: null,
    displayPrice: null,
    subscriptionPeriod: testStorePeriod(pkg.identifier),
    isTestStoreProduct: true,
  };
  return { ...pkg, product };
}

/**
 * Teklif paketlerine Test Store ürününü ekler; ürün kimliği çözülemeyen paketler atlanır (sözleşme 7: mağazada
 * bulunamayan paketler atlanır). Girdi değiştirilmez.
 */
export function applyTestStoreProducts(offerings: Offerings): Offerings {
  const all: Record<string, Offering> = {};
  for (const [id, offering] of Object.entries(offerings.all)) {
    all[id] = { ...offering, packages: offering.packages.map(testStorePackage).filter((pkg): pkg is Package => pkg !== null) };
  }
  const result: Offerings = {
    ...offerings,
    all,
    current: offerings.currentOfferingId !== null ? (all[offerings.currentOfferingId] ?? null) : null,
  };
  return result;
}
