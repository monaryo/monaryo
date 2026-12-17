import 'dart:async';

import 'package:flutter/foundation.dart';

import '../events/flow_events.dart';
import '../events/paywall_events.dart' show generateUuidV4;
import '../logging.dart';
import '../models/flow_document.dart';

/// [FlowSession] tarafından üretilen olayın akışa özgü alanları.
typedef FlowSessionEvent = ({
  FlowEventType type,
  int sequence,
  String? screenId,
  String? questionId,
  List<String>? optionIds,
});

/// Bir akış gösteriminin arayüzden bağımsız durumu: geçmiş, seçimler, zorunlu
/// soru denetimi, eylemler ve olay sırası.
class FlowSession extends ChangeNotifier {
  /// Yeni bir [FlowSession] oluşturur.
  ///
  /// [requestNotifications] verilmezse izin eylemi hemen `then` ile sürer.
  /// [onFinished] bir kez çağrılır.
  FlowSession({
    required this.document,
    required void Function(FlowSessionEvent event) onEvent,
    required void Function(FlowResult result) onFinished,
    required Future<void> Function(String placement) showPaywall,
    required void Function(Uri url) openUrl,
    Future<bool> Function()? requestNotifications,
    String? sessionId,
  }) : sessionId = sessionId ?? generateUuidV4(),
       _onEvent = onEvent,
       _onFinished = onFinished,
       _showPaywall = showPaywall,
       _openUrl = openUrl,
       _requestNotifications = requestNotifications;

  /// Gösterilen belge.
  final FlowDocument document;

  /// Gösterim kimliği (UUID v4).
  final String sessionId;

  final void Function(FlowSessionEvent event) _onEvent;
  final void Function(FlowResult result) _onFinished;
  final Future<void> Function(String placement) _showPaywall;
  final void Function(Uri url) _openUrl;
  final Future<bool> Function()? _requestNotifications;

  final List<int> _history = <int>[];
  final Map<String, Set<String>> _selection = <String, Set<String>>{};

  /// Soru kimliği → en son bildirilen yanıt.
  final Map<String, List<String>> _sent = <String, List<String>>{};
  int _index = 0;
  int _visit = 0;
  int _sequence = 0;
  bool _started = false;
  bool _busy = false;
  FlowResult? _result;

  /// Görünen ekran.
  FlowScreen get screen => document.screens[_index];

  /// İlerleme oranı: (ekranın sırası + 1) / ekran sayısı.
  double get progress => (_index + 1) / document.screens.length;

  /// Görünen ekranın 1'den başlayan sırası.
  int get position => _index + 1;

  /// Ekran her değiştiğinde artar; aynı ekrana dönüş de yeni ziyarettir.
  int get visit => _visit;

  /// Paywall ya da izin penceresi bekleniyorsa `true`.
  bool get isBusy => _busy;

  /// Akış bittiyse sonucu.
  FlowResult? get result => _result;

  /// Üstte geri düğmesi gösterilecekse `true`.
  bool get showsBackButton => document.backButton && _history.isNotEmpty;

  bool get _acceptsInput => !_busy && _result == null;

  /// Seçenek seçiliyse `true`.
  bool isSelected(FlowChoiceComponent question, FlowOption option) =>
      _selection[question.id]?.contains(option.id) ?? false;

  /// Eylem şu an çalıştırılabiliyorsa `true`; zorunlu soru yanıtlanmadan
  /// ilerleten eylemler kapalıdır.
  bool isEnabled(FlowAction action) =>
      _acceptsInput &&
      (!action.requiresAnswers ||
          screen.questions.every(
            (FlowChoiceComponent q) =>
                !q.isRequired || (_selection[q.id]?.isNotEmpty ?? false),
          ));

  /// Gösterimi başlatır; yinelenen çağrı etkisizdir.
  void start() {
    if (_started || _result != null) return;
    _started = true;
    _emit(FlowEventType.flowViewed);
    _emitScreen(FlowEventType.flowScreenViewed);
  }

  /// Seçeneği seçer (çok seçimlide açar/kapatır) ve varsa eylemini çalıştırır.
  Future<void> select(FlowChoiceComponent question, FlowOption option) async {
    if (!_acceptsInput) return;
    final Set<String> selected = _selection.putIfAbsent(
      question.id,
      () => <String>{},
    );
    if (!question.allowsMultiple) {
      selected
        ..clear()
        ..add(option.id);
    } else if (!selected.remove(option.id)) {
      selected.add(option.id);
    }
    notifyListeners();
    final FlowAction? action = option.action;
    if (action != null) await perform(action);
  }

  /// Düğme ya da seçenek eylemini çalıştırır; eylem kapalıysa etkisizdir.
  Future<void> perform(FlowAction action) async {
    if (!isEnabled(action)) return;
    switch (action) {
      case FlowBackAction():
        back();
      case FlowOpenUrlAction(:final Uri url):
        _openUrl(url);
      case FlowShowPaywallAction(:final String placement, :final FlowThen then):
        await _runThen(() => _showPaywall(placement), then);
      case FlowRequestNotificationsAction(:final FlowThen then):
        final Future<bool> Function()? request = _requestNotifications;
        if (request == null) {
          _apply(then);
        } else {
          await _runThen(request, then);
        }
      case FlowCloseAction():
        close();
      case FlowNextAction() || FlowGoToAction() || FlowCompleteAction():
        _commitAnswers();
        _leave(action);
    }
  }

  /// Ekranı atlar: yanıt gönderilmez, zorunlu soru beklenmez.
  void skip() {
    final FlowSkip? skip = screen.skip;
    if (skip != null && _acceptsInput) _leave(skip.action);
  }

  /// Geçmişteki önceki ekrana döner; geçmiş yoksa etkisizdir.
  void back() {
    if (!_acceptsInput || _history.isEmpty) return;
    _show(_history.removeLast());
  }

  /// Sistem geri hareketi: izin veriliyorsa önceki ekran, o yoksa kapatma;
  /// ikisi de kapalıysa yok sayılır.
  void systemBack() {
    if (!_acceptsInput) return;
    if (showsBackButton) {
      back();
    } else if (document.closeButton) {
      close();
    }
  }

  /// Akışı tamamlamadan kapatır; süren bir eylem varsa sonucu yok sayılır.
  void close() =>
      _finish(FlowEventType.flowDismissed, FlowResultStatus.dismissed);

  Future<void> _runThen(
    Future<Object?> Function() operation,
    FlowThen then,
  ) async {
    _busy = true;
    notifyListeners();
    try {
      await operation();
    } on Object catch (e, st) {
      // Kullanıcı ekranda kilitli kalmasın diye akış hatada da sürer.
      MonaryoLog.warn('Akış eylemi başarısız; akış sürüyor', e, st);
    }
    _busy = false;
    if (_result != null) return;
    _apply(then);
    if (then == FlowThen.stay) notifyListeners();
  }

  void _apply(FlowThen then) {
    if (then == FlowThen.stay) return;
    _commitAnswers();
    _leave(
      then == FlowThen.complete
          ? const FlowCompleteAction()
          : const FlowNextAction(),
    );
  }

  void _leave(FlowAction action) {
    switch (action) {
      case FlowCompleteAction():
        _finish(FlowEventType.flowCompleted, FlowResultStatus.completed);
      case FlowCloseAction():
        close();
      case FlowGoToAction(:final String screenId):
        final int target = document.screens.indexWhere(
          (FlowScreen s) => s.id == screenId,
        );
        // Hedef yoksa kullanıcı kilitlenmesin diye sonraki ekrana geçilir.
        _forward(target < 0 ? _index + 1 : target);
      case _:
        _forward(_index + 1);
    }
  }

  void _forward(int target) {
    if (target >= document.screens.length) {
      _finish(FlowEventType.flowCompleted, FlowResultStatus.completed);
      return;
    }
    _history.add(_index);
    _show(target);
  }

  void _show(int index) {
    _index = index;
    _visit++;
    _emitScreen(FlowEventType.flowScreenViewed);
    notifyListeners();
  }

  /// Ekrandaki yeni ya da değişen yanıtları bildirir.
  void _commitAnswers() {
    for (final FlowChoiceComponent question in screen.questions) {
      final Set<String> selected = _selection[question.id] ?? const <String>{};
      final List<String> answer = List<String>.unmodifiable(<String>[
        for (final FlowOption option in question.options)
          if (selected.contains(option.id)) option.id,
      ]);
      if (listEquals(answer, _sent[question.id] ?? const <String>[])) continue;
      _sent[question.id] = answer;
      _emit(
        FlowEventType.flowAnswer,
        screenId: screen.id,
        questionId: question.id,
        optionIds: answer,
      );
    }
  }

  void _finish(FlowEventType type, FlowResultStatus status) {
    if (_result != null) return;
    final FlowResult result = FlowResult(
      status: status,
      answers: Map<String, List<String>>.unmodifiable(<String, List<String>>{
        for (final MapEntry<String, List<String>> e in _sent.entries)
          if (e.value.isNotEmpty) e.key: e.value,
      }),
      lastScreenId: screen.id,
    );
    _result = result;
    // Ekranda hiç görünmeyen akış için olay gönderilmez.
    if (_started) _emitScreen(type);
    notifyListeners();
    _onFinished(result);
  }

  void _emitScreen(FlowEventType type) => _emit(type, screenId: screen.id);

  void _emit(
    FlowEventType type, {
    String? screenId,
    String? questionId,
    List<String>? optionIds,
  }) => _onEvent((
    type: type,
    sequence: _sequence++,
    screenId: screenId,
    questionId: questionId,
    optionIds: optionIds,
  ));
}
