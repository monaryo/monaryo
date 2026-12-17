import 'dart:async';

import 'package:flutter/material.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';

/// Anahtar derleme sırasında verilir; kaynak koda yazılmaz.
const String _apiKey = String.fromEnvironment('MONARYO_API_KEY');
const String _baseUrl = String.fromEnvironment(
  'MONARYO_BASE_URL',
  defaultValue: Monaryo.defaultBaseUrl,
);

/// `--dart-define=MONARYO_TEST_STORE=true` ile gerçek mağaza yerine Test
/// Store kullanılır (sözleşme 3.9).
const bool _useTestStore = bool.fromEnvironment('MONARYO_TEST_STORE');

/// Customer Center'daki "Destekle iletişime geç" satırı için adres.
const String _supportEmail = String.fromEnvironment('MONARYO_SUPPORT_EMAIL');

/// Örnekte "premium" hakkı kontrol edilir.
const String _entitlementId = 'premium';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MonaryoExampleApp());
}

/// Örnek uygulamanın kökü.
class MonaryoExampleApp extends StatelessWidget {
  /// Yeni bir örnek uygulama oluşturur.
  const MonaryoExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Monaryo Örnek',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
      ),
      home: const PaywallPage(),
    );
  }
}

/// Teklifleri listeleyen, satın alma ve geri yükleme yapan ekran.
class PaywallPage extends StatefulWidget {
  /// Yeni bir satış ekranı oluşturur.
  const PaywallPage({super.key});

  @override
  State<PaywallPage> createState() => _PaywallPageState();
}

class _PaywallPageState extends State<PaywallPage> {
  Offering? _offering;
  CustomerInfo? _customerInfo;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  /// Süren web ödemesinin iptali; mağaza satın almasında `null`.
  CheckoutCancellation? _checkout;
  StreamSubscription<CustomerInfo>? _subscription;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _checkout?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  Future<void> _initialize() async {
    try {
      final Monaryo monaryo = await Monaryo.configure(
        apiKey: _apiKey,
        baseUrl: _baseUrl,
        useTestStore: _useTestStore,
      );
      _subscription = monaryo.customerInfoStream.listen((CustomerInfo info) {
        if (mounted) setState(() => _customerInfo = info);
      });
      final CustomerInfo info = await monaryo.getCustomerInfo();
      final Offerings offerings = await monaryo.getOfferings();
      if (!mounted) return;
      setState(() {
        _customerInfo = info;
        _offering = offerings.current;
        _loading = false;
      });
    } on MonaryoException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _describe(e);
        _loading = false;
      });
      return;
    }
    await _resumeCheckout();
  }

  /// Web'de ödeme sayfasından dönüldüyse sonucu gösterir; diğer platformlarda
  /// sonuç yoktur.
  Future<void> _resumeCheckout() async {
    try {
      final ResumeCheckoutResult? result = await Monaryo.instance
          .resumeCheckout();
      switch (result?.status) {
        case ResumeCheckoutStatus.completed:
          _showMessage('Ödeme tamamlandı.');
        case ResumeCheckoutStatus.failed:
          _showMessage('Ödeme başarısız oldu.');
        case ResumeCheckoutStatus.cancelled:
        case ResumeCheckoutStatus.expired:
          _showMessage('Ödeme tamamlanmadı.');
        case ResumeCheckoutStatus.pending:
        case null:
          break;
      }
    } on MonaryoException catch (e) {
      _showMessage(_describe(e));
    }
  }

  Future<void> _purchase(Package package) async {
    final CheckoutCancellation? checkout = Monaryo.instance.usesWebCheckout
        ? CheckoutCancellation()
        : null;
    setState(() {
      _busy = true;
      _checkout = checkout;
    });
    try {
      final CustomerInfo info = await Monaryo.instance.purchase(
        package,
        options: PurchaseOptions(cancellation: checkout),
      );
      _showMessage(
        info.isEntitled(_entitlementId)
            ? 'Satın alma tamamlandı.'
            : 'Satın alma kaydedildi.',
      );
    } on MonaryoPurchaseCancelled {
      _showMessage('Satın alma iptal edildi.');
    } on MonaryoException catch (e) {
      _showMessage(_describe(e));
    } finally {
      _checkout = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    try {
      final CustomerInfo info = await Monaryo.instance.restorePurchases();
      _showMessage(
        info.isEntitled(_entitlementId)
            ? 'Satın almalar geri yüklendi.'
            : 'Geri yüklenecek satın alma bulunamadı.',
      );
    } on MonaryoException catch (e) {
      _showMessage(_describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _describe(MonaryoException e) {
    final String trace = e.traceId == null ? '' : ' (iz: ${e.traceId})';
    return 'Hata: ${e.code}$trace';
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final bool premium = _customerInfo?.isEntitled(_entitlementId) ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Premium'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Aboneliğim',
            onPressed: _loading || _error != null
                ? null
                : () => showMonaryoCustomerCenter(
                    context,
                    options: CustomerCenterOptions(
                      supportEmail: _supportEmail.isEmpty
                          ? null
                          : _supportEmail,
                    ),
                    // Bağlantıları açmak için uygulama url_launcher gibi bir
                    // paket kullanır; örnek bağımlılık eklememek için adresi
                    // gösterir.
                    onOpenUrl: (Uri url) => _showMessage(url.toString()),
                  ),
            icon: const Icon(Icons.manage_accounts),
          ),
          TextButton(
            onPressed: _busy || _loading ? null : _restore,
            child: const Text('Geri yükle'),
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(premium)),
    );
  }

  Widget _buildBody(bool premium) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    final List<Package> packages =
        _offering?.availablePackages ?? const <Package>[];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          child: ListTile(
            leading: Icon(premium ? Icons.verified : Icons.lock_outline),
            title: Text(premium ? 'Premium etkin' : 'Premium etkin değil'),
            subtitle: Text(
              Monaryo.isConfigured
                  ? '${Monaryo.instance.appUserId} · imza: '
                        '${_customerInfo?.verification.name ?? '-'}'
                  : '',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_checkout != null)
          Card(
            child: ListTile(
              leading: const CircularProgressIndicator(),
              title: const Text('Ödeme sayfasında tamamlamanız bekleniyor'),
              trailing: TextButton(
                onPressed: _checkout?.cancel,
                child: const Text('Vazgeç'),
              ),
            ),
          ),
        if (packages.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Gösterilecek paket bulunamadı.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final Package package in packages)
          Card(
            child: ListTile(
              title: Text(package.productDetails.title),
              subtitle: Text(package.identifier),
              trailing: FilledButton(
                onPressed: _busy ? null : () => _purchase(package),
                child: Text(
                  package.isTestStoreProduct ? 'Test' : package.price,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
