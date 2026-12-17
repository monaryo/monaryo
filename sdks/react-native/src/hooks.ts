import { useCallback, useEffect, useRef, useState } from 'react';

import { fromNativeError, MonaryoErrorCode, type MonaryoError } from './errors';
import type { MonaryoClient } from './MonaryoClient';
import type { CustomerInfo, EntitlementInfo, Offerings, StoreOffer } from './types';

/** Hook'ların ortak seçenekleri. */
export interface MonaryoHookOptions {
  /** Varsayılan `Monaryo` örneği yerine kullanılacak istemci (test ya da çoklu örnek için). */
  client?: MonaryoClient;
}

interface AsyncState<T> {
  data: T | null;
  isLoading: boolean;
  error: MonaryoError | null;
}

type Outcome<T> = { id: number; value: T } | { id: number; error: MonaryoError };

let defaultClient: MonaryoClient | null = null;

/** Varsayılan istemciyi bağlar; `index.ts` tarafından bir kez çağrılır. */
export function bindDefaultClient(client: MonaryoClient): void {
  defaultClient = client;
}

function resolveClient(options?: MonaryoHookOptions): MonaryoClient {
  const client = options?.client ?? defaultClient;
  if (!client) throw new Error('Monaryo: varsayılan istemci bağlanmadı.');
  return client;
}

/**
 * Ortak yükleme mantığı. `configure` henüz tamamlanmadıysa hata üretmez, yükleniyor durumunda kalır
 * ve yapılandırma bittiğinde yükler (çocuk bileşenlerin efektleri ebeveyndeki `configure`'dan önce çalışır).
 */
// Yükleyiciler modül düzeyinde tanımlıdır; böylece hook bağımlılıkları kararlı kalır.
const loadCustomerInfo = (client: MonaryoClient, force: boolean) => client.getCustomerInfo({ forceRefresh: force });

function useMonaryoResource<T>(
  client: MonaryoClient,
  load: (client: MonaryoClient, force: boolean) => Promise<T>,
  initial: T | null,
): AsyncState<T> & { refresh: () => Promise<void>; setData: (value: T) => void } {
  const [state, setState] = useState<AsyncState<T>>({ data: initial, isLoading: initial === null, error: null });
  const mounted = useRef(true);
  const requestId = useRef(0);

  // Yükleme sonucu durumdan ayrı üretilir; durum yalnız promise geri çağrısında güncellenir.
  const fetchOutcome = useCallback(
    async (force: boolean): Promise<Outcome<T> | null> => {
      // Yapılandırma bekleniyorsa `onConfigured` tetiklendiğinde yeniden denenir.
      if (!client.isConfigured()) return null;
      const id = ++requestId.current;
      try {
        return { id, value: await load(client, force) };
      } catch (error) {
        const monaryoError = fromNativeError(error);
        return monaryoError.code === MonaryoErrorCode.NotConfigured ? null : { id, error: monaryoError };
      }
    },
    [client, load],
  );

  const applyOutcome = useCallback((outcome: Outcome<T> | null) => {
    // Bileşen kaldırıldıysa ya da daha yeni bir istek varsa eski sonuç yok sayılır.
    if (!outcome || !mounted.current || outcome.id !== requestId.current) return;
    if ('error' in outcome) {
      const { error } = outcome;
      setState((previous) => ({ ...previous, isLoading: false, error }));
    } else {
      setState({ data: outcome.value, isLoading: false, error: null });
    }
  }, []);

  useEffect(() => {
    mounted.current = true;
    void fetchOutcome(false).then(applyOutcome);
    const unsubscribe = client.onConfigured(() => {
      void fetchOutcome(false).then(applyOutcome);
    });
    return () => {
      mounted.current = false;
      unsubscribe();
    };
  }, [client, fetchOutcome, applyOutcome]);

  const refresh = useCallback(async () => {
    if (!client.isConfigured()) return;
    setState((previous) => ({ ...previous, isLoading: true }));
    applyOutcome(await fetchOutcome(true));
  }, [client, fetchOutcome, applyOutcome]);

  const setData = useCallback((value: T) => {
    if (mounted.current) setState({ data: value, isLoading: false, error: null });
  }, []);

  return { ...state, refresh, setData };
}

export interface UseCustomerInfoResult {
  /** Bilinen son abone bilgisi; ilk yüklemede `null`. */
  customerInfo: CustomerInfo | null;
  isLoading: boolean;
  error: MonaryoError | null;
  /** Önbelleği atlayarak sunucudan yeniden yükler. */
  refresh: () => Promise<void>;
}

/** Abone bilgisini yükler ve her değişiklikte (satın alma, yenileme, giriş/çıkış) günceller. */
export function useCustomerInfo(options?: MonaryoHookOptions): UseCustomerInfoResult {
  const client = resolveClient(options);
  const { data, isLoading, error, refresh, setData } = useMonaryoResource<CustomerInfo>(
    client,
    loadCustomerInfo,
    client.getCachedCustomerInfo(),
  );

  useEffect(() => client.addCustomerInfoUpdateListener(setData), [client, setData]);

  return { customerInfo: data, isLoading, error, refresh };
}

export interface UseOfferingsResult {
  offerings: Offerings | null;
  isLoading: boolean;
  error: MonaryoError | null;
  /** Teklifleri yeniden yükler. */
  refresh: () => Promise<void>;
}

/** `useOfferings` seçenekleri. */
export interface UseOfferingsOptions extends MonaryoHookOptions {
  /** Konsoldaki yerleşim (placement) anahtarı; `offerings.current` o yerleşimin teklifi olur. */
  placement?: string | null;
}

/** Teklifleri yerel mağaza fiyatlarıyla yükler; `placement` değişince yeniden yükler. */
export function useOfferings(options?: UseOfferingsOptions): UseOfferingsResult {
  const client = resolveClient(options);
  const placement = options?.placement ?? null;
  const load = useCallback((target: MonaryoClient) => target.getOfferings({ placement }), [placement]);
  const { data, isLoading, error, refresh } = useMonaryoResource<Offerings>(client, load, null);
  return { offerings: data, isLoading, error, refresh };
}

export interface UseOffersResult {
  /** Etkin teklifler ve abonenin uygunluğu; ilk yüklemede `null`. */
  offers: readonly StoreOffer[] | null;
  isLoading: boolean;
  error: MonaryoError | null;
  /** Teklifleri yeniden yükler. */
  refresh: () => Promise<void>;
}

/**
 * Teklifleri (`getOffers`, sözleşme 3.8) yükler; `productId` değişince yeniden yükler.
 *
 * ```tsx
 * const { offers } = useOffers('com.acme.premium.annual');
 * ```
 */
export function useOffers(productId?: string | null, options?: MonaryoHookOptions): UseOffersResult {
  const client = resolveClient(options);
  const id = productId ?? null;
  const load = useCallback((target: MonaryoClient) => target.getOffers(id), [id]);
  const { data, isLoading, error, refresh } = useMonaryoResource<StoreOffer[]>(client, load, null);
  return { offers: data, isLoading, error, refresh };
}

export interface UseEntitlementResult {
  /** Hak şu anda etkin mi? Bilgi yüklenene kadar `false`. */
  isActive: boolean;
  /** Hakkın ayrıntıları; hiç satın alınmadıysa `null`. */
  entitlement: EntitlementInfo | null;
  isLoading: boolean;
  error: MonaryoError | null;
  refresh: () => Promise<void>;
}

/**
 * Tek bir hakkın durumunu izler.
 *
 * ```tsx
 * const { isActive, isLoading } = useEntitlement('premium');
 * ```
 */
export function useEntitlement(identifier: string, options?: MonaryoHookOptions): UseEntitlementResult {
  const { customerInfo, isLoading, error, refresh } = useCustomerInfo(options);
  const entitlement = customerInfo?.entitlements[identifier] ?? null;
  return { isActive: entitlement?.isActive === true, entitlement, isLoading, error, refresh };
}
