import { StatusBar } from 'expo-status-bar';
import { useEffect, useState } from 'react';
import { ActivityIndicator, Button, Platform, ScrollView, StyleSheet, Text, View } from 'react-native';
import {
  Monaryo,
  isMonaryoError,
  useCustomerInfo,
  useEntitlement,
  useOfferings,
  type Package,
  type PresentationResult,
} from '@monaryo/react-native';

// ÖRNEK anahtar: gerçek değildir. Monaryo konsolundaki herkese açık (mpk_) anahtarınızla değiştirin.
// Gizli anahtarlar (msk_) mobil uygulamaya asla gömülmemelidir; SDK bunları reddeder.
const EXAMPLE_PUBLIC_API_KEY = 'mpk_ornek_anahtar_degistirin';

export default function App() {
  const [configError, setConfigError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const { customerInfo, isLoading: customerLoading, error: customerError } = useCustomerInfo();
  const { isActive: isPremium } = useEntitlement('premium');
  const { offerings, isLoading: offeringsLoading, error: offeringsError } = useOfferings();

  useEffect(() => {
    Monaryo.configure({ apiKey: EXAMPLE_PUBLIC_API_KEY }).catch((error: unknown) => {
      setConfigError(isMonaryoError(error) ? `${error.code}: ${error.message}` : String(error));
    });
  }, []);

  const purchase = async (pkg: Package) => {
    setMessage(null);
    try {
      const result = await Monaryo.purchasePackage(pkg);
      setMessage(`Satın alındı: ${result.productIdentifier}`);
    } catch (error) {
      if (isMonaryoError(error) && error.userCancelled) return;
      if (isMonaryoError(error) && error.code === 'payment_pending') {
        setMessage('Ödeme onay bekliyor; tamamlandığında haklarınız güncellenecek.');
        return;
      }
      setMessage(isMonaryoError(error) ? `${error.code}: ${error.message}` : String(error));
    }
  };

  const restore = async () => {
    try {
      await Monaryo.restorePurchases();
      setMessage('Satın almalar geri yüklendi.');
    } catch (error) {
      setMessage(isMonaryoError(error) ? `${error.code}: ${error.message}` : String(error));
    }
  };

  const describe = (result: PresentationResult): string => {
    if (result.result === 'error') return `Ekran gösterilemedi: ${result.error?.code ?? 'unknown_error'}`;
    if (result.result === 'purchased') return 'Paywall üzerinden satın alındı.';
    if (result.result === 'restored') return 'Satın almalar geri yüklendi.';
    return 'Ekran kapatıldı.';
  };

  const showPaywall = async () => {
    try {
      setMessage(describe(await Monaryo.presentPaywall()));
    } catch (error) {
      setMessage(isMonaryoError(error) ? `${error.code}: ${error.message}` : String(error));
    }
  };

  const showCustomerCenter = async () => {
    try {
      // ÖRNEK destek adresi; kendi adresinizle değiştirin.
      setMessage(describe(await Monaryo.presentCustomerCenter({ supportEmail: 'destek@example.com' })));
    } catch (error) {
      setMessage(isMonaryoError(error) ? `${error.code}: ${error.message}` : String(error));
    }
  };

  // Test Store ürünlerinin fiyatı yoktur; yalnız başlık gösterilir.
  const packageTitle = (pkg: Package) => (pkg.product.hasPrice ? `${pkg.product.title} — ${pkg.product.priceString}` : pkg.product.title);

  const packages = offerings?.current?.availablePackages ?? [];

  return (
    <ScrollView contentContainerStyle={styles.container}>
      <Text style={styles.title}>Monaryo örnek ({Platform.OS})</Text>
      {configError ? <Text style={styles.error}>{configError}</Text> : null}

      <View style={styles.section}>
        <Text style={styles.heading}>Abone</Text>
        {customerLoading ? <ActivityIndicator /> : null}
        {customerError ? <Text style={styles.error}>{customerError.code}</Text> : null}
        {customerInfo ? <Text>Kimlik: {customerInfo.appUserId}</Text> : null}
        <Text>Premium: {isPremium ? 'etkin' : 'etkin değil'}</Text>
        {customerInfo ? <Text>İmza doğrulaması: {customerInfo.verification}</Text> : null}
      </View>

      <View style={styles.section}>
        <Text style={styles.heading}>Paketler</Text>
        {offeringsLoading ? <ActivityIndicator /> : null}
        {offeringsError ? <Text style={styles.error}>{offeringsError.code}</Text> : null}
        {packages.map((pkg) => (
          <Button key={pkg.identifier} title={packageTitle(pkg)} onPress={() => void purchase(pkg)} />
        ))}
        <Button title="Satın almaları geri yükle" onPress={() => void restore()} />
      </View>

      <View style={styles.section}>
        <Text style={styles.heading}>Hazır ekranlar</Text>
        <Button title="Paywall'u göster" onPress={() => void showPaywall()} />
        <Button title="Aboneliğimi yönet (Customer Center)" onPress={() => void showCustomerCenter()} />
      </View>

      {message ? <Text style={styles.message}>{message}</Text> : null}
      <StatusBar style="auto" />
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: { padding: 24, gap: 16 },
  title: { fontSize: 20, fontWeight: '600', marginTop: 48 },
  section: { gap: 8 },
  heading: { fontSize: 16, fontWeight: '600' },
  error: { color: '#b00020' },
  message: { color: '#1b5e20' },
});
