import 'package:flutter/material.dart';

import 'customer_center_flow.dart';
import 'customer_center_strings.dart';

/// İptal ve iade akışının adımları: neden anketi ve teklif. "Devam et" düğmesi
/// her adımda aynı yerde ve görünürdür.
class CustomerCenterFlowView extends StatefulWidget {
  /// Yeni bir [CustomerCenterFlowView] oluşturur.
  const CustomerCenterFlowView({
    super.key,
    required this.session,
    required this.strings,
    required this.busy,
    required this.message,
    required this.onAnswer,
    required this.onAccept,
    required this.onContinue,
    required this.onBack,
  });

  /// Süren akış.
  final CustomerCenterFlowSession session;

  /// Hazır metinler.
  final CustomerCenterStrings strings;

  /// Teklif uygulanırken `true`.
  final bool busy;

  /// Teklif uygulanamadığında gösterilen mesaj.
  final String? message;

  /// Neden seçildi; açıklama yalnız serbest metinli nedende gelir.
  final void Function(String reasonId, String? comment) onAnswer;

  /// Teklif kullanılmak istendi.
  final VoidCallback onAccept;

  /// Adım geçilip mağazaya gidilmek istendi.
  final VoidCallback onContinue;

  /// Abonelik listesine dönülmek istendi.
  final VoidCallback onBack;

  @override
  State<CustomerCenterFlowView> createState() => _CustomerCenterFlowViewState();
}

class _CustomerCenterFlowViewState extends State<CustomerCenterFlowView> {
  final TextEditingController _comment = TextEditingController();
  String? _selected;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final CustomerCenterStrings strings = widget.strings;
    final bool cancel = widget.session.kind == CustomerCenterFlowKind.cancel;
    final CustomerCenterStep step = widget.session.step;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: <Widget>[
        ...switch (step) {
          CustomerCenterSurveyStep() => _survey(theme, cancel),
          CustomerCenterOfferStep(:final CustomerCenterOffer offer) => _offer(
            theme,
            offer,
          ),
          CustomerCenterStoreStep() => const <Widget>[],
        },
        const SizedBox(height: 8),
        TextButton(
          onPressed: widget.busy ? null : widget.onContinue,
          child: Text(
            cancel ? strings.continueToCancel : strings.continueToRefund,
            textAlign: TextAlign.center,
          ),
        ),
        TextButton(
          onPressed: widget.busy ? null : widget.onBack,
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurfaceVariant,
          ),
          child: Text(strings.flowBack),
        ),
        if (widget.message != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                widget.message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
      ],
    );
  }

  Widget _heading(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      header: true,
      child: Text(text, style: theme.textTheme.titleLarge),
    ),
  );

  List<Widget> _survey(ThemeData theme, bool cancel) {
    final CustomerCenterStrings strings = widget.strings;
    final CustomerCenterFlow flow = widget.session.flow;
    return <Widget>[
      _heading(
        theme,
        flow.title ??
            (cancel ? strings.cancelFlowTitle : strings.refundFlowTitle),
      ),
      for (final CustomerCenterReason reason in flow.reasons) ...<Widget>[
        Semantics(
          button: true,
          selected: _selected == reason.id,
          child: Card(
            margin: const EdgeInsets.only(bottom: 8),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              selected: _selected == reason.id,
              enabled: !widget.busy,
              title: Text(
                reason.title ??
                    strings.flowReasons['${widget.session.kind.name}.'
                        '${reason.id}'] ??
                    reason.id,
              ),
              onTap: () => reason.freeText
                  ? setState(() => _selected = reason.id)
                  : widget.onAnswer(reason.id, null),
            ),
          ),
        ),
        if (_selected == reason.id) ...<Widget>[
          TextField(
            controller: _comment,
            enabled: !widget.busy,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: strings.flowComment,
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: widget.busy
                ? null
                : () => widget.onAnswer(reason.id, _comment.text),
            child: Text(strings.flowNext),
          ),
          const SizedBox(height: 8),
        ],
      ],
    ];
  }

  List<Widget> _offer(ThemeData theme, CustomerCenterOffer offer) {
    final CustomerCenterOfferStrings? texts =
        widget.strings.flowOffers[offer.type];
    return <Widget>[
      _heading(theme, offer.title ?? texts?.title ?? ''),
      Text(
        offer.message ?? texts?.message ?? '',
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      if (offer.type != 'message') ...<Widget>[
        const SizedBox(height: 16),
        FilledButton(
          onPressed: widget.busy ? null : widget.onAccept,
          child: widget.busy
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: widget.strings.loading,
                  ),
                )
              : Text(
                  offer.buttonTitle ?? texts?.button ?? '',
                  textAlign: TextAlign.center,
                ),
        ),
      ],
    ];
  }
}
