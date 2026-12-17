import 'product_terms.dart';

/// Paywall belgesinde bulunmayan, SDK'nın kendi ürettiği metinler: dönem
/// adları ve işlem sonucu mesajları.
///
/// Belgede bu metinler için anahtar yoktur; bu nedenle SDK sık kullanılan
/// diller için yerleşik çeviriler taşır. Tanınmayan dilde İngilizce kullanılır.
class PaywallSdkStrings {
  const PaywallSdkStrings._({
    required this.languageCode,
    required this.units,
    required this.errorGeneric,
    required this.paymentPending,
    required this.unavailable,
    required this.close,
    required this.cancelCheckout,
  });

  /// Dil koduna göre metinleri döndürür; tanınmayan dilde İngilizce döner.
  factory PaywallSdkStrings.forLanguage(String languageCode) =>
      _all[languageCode.toLowerCase()] ?? _all['en']!;

  /// Yerleşik çevirisi bulunan diller.
  static Iterable<String> get supportedLanguages => _all.keys;

  /// Metinlerin dili.
  final String languageCode;

  /// Birim → (tekil, çoğul) adları. Çoğul biçim sayıyla birlikte kullanılır.
  final Map<PeriodUnit, (String, String)> units;

  /// Satın alma ya da geri yükleme başarısız olduğunda gösterilen mesaj.
  final String errorGeneric;

  /// Ödeme onay beklediğinde gösterilen mesaj.
  final String paymentPending;

  /// Paywall çizilemediğinde gösterilen mesaj.
  final String unavailable;

  /// Paywall çizilemediğinde kapatma düğmesinin etiketi.
  final String close;

  /// Süren web ödemesinden vazgeçme düğmesi.
  final String cancelCheckout;

  /// Dönemi metne çevirir: tek birimde yalnız birim adı (`yıl`, `month`),
  /// birden çok birimde sayıyla birlikte (`3 ay`, `3 months`).
  String period(SubscriptionPeriod period) {
    final (String singular, String plural) = units[period.unit]!;
    return period.count == 1 ? singular : '${period.count} $plural';
  }

  /// Dönemi her zaman sayıyla yazar (`1 yıl`, `3 months`).
  String countedPeriod(SubscriptionPeriod period) {
    final (String singular, String plural) = units[period.unit]!;
    return '${period.count} ${period.count == 1 ? singular : plural}';
  }

  /// Bir aylık dönemin adı (aylık karşılık satırında kullanılır).
  String get month => units[PeriodUnit.month]!.$1;

  static const Map<String, PaywallSdkStrings>
  _all = <String, PaywallSdkStrings>{
    'tr': PaywallSdkStrings._(
      languageCode: 'tr',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('gün', 'gün'),
        PeriodUnit.week: ('hafta', 'hafta'),
        PeriodUnit.month: ('ay', 'ay'),
        PeriodUnit.year: ('yıl', 'yıl'),
      },
      errorGeneric: 'İşlem tamamlanamadı. Lütfen tekrar deneyin.',
      paymentPending:
          'Ödemeniz onay bekliyor. Onaylandığında erişiminiz açılacak.',
      unavailable: 'Bu teklif şu anda gösterilemiyor.',
      close: 'Kapat',
      cancelCheckout: 'Ödemeden vazgeç',
    ),
    'en': PaywallSdkStrings._(
      languageCode: 'en',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('day', 'days'),
        PeriodUnit.week: ('week', 'weeks'),
        PeriodUnit.month: ('month', 'months'),
        PeriodUnit.year: ('year', 'years'),
      },
      errorGeneric: 'Something went wrong. Please try again.',
      paymentPending:
          'Your payment is pending. Access will unlock once it is approved.',
      unavailable: 'This offer can’t be shown right now.',
      close: 'Close',
      cancelCheckout: 'Cancel payment',
    ),
    'de': PaywallSdkStrings._(
      languageCode: 'de',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('Tag', 'Tage'),
        PeriodUnit.week: ('Woche', 'Wochen'),
        PeriodUnit.month: ('Monat', 'Monate'),
        PeriodUnit.year: ('Jahr', 'Jahre'),
      },
      errorGeneric:
          'Der Vorgang konnte nicht abgeschlossen werden. '
          'Bitte versuche es erneut.',
      paymentPending:
          'Deine Zahlung steht noch aus. Der Zugang wird nach der Bestätigung '
          'freigeschaltet.',
      unavailable: 'Dieses Angebot kann gerade nicht angezeigt werden.',
      close: 'Schließen',
      cancelCheckout: 'Zahlung abbrechen',
    ),
    'fr': PaywallSdkStrings._(
      languageCode: 'fr',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('jour', 'jours'),
        PeriodUnit.week: ('semaine', 'semaines'),
        PeriodUnit.month: ('mois', 'mois'),
        PeriodUnit.year: ('an', 'ans'),
      },
      errorGeneric: 'L’opération n’a pas pu aboutir. Veuillez réessayer.',
      paymentPending:
          'Votre paiement est en attente. L’accès sera débloqué après '
          'validation.',
      unavailable: 'Cette offre ne peut pas être affichée pour le moment.',
      close: 'Fermer',
      cancelCheckout: 'Annuler le paiement',
    ),
    'es': PaywallSdkStrings._(
      languageCode: 'es',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('día', 'días'),
        PeriodUnit.week: ('semana', 'semanas'),
        PeriodUnit.month: ('mes', 'meses'),
        PeriodUnit.year: ('año', 'años'),
      },
      errorGeneric: 'No se pudo completar la operación. Inténtalo de nuevo.',
      paymentPending:
          'Tu pago está pendiente. El acceso se activará cuando se apruebe.',
      unavailable: 'Esta oferta no se puede mostrar en este momento.',
      close: 'Cerrar',
      cancelCheckout: 'Cancelar el pago',
    ),
    'it': PaywallSdkStrings._(
      languageCode: 'it',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('giorno', 'giorni'),
        PeriodUnit.week: ('settimana', 'settimane'),
        PeriodUnit.month: ('mese', 'mesi'),
        PeriodUnit.year: ('anno', 'anni'),
      },
      errorGeneric: 'Impossibile completare l’operazione. Riprova.',
      paymentPending:
          'Il pagamento è in attesa. L’accesso verrà sbloccato dopo '
          'l’approvazione.',
      unavailable: 'Questa offerta non può essere mostrata al momento.',
      close: 'Chiudi',
      cancelCheckout: 'Annulla il pagamento',
    ),
    'pt': PaywallSdkStrings._(
      languageCode: 'pt',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('dia', 'dias'),
        PeriodUnit.week: ('semana', 'semanas'),
        PeriodUnit.month: ('mês', 'meses'),
        PeriodUnit.year: ('ano', 'anos'),
      },
      errorGeneric: 'Não foi possível concluir a operação. Tente novamente.',
      paymentPending:
          'Seu pagamento está pendente. O acesso será liberado após a '
          'aprovação.',
      unavailable: 'Esta oferta não pode ser exibida no momento.',
      close: 'Fechar',
      cancelCheckout: 'Cancelar pagamento',
    ),
    'ar': PaywallSdkStrings._(
      languageCode: 'ar',
      units: <PeriodUnit, (String, String)>{
        PeriodUnit.day: ('يوم', 'أيام'),
        PeriodUnit.week: ('أسبوع', 'أسابيع'),
        PeriodUnit.month: ('شهر', 'أشهر'),
        PeriodUnit.year: ('سنة', 'سنوات'),
      },
      errorGeneric: 'تعذّر إكمال العملية. يرجى المحاولة مرة أخرى.',
      paymentPending: 'دفعتك قيد الانتظار. سيُفتح الوصول بعد الموافقة عليها.',
      unavailable: 'لا يمكن عرض هذا العرض الآن.',
      close: 'إغلاق',
      cancelCheckout: 'إلغاء الدفع',
    ),
  };
}
