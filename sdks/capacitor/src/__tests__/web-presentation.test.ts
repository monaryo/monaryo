import { MemoryStorage, renderCustomerCenter, renderPaywall } from '@monaryo/sdk';
import type { RenderCustomerCenterOptions, RenderPaywallOptions } from '@monaryo/sdk';

import { MonaryoClient } from '../MonaryoClient';
import { MonaryoWeb } from '../web';
import customerInfoFixture from './fixtures/customerInfo.json';

// DOM çizicileri @monaryo/sdk'nın kendi testlerinde doğrulanır; burada kaplama ve sonuç eşlemesi sınanır.
jest.mock('@monaryo/sdk', () => ({
  ...jest.requireActual<object>('@monaryo/sdk'),
  renderPaywall: jest.fn(),
  renderCustomerCenter: jest.fn(),
}));

const mockedRenderPaywall = renderPaywall as jest.MockedFunction<typeof renderPaywall>;
const mockedRenderCustomerCenter = renderCustomerCenter as jest.MockedFunction<typeof renderCustomerCenter>;

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

/** Kaplamanın kullandığı DOM yüzeyinin en küçük sahte uygulaması. */
class FakeElement {
  readonly attributes = new Map<string, string>();
  readonly children: FakeElement[] = [];
  // Gerçek CSSStyleDeclaration'da tanımsız özellik boş metindir.
  readonly style: Record<string, string> = { overflow: '', cssText: '' };
  parent: FakeElement | null = null;
  className = '';
  tabIndex = 0;
  focused = 0;

  constructor(
    readonly tagName: string,
    private readonly owner: FakeDocument,
  ) {}

  setAttribute(name: string, value: string): void {
    this.attributes.set(name, value);
  }

  appendChild(child: FakeElement): FakeElement {
    child.parent = this;
    this.children.push(child);
    return child;
  }

  remove(): void {
    if (!this.parent) return;
    this.parent.children.splice(this.parent.children.indexOf(this), 1);
    this.parent = null;
  }

  focus(): void {
    this.focused += 1;
    this.owner.activeElement = this;
  }
}

class FakeDocument {
  readonly body = new FakeElement('body', this);
  activeElement: FakeElement | null = null;

  createElement(tagName: string): FakeElement {
    return new FakeElement(tagName, this);
  }
}

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

function handler(input: string): Response {
  const url = new URL(input);
  if (url.pathname.startsWith('/sdk/v1/subscribers/')) return json(200, { subscriber: { ...customerInfoFixture, appUserId: 'user_42' } });
  if (url.pathname === '/sdk/v1/offerings') {
    return json(200, {
      currentOfferingId: 'default',
      offerings: [
        { identifier: 'default', description: '', metadata: {}, packages: [{ identifier: '$annual', platformProductIds: { apple: 'com.acme.premium.annual' }, products: { web: webPrice } }] },
        { identifier: 'spring', description: '', metadata: {}, packages: [] },
      ],
    });
  }
  return json(404, { status: 404, code: 'not_found', title: 'Not Found', detail: '', trace_id: 't' });
}

let doc: FakeDocument;
let webPrice: object | null = null;

async function setup(useTestStore = false): Promise<MonaryoClient> {
  const web = new MonaryoWeb({ fetch: async (input: string) => handler(input), storage: new MemoryStorage() });
  const client = new MonaryoClient(web, 'web');
  await client.configure({ apiKey: API_KEY, appUserId: 'user_42', baseUrl: 'http://localhost:8080', entitlementVerification: 'disabled', useTestStore });
  return client;
}

function overlay(): FakeElement | undefined {
  return doc.body.children[0];
}

/** Çizicinin aldığı seçenekleri, çizim çağrısı yapılınca döndürür. */
async function renderedPaywallOptions(): Promise<{ options: RenderPaywallOptions; container: FakeElement; destroy: jest.Mock }> {
  for (let attempt = 0; attempt < 50 && mockedRenderPaywall.mock.calls.length === 0; attempt += 1) await new Promise((r) => setTimeout(r, 0));
  const [container, , options] = mockedRenderPaywall.mock.calls[0]!;
  const destroy = (mockedRenderPaywall.mock.results[0]!.value as { destroy: jest.Mock }).destroy;
  return { options: options!, container: container as unknown as FakeElement, destroy };
}

beforeEach(() => {
  webPrice = null;
  doc = new FakeDocument();
  (globalThis as { document?: unknown }).document = doc;
  mockedRenderPaywall.mockReset().mockImplementation(() => ({ destroy: jest.fn(), selectPackage: jest.fn(), selectedPackageId: '$annual', locale: 'tr' }));
  mockedRenderCustomerCenter.mockReset().mockImplementation(() => ({ destroy: jest.fn(), refresh: jest.fn(), model: {} as never }));
});

afterEach(() => {
  delete (globalThis as { document?: unknown }).document;
});

describe('web presentPaywall (kaplama)', () => {
  it('geçerli teklifi erişilebilir bir kaplamada çizer; kapatınca cancelled döner ve kaplamayı kaldırır', async () => {
    const client = await setup();
    const pending = client.presentPaywall();
    const { options, container, destroy } = await renderedPaywallOptions();
    expect(mockedRenderPaywall.mock.calls[0]![1].identifier).toBe('default');
    const root = overlay()!;
    expect(root.attributes.get('role')).toBe('dialog');
    expect(root.attributes.get('aria-modal')).toBe('true');
    expect(root.focused).toBe(1);
    expect(container.parent).toBe(root);
    expect(doc.body.style.overflow).toBe('hidden');
    expect(options.purchaseWithTestStore).toBe(false);

    options.onClose!();
    await expect(pending).resolves.toEqual({ result: 'cancelled' });
    expect(destroy).toHaveBeenCalledTimes(1);
    expect(doc.body.children).toHaveLength(0);
    expect(doc.body.style.overflow).toBe('');
  });

  it('Web fiyatı yokken CTA sonucu store_not_available hatasıdır; geri yükleme sunucudan yeniler', async () => {
    const client = await setup();
    const first = client.presentPaywall({ offeringId: 'spring' });
    const { options } = await renderedPaywallOptions();
    expect(mockedRenderPaywall.mock.calls[0]![1].identifier).toBe('spring');
    options.onPurchase!('$annual');
    const result = await first;
    expect(result.result).toBe('error');
    expect(result.error?.code).toBe('store_not_available');

    mockedRenderPaywall.mockClear();
    const second = client.presentPaywall();
    const next = await renderedPaywallOptions();
    next.options.onRestore!();
    await expect(second).resolves.toMatchObject({ result: 'restored', customerInfo: { appUserId: 'user_42' } });
  });

  it('Test Store açıkken satın almayı @monaryo/sdk çizicisine bırakır ve sonucu purchased olarak döndürür', async () => {
    const client = await setup(true);
    const pending = client.presentPaywall();
    const { options } = await renderedPaywallOptions();
    expect(options.purchaseWithTestStore).toBe(true);
    expect(options.onPurchase).toBeUndefined();
    expect(options.onRestore).toBeUndefined();
    options.onPurchaseCompleted!({
      customerInfo: { ...customerInfoFixture, appUserId: 'user_42', verification: 'notRequested' } as never,
      productIdentifier: 'com.acme.premium.annual',
      transaction: {} as never,
    });
    // İkinci bildirim yok sayılır (sonuç bir kez verilir).
    options.onClose!();
    await expect(pending).resolves.toMatchObject({ result: 'purchased', customerInfo: { appUserId: 'user_42' } });
  });

  it('web fiyatı varsa ödemeyi çiziciye bırakır ve seçenekleri iletir', async () => {
    webPrice = { productId: 'premium_annual', provider: 'stripe', priceMicros: 59990000, currency: 'USD', period: 'P1Y', trialPeriod: null };
    const client = await setup();
    const pending = client.presentPaywall({ web: { checkout: 'popup' } });
    const { options } = await renderedPaywallOptions();
    expect(options.onPurchase).toBeUndefined();
    expect(options.onRestore).toBeUndefined();
    expect(options.purchaseOptions).toEqual({ checkout: 'popup' });
    expect(mockedRenderPaywall.mock.calls[0]![1].packages[0]!.webProduct?.priceMicros).toBe(59990000);
    options.onClose!();
    await expect(pending).resolves.toEqual({ result: 'cancelled' });
  });

  it('çizim hatasını error sonucuna, bilinmeyen teklifi paywall_not_available sonucuna çevirir', async () => {
    const client = await setup();
    mockedRenderPaywall.mockImplementationOnce(() => {
      throw Object.assign(new Error('paywall yok'), { name: 'MonaryoError', code: 'paywall_not_found', status: 0 });
    });
    const failed = await client.presentPaywall();
    expect(failed.result).toBe('error');
    expect(doc.body.children).toHaveLength(0);
    const missing = await client.presentPaywall({ offeringId: 'yok' });
    expect(missing.error?.code).toBe('paywall_not_available');
  });
});

describe('web presentCustomerCenter (kaplama)', () => {
  it('seçenekleri iletir; geri yükleme yapıldıysa kapanışta restored döner', async () => {
    const client = await setup();
    const getWebManagementUrl = async () => 'https://billing.example.com';
    const pending = client.presentCustomerCenter({ supportEmail: 'destek@ornek.com', locale: 'tr-TR', getWebManagementUrl });
    for (let attempt = 0; attempt < 50 && mockedRenderCustomerCenter.mock.calls.length === 0; attempt += 1) await new Promise((r) => setTimeout(r, 0));
    const options = mockedRenderCustomerCenter.mock.calls[0]![1] as RenderCustomerCenterOptions;
    expect(options).toMatchObject({ supportEmail: 'destek@ornek.com', supportUrl: undefined, locale: 'tr-TR', getWebManagementUrl });
    options.onRestoreCompleted!({ ...customerInfoFixture, appUserId: 'user_42', verification: 'notRequested' } as never);
    options.onClose!();
    await expect(pending).resolves.toMatchObject({ result: 'restored', customerInfo: { appUserId: 'user_42' } });
    expect(doc.body.children).toHaveLength(0);
  });

  it('geri yükleme yapılmadan kapatılırsa cancelled döner', async () => {
    const client = await setup();
    const pending = client.presentCustomerCenter();
    for (let attempt = 0; attempt < 50 && mockedRenderCustomerCenter.mock.calls.length === 0; attempt += 1) await new Promise((r) => setTimeout(r, 0));
    (mockedRenderCustomerCenter.mock.calls[0]![1] as RenderCustomerCenterOptions).onClose!();
    await expect(pending).resolves.toEqual({ result: 'cancelled' });
  });
});
