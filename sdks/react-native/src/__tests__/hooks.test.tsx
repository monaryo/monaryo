import { act, renderHook, waitFor } from '@testing-library/react-native';

import { useCustomerInfo, useEntitlement, useOfferings, useOffers } from '../hooks';
import { MonaryoClient } from '../MonaryoClient';
import { createFakeNative, customerInfoJson, nativeError, type FakeNative } from './fakeNative';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

function setup(): { client: MonaryoClient; native: FakeNative } {
  const native = createFakeNative();
  return { client: new MonaryoClient(() => native, 'ios'), native };
}

describe('useCustomerInfo', () => {
  it('yükler, ardından yerel güncellemelerle yenilenir', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    const { result } = await renderHook(() => useCustomerInfo({ client }));
    await waitFor(() => expect(result.current.customerInfo?.appUserId).toBe('user_42'));
    expect(result.current.error).toBeNull();

    await act(() => native.emit(customerInfoJson({ appUserId: 'user_77' })));
    expect(result.current.customerInfo?.appUserId).toBe('user_77');
  });

  it('configure tamamlanana kadar hata üretmeden bekler', async () => {
    const { client, native } = setup();
    const { result } = await renderHook(() => useCustomerInfo({ client }));
    expect(result.current).toMatchObject({ isLoading: true, error: null, customerInfo: null });
    expect(native.getCustomerInfo).not.toHaveBeenCalled();

    await act(async () => {
      await client.configure({ apiKey: API_KEY });
    });
    await waitFor(() => expect(result.current.customerInfo).not.toBeNull());
    expect(result.current.isLoading).toBe(false);
  });

  it('hata durumunu MonaryoError olarak verir ve refresh önbelleği atlar', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    native.getCustomerInfo.mockRejectedValueOnce(nativeError('network_error', 'Ağ hatası'));
    const { result } = await renderHook(() => useCustomerInfo({ client }));
    await waitFor(() => expect(result.current.error?.code).toBe('network_error'));
    expect(result.current.isLoading).toBe(false);

    await act(async () => {
      await result.current.refresh();
    });
    expect(native.getCustomerInfo).toHaveBeenLastCalledWith(true);
    expect(result.current.error).toBeNull();
    expect(result.current.customerInfo).not.toBeNull();
  });

  it('bağlantıyı kaldırınca dinleyiciyi bırakır', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    const { result, unmount } = await renderHook(() => useCustomerInfo({ client }));
    await waitFor(() => expect(result.current.customerInfo).not.toBeNull());
    await unmount();
    expect(() => native.emit(customerInfoJson({ appUserId: 'user_after_unmount' }))).not.toThrow();
  });
});

describe('useEntitlement', () => {
  it('hakkın etkinliğini ve ayrıntısını döndürür', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    const { result } = await renderHook(() => useEntitlement('premium', { client }));
    await waitFor(() => expect(result.current.isActive).toBe(true));
    expect(result.current.entitlement?.productId).toBe('com.acme.premium.annual');

    await act(() => native.emit(customerInfoJson({ entitlements: {} })));
    expect(result.current).toMatchObject({ isActive: false, entitlement: null });
  });

  it('etkin olmayan ya da hiç satın alınmamış hak için false döner', async () => {
    const { client } = setup();
    await client.configure({ apiKey: API_KEY });
    const inactive = await renderHook(() => useEntitlement('pro_tools', { client }));
    const missing = await renderHook(() => useEntitlement('gold', { client }));
    await waitFor(() => expect(inactive.result.current.entitlement).not.toBeNull());
    expect(inactive.result.current.isActive).toBe(false);
    await waitFor(() => expect(missing.result.current.isLoading).toBe(false));
    expect(missing.result.current).toMatchObject({ isActive: false, entitlement: null });
  });
});

describe('useOfferings', () => {
  it('teklifleri yükler ve hatayı raporlar', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    const { result } = await renderHook(() => useOfferings({ client }));
    await waitFor(() => expect(result.current.offerings?.current?.identifier).toBe('default'));

    native.getOfferings.mockRejectedValueOnce(nativeError('store_problem', 'Play hatası'));
    await act(async () => {
      await result.current.refresh();
    });
    expect(result.current.error?.code).toBe('store_error');
    expect(result.current.offerings?.current?.identifier).toBe('default');
  });

  it('yerleşim değişince teklifleri o yerleşimle yeniden yükler', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    const { rerender } = await renderHook(({ placement }: { placement: string | null }) => useOfferings({ client, placement }), {
      initialProps: { placement: null },
    });
    await waitFor(() => expect(native.getOfferings).toHaveBeenLastCalledWith(null));
    await rerender({ placement: 'onboarding' });
    await waitFor(() => expect(native.getOfferings).toHaveBeenLastCalledWith('onboarding'));
  });
});

describe('useOffers', () => {
  it('teklifleri yükler ve ürün kimliği değişince yeniden yükler', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    const { result, rerender } = await renderHook(({ productId }: { productId: string | null }) => useOffers(productId, { client }), {
      initialProps: { productId: null },
    });
    await waitFor(() => expect(result.current.offers).toHaveLength(3));
    expect(native.getOffers).toHaveBeenLastCalledWith(null);

    native.getOffers.mockResolvedValueOnce(JSON.stringify({ offers: [] }));
    await rerender({ productId: 'com.acme.premium.annual' });
    await waitFor(() => expect(result.current.offers).toHaveLength(0));
    expect(native.getOffers).toHaveBeenLastCalledWith('com.acme.premium.annual');
    expect(result.current.error).toBeNull();
  });
});
