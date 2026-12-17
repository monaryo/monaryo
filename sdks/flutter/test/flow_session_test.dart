import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/flow/flow_session.dart';

import 'test_helpers.dart';

/// Oturumu, ürettiği olayları ve dış işleri birlikte tutar.
class _Run {
  _Run(
    MonaryoFlow flow, {
    Future<bool> Function()? requestNotifications,
    Future<void> Function(String placement)? showPaywall,
    bool start = true,
  }) {
    session = FlowSession(
      document: flow.document,
      onEvent: events.add,
      onFinished: results.add,
      showPaywall:
          showPaywall ?? (String placement) async => placements.add(placement),
      openUrl: urls.add,
      requestNotifications: requestNotifications,
    );
    if (start) session.start();
  }

  late final FlowSession session;
  final List<FlowSessionEvent> events = <FlowSessionEvent>[];
  final List<FlowResult> results = <FlowResult>[];
  final List<String> placements = <String>[];
  final List<Uri> urls = <Uri>[];

  List<String> get types =>
      events.map((FlowSessionEvent e) => e.type.wireName).toList();

  /// `flow_answer` olayları: soru kimliği ve ardından seçenekler.
  List<List<String>> get answers => <List<String>>[
    for (final FlowSessionEvent e in events)
      if (e.type == FlowEventType.flowAnswer)
        <String>[e.questionId!, ...e.optionIds!],
  ];

  FlowChoiceComponent question(String id) => session.screen.questions
      .firstWhere((FlowChoiceComponent q) => q.id == id);

  Future<void> select(String questionId, String optionId) {
    final FlowChoiceComponent q = question(questionId);
    return session.select(
      q,
      q.options.firstWhere((FlowOption o) => o.id == optionId),
    );
  }

  bool isSelected(String questionId, String optionId) {
    final FlowChoiceComponent q = question(questionId);
    return session.isSelected(
      q,
      q.options.firstWhere((FlowOption o) => o.id == optionId),
    );
  }

  FlowAction button([int index = 0]) => session.screen.components
      .whereType<FlowButtonComponent>()
      .elementAt(index)
      .action;
}

const FlowAction _next = FlowNextAction();
const FlowAction _complete = FlowCompleteAction();

List<Map<String, dynamic>> _twoScreens() => <Map<String, dynamic>>[
  flowScreen('one', <Map<String, dynamic>>[flowButton(flowNext)]),
  flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
];

void main() {
  final RegExp uuidV4 = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  group('FlowSession', () {
    test(
      'olayları 0\'dan başlayan sırayla üretir; son ekranda next tamamlar',
      () async {
        final _Run run = _Run(exampleFlow());
        run.session.start();
        await run.session.perform(_next);
        await run.select('goal', 'work');
        await run.select('topics', 'habits');
        await run.select('topics', 'notes');
        await run.session.perform(_next);
        run.session.skip();
        await run.session.perform(_complete);

        expect(run.types, <String>[
          'flow_viewed',
          'flow_screen_viewed',
          'flow_screen_viewed',
          'flow_answer',
          'flow_screen_viewed',
          'flow_answer',
          'flow_screen_viewed',
          'flow_screen_viewed',
          'flow_completed',
        ]);
        expect(
          run.events.map((FlowSessionEvent e) => e.sequence),
          List<int>.generate(9, (int i) => i),
        );
        expect(run.events.map((FlowSessionEvent e) => e.screenId), <String?>[
          null,
          'welcome',
          'goal',
          'goal',
          'topics',
          'topics',
          'notifications',
          'offer',
          'offer',
        ]);
        expect(run.session.sessionId, matches(uuidV4));
        // Çoklu seçim yanıtı dokunma sırasıyla değil belge sırasıyla bildirilir.
        expect(run.answers, <List<String>>[
          <String>['goal', 'work'],
          <String>['topics', 'notes', 'habits'],
        ]);
        final FlowResult result = run.results.single;
        expect(run.session.result, same(result));
        expect(result.status, FlowResultStatus.completed);
        expect(result.answers, <String, List<String>>{
          'goal': <String>['work'],
          'topics': <String>['notes', 'habits'],
        });
        expect(result.lastScreenId, 'offer');

        final _Run last = _Run(
          exampleFlow(
            screens: <Map<String, dynamic>>[
              flowScreen('only', <Map<String, dynamic>>[flowButton(flowNext)]),
            ],
          ),
        );
        await last.session.perform(_next);
        expect(last.results.single.status, FlowResultStatus.completed);
        expect(last.results.single.lastScreenId, 'only');
      },
    );

    test(
      'seçenek eylemi goTo ile dallanır; atlanan ekranın yanıtı bulunmaz',
      () async {
        final _Run run = _Run(exampleFlow());
        await run.session.perform(_next);
        await run.select('goal', 'home');
        expect(run.session.screen.id, 'notifications');
        expect(run.session.showsBackButton, isTrue);
        expect(run.session.position, 4);
        expect(run.session.progress, closeTo(0.8, 0.0001));
        run.session.back();
        expect(run.session.screen.id, 'goal');
        expect(run.isSelected('goal', 'home'), isTrue);
        await run.select('goal', 'learn');
        expect(run.session.screen.id, 'topics');
        // Değişen yanıt yeniden bildirilir.
        expect(run.answers, <List<String>>[
          <String>['goal', 'home'],
          <String>['goal', 'learn'],
        ]);
        run.session.skip();
        run.session.skip();
        await run.session.perform(_complete);
        expect(run.results.single.answers, <String, List<String>>{
          'goal': <String>['learn'],
        });
        expect(
          run.events.any((FlowSessionEvent e) => e.questionId == 'topics'),
          isFalse,
        );
      },
    );

    test(
      'zorunlu soru yanıtlanmadan ilerletmez; back, close ve openUrl etkindir',
      () async {
        final _Run run = _Run(
          exampleFlow(
            screens: <Map<String, dynamic>>[
              flowScreen('one', <Map<String, dynamic>>[
                flowChoice('multiChoice', 'q'),
                flowButton(flowNext),
                flowButton(<String, dynamic>{'type': 'complete'}),
                flowButton(<String, dynamic>{
                  'type': 'goTo',
                  'screenId': 'two',
                }),
                flowButton(<String, dynamic>{
                  'type': 'requestNotifications',
                  'then': 'stay',
                }),
                flowButton(<String, dynamic>{
                  'type': 'showPaywall',
                  'placement': 'p',
                }),
                flowButton(<String, dynamic>{
                  'type': 'openUrl',
                  'url': 'https://a.b',
                }),
              ]),
              flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
            ],
          ),
        );
        for (int i = 0; i < 5; i++) {
          expect(run.session.isEnabled(run.button(i)), isFalse);
          await run.session.perform(run.button(i));
        }
        expect(run.session.screen.id, 'one');
        expect(run.session.isBusy, isFalse);
        expect(run.placements, isEmpty);
        expect(run.session.isEnabled(const FlowBackAction()), isTrue);
        expect(run.session.isEnabled(const FlowCloseAction()), isTrue);
        expect(run.session.isEnabled(run.button(5)), isTrue);
        await run.session.perform(run.button(5));
        expect(run.urls, <Uri>[Uri.parse('https://a.b')]);
        await run.session.perform(const FlowBackAction());
        expect(run.session.screen.id, 'one');

        await run.select('q', 'a');
        await run.select('q', 'a');
        expect(
          run.session.isEnabled(_next),
          isFalse,
          reason: 'kaldırılan seçim yanıt sayılmaz',
        );
        await run.select('q', 'b');
        await run.session.perform(_next);
        expect(run.answers, <List<String>>[
          <String>['q', 'b'],
        ]);
        expect(run.session.screen.id, 'two');
      },
    );

    test(
      'yanıtı yalnız değişince yeniden, temizlenen yanıtı boş listeyle bildirir',
      () async {
        final _Run run = _Run(
          exampleFlow(
            screens: <Map<String, dynamic>>[
              flowScreen('one', <Map<String, dynamic>>[
                flowChoice(
                  'multiChoice',
                  'q',
                  extra: <String, dynamic>{'required': false},
                ),
                flowButton(flowNext),
              ]),
              flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
            ],
          ),
        );
        await run.session.perform(_next);
        expect(
          run.answers,
          isEmpty,
          reason: 'hiç yanıtlanmayan soru bildirilmez',
        );
        run.session.back();
        await run.select('q', 'a');
        await run.session.perform(_next);
        run.session.back();
        await run.session.perform(_next);
        expect(run.answers, <List<String>>[
          <String>['q', 'a'],
        ]);
        run.session.back();
        await run.select('q', 'a');
        await run.session.perform(_next);
        expect(run.answers, <List<String>>[
          <String>['q', 'a'],
          <String>['q'],
        ]);
        await run.session.perform(_next);
        expect(run.results.single.status, FlowResultStatus.completed);
        expect(run.results.single.answers, isEmpty);
      },
    );

    test(
      'atlama, geri ve kapatma yanıt göndermez; goTo geçmişe yazılır',
      () async {
        final _Run run = _Run(
          exampleFlow(
            screens: <Map<String, dynamic>>[
              flowScreen(
                'one',
                <Map<String, dynamic>>[
                  flowChoice('singleChoice', 'q'),
                  flowButton(flowNext),
                ],
                skip: <String, dynamic>{'type': 'goTo', 'screenId': 'three'},
              ),
              flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
              flowScreen('three', <Map<String, dynamic>>[
                flowChoice('singleChoice', 'r'),
                flowButton(flowNext),
              ]),
            ],
          ),
        );
        expect(run.session.showsBackButton, isFalse);
        await run.select('q', 'a');
        run.session.skip();
        expect(run.session.screen.id, 'three');
        await run.select('r', 'b');
        run.session.back();
        expect(run.session.screen.id, 'one');
        expect(run.isSelected('q', 'a'), isTrue);
        run.session.close();
        run.session.close();
        await run.session.perform(_next);
        run.session.skip();
        expect(run.answers, isEmpty);
        expect(run.types.sublist(run.types.length - 2), <String>[
          'flow_screen_viewed',
          'flow_dismissed',
        ]);
        final FlowResult result = run.results.single;
        expect(result.status, FlowResultStatus.dismissed);
        expect(result.answers, isEmpty);
        expect(result.lastScreenId, 'one');
      },
    );

    test(
      'paywall sürerken diğer eylemleri yok sayar, then değerini uygular',
      () async {
        for (final (String? then, String expected) in <(String?, String)>[
          (null, 'two'),
          ('stay', 'one'),
          ('complete', 'one'),
        ]) {
          final Completer<void> paywall = Completer<void>();
          final List<String> placements = <String>[];
          final _Run run = _Run(
            exampleFlow(
              screens: <Map<String, dynamic>>[
                flowScreen('one', <Map<String, dynamic>>[
                  flowChoice('singleChoice', 'q'),
                  flowButton(<String, dynamic>{
                    'type': 'showPaywall',
                    'placement': 'p',
                    'then': ?then,
                  }),
                ], skip: flowNext),
                flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
              ],
            ),
            showPaywall: (String placement) {
              placements.add(placement);
              return paywall.future;
            },
          );
          await run.select('q', 'a');
          final Future<void> pending = run.session.perform(run.button());
          expect(placements, <String>['p']);
          expect(run.session.isBusy, isTrue);
          final int count = run.events.length;
          await run.session.perform(run.button());
          await run.select('q', 'b');
          run.session
            ..skip()
            ..back()
            ..systemBack();
          expect(placements, hasLength(1));
          expect(run.events, hasLength(count));
          expect(run.isSelected('q', 'a'), isTrue);

          paywall.complete();
          await pending;
          expect(run.session.isBusy, isFalse);
          expect(run.session.screen.id, expected);
          expect(
            run.session.result?.status,
            then == 'complete' ? FlowResultStatus.completed : null,
          );
          expect(
            run.answers,
            then == 'stay'
                ? isEmpty
                : <List<String>>[
                    <String>['q', 'a'],
                  ],
          );
        }
      },
    );

    test('paywall gösterilemezse akış then ile sürer', () async {
      final _Run run = _Run(
        exampleFlow(
          screens: <Map<String, dynamic>>[
            flowScreen('one', <Map<String, dynamic>>[
              flowButton(<String, dynamic>{
                'type': 'showPaywall',
                'placement': 'p',
              }),
            ]),
            flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
          ],
        ),
        showPaywall: (String placement) async => throw const MonaryoException(
          code: MonaryoErrorCode.paywallNotFound,
          message: 'yok',
        ),
      );
      await run.session.perform(run.button());
      expect(run.session.isBusy, isFalse);
      expect(run.session.screen.id, 'two');
    });

    test(
      'bildirim iznini geri çağrıya bırakır; ret, hata ya da eksik geri çağrı akışı durdurmaz',
      () async {
        List<Map<String, dynamic>> screens() => <Map<String, dynamic>>[
          flowScreen('one', <Map<String, dynamic>>[
            flowButton(<String, dynamic>{'type': 'requestNotifications'}),
          ]),
          flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
        ];
        for (final bool granted in <bool>[true, false]) {
          int calls = 0;
          final _Run run = _Run(
            exampleFlow(screens: screens()),
            requestNotifications: () async {
              calls++;
              return granted;
            },
          );
          await run.session.perform(run.button());
          expect(calls, 1);
          expect(run.session.screen.id, 'two');
        }

        final _Run failing = _Run(
          exampleFlow(screens: screens()),
          requestNotifications: () async =>
              throw StateError('izin penceresi yok'),
        );
        await failing.session.perform(failing.button());
        expect(failing.session.screen.id, 'two');

        final _Run missing = _Run(exampleFlow(screens: screens()));
        await missing.session.perform(missing.button());
        expect(missing.session.isBusy, isFalse);
        expect(missing.session.screen.id, 'two');
      },
    );

    test(
      'izin beklenirken kapatılan akış geç gelen sonuçla ikinci kez bitmez',
      () async {
        final Completer<bool> permission = Completer<bool>();
        final _Run run = _Run(
          exampleFlow(
            screens: <Map<String, dynamic>>[
              flowScreen('one', <Map<String, dynamic>>[
                flowButton(<String, dynamic>{'type': 'requestNotifications'}),
              ]),
              flowScreen('two', <Map<String, dynamic>>[flowButton(flowNext)]),
            ],
          ),
          requestNotifications: () => permission.future,
        );
        final Future<void> pending = run.session.perform(run.button());
        run.session.close();
        permission.complete(true);
        await pending;
        expect(run.results.single.status, FlowResultStatus.dismissed);
        expect(run.results.single.lastScreenId, 'one');
        expect(
          run.types.where((String t) => t == 'flow_dismissed'),
          hasLength(1),
        );
      },
    );

    test(
      'sistem geri hareketi önce geri döner, sonra izin varsa kapatır, yoksa etkisizdir',
      () async {
        final _Run locked = _Run(
          exampleFlow(
            screens: _twoScreens(),
            overrides: <String, dynamic>{'closeButton': false},
          ),
        );
        await locked.session.perform(_next);
        locked.session.systemBack();
        expect(locked.session.screen.id, 'one');
        locked.session.systemBack();
        expect(locked.session.result, isNull);

        final _Run closable = _Run(
          exampleFlow(
            screens: _twoScreens(),
            overrides: <String, dynamic>{
              'closeButton': true,
              'backButton': false,
            },
          ),
        );
        await closable.session.perform(_next);
        expect(closable.session.showsBackButton, isFalse);
        closable.session.systemBack();
        expect(closable.results.single.status, FlowResultStatus.dismissed);
        expect(closable.results.single.lastScreenId, 'two');
      },
    );

    test(
      'hiç görünmeyen akış kapatılınca olay üretmez ama sonucu bildirir',
      () {
        final _Run run = _Run(
          exampleFlow(screens: _twoScreens()),
          start: false,
        );
        run.session.close();
        run.session.start();
        expect(run.events, isEmpty);
        expect(run.results.single.status, FlowResultStatus.dismissed);
        expect(run.results.single.lastScreenId, 'one');
      },
    );
  });
}
