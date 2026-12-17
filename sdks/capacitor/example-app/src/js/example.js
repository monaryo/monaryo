import { Monaryo, isMonaryoError } from '@monaryo/capacitor';

const status = document.getElementById('status');
const output = document.getElementById('output');
const packages = document.getElementById('packages');

function show(info) {
  const active = Object.keys(info.activeEntitlements);
  const verification = info.verification === 'failed' ? ' (yanıt imzası doğrulanamadı)' : '';
  status.textContent = (active.length > 0 ? `Etkin haklar: ${active.join(', ')}` : 'Etkin hak yok') + verification;
  output.textContent = JSON.stringify(info, null, 2);
}

function report(error) {
  if (isMonaryoError(error) && error.userCancelled) {
    status.textContent = 'Satın alma iptal edildi.';
    return;
  }
  if (isMonaryoError(error) && error.code === 'payment_pending') {
    status.textContent = 'Ödeme onay bekliyor; tamamlanınca haklar kendiliğinden güncellenir.';
    return;
  }
  if (isMonaryoError(error) && error.code === 'buyer_required') {
    status.textContent = `Ödeme sağlayıcısı alıcı bilgisi istiyor: ${Object.keys(error.fields).join(', ')}`;
    return;
  }
  const code = isMonaryoError(error) ? error.code : 'unknown_error';
  const trace = isMonaryoError(error) && error.traceId ? ` (trace_id: ${error.traceId})` : '';
  status.textContent = `Hata: ${code}${trace}`;
  console.error(error);
}

async function renderOfferings() {
  const offerings = await Monaryo.getOfferings();
  packages.replaceChildren();
  const current = offerings.current;
  if (!current || current.availablePackages.length === 0) {
    packages.textContent =
      Monaryo.getPlatform() === 'web' ? "Web fiyatı olan paket yok; konsolda ödeme sağlayıcısını bağlayıp fiyatı eşleyin." : 'Mağazada gösterilecek paket bulunamadı.';
    return;
  }
  for (const pkg of current.availablePackages) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'package';
    button.innerHTML = `<span></span><strong></strong>`;
    button.querySelector('span').textContent = pkg.product.title || pkg.identifier;
    // Test Store ürününün fiyatı yoktur; dönemi gösterilir.
    button.querySelector('strong').textContent = pkg.product.hasPrice ? pkg.product.priceString : `Test Store ${pkg.product.subscriptionPeriod ?? ''}`.trim();
    button.addEventListener('click', async () => {
      try {
        // Web'de ödeme sayfası yeni pencerede açılır; engellenirse aynı sekme kullanılır. iOS/Android'de yok sayılır.
        const result = await Monaryo.purchasePackage(pkg, { web: { checkout: 'popup' } });
        show(result.customerInfo);
      } catch (error) {
        report(error);
      }
    });
    packages.append(button);
  }
}

async function start() {
  const apiKey = import.meta.env.VITE_MONARYO_API_KEY;
  if (!apiKey) {
    status.textContent = '.env.local dosyasına VITE_MONARYO_API_KEY (mpk_) yazın ve yeniden derleyin.';
    return;
  }
  Monaryo.addCustomerInfoUpdateListener(show);
  await Monaryo.configure({
    apiKey,
    baseUrl: import.meta.env.VITE_MONARYO_BASE_URL || null,
    useTestStore: import.meta.env.VITE_MONARYO_USE_TEST_STORE === 'true',
  });
  show(await Monaryo.getCustomerInfo());
  // Ödeme sayfasından dönüldüyse sonuç sunucudan okunur; dönüş adresi tek başına başarı sayılmaz.
  const resumed = await Monaryo.resumeCheckout();
  if (resumed?.purchase) show(resumed.purchase.customerInfo);
  else if (resumed?.status === 'pending') status.textContent = 'Yarım kalan bir ödeme var; tamamlanınca haklar güncellenir.';
  await renderOfferings();
}

const presentationMessages = {
  purchased: 'Satın alma tamamlandı.',
  restored: 'Satın alımlar geri yüklendi.',
  cancelled: 'Ekran kapatıldı.',
};

function showPresentation(result) {
  if (result.result === 'error') {
    report(result.error);
    return;
  }
  status.textContent = presentationMessages[result.result];
  if (result.customerInfo) show(result.customerInfo);
}

document.getElementById('paywall').addEventListener('click', () => Monaryo.presentPaywall().then(showPresentation).catch(report));
document.getElementById('customer-center').addEventListener('click', () =>
  Monaryo.presentCustomerCenter({ supportEmail: import.meta.env.VITE_MONARYO_SUPPORT_EMAIL || undefined })
    .then(showPresentation)
    .catch(report),
);
document.getElementById('offer-code').addEventListener('click', async () => {
  try {
    const offers = await Monaryo.getOffers();
    const offer = offers.find((item) => item.kind === 'offer_code' && item.isEligible);
    if (!offer && Monaryo.getPlatform() !== 'ios') {
      status.textContent = 'Kullanılabilir teklif kodu yok.';
      return;
    }
    await Monaryo.presentOfferCodeRedemption(offer ? { offer } : {});
  } catch (error) {
    report(error);
  }
});
document.getElementById('restore').addEventListener('click', () => Monaryo.restorePurchases().then(show).catch(report));
document.getElementById('login').addEventListener('click', () =>
  Monaryo.logIn('ornek_kullanici_1')
    .then((result) => show(result.customerInfo))
    .catch(report),
);
document.getElementById('logout').addEventListener('click', () => Monaryo.logOut().then(show).catch(report));

start().catch(report);
