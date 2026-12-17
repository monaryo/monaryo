import 'dart:ui' show Brightness, Locale, TextDirection;

import 'package:flutter_test/flutter_test.dart';
import 'package:monaryo_flutter/monaryo_flutter.dart';
import 'package:monaryo_flutter/src/flow/flow_render_model.dart';

import 'test_helpers.dart';

Matcher _throwsCode(String code) => throwsA(
  isA<MonaryoException>().having((MonaryoException e) => e.code, 'code', code),
);

bool _isFallback(FlowComponent component) =>
    component is FlowButtonComponent &&
    component.textKey == 'flow.skip' &&
    component.style == FlowButtonStyle.primary &&
    component.action is FlowNextAction;

void main() {
  group('FlowDocument', () {
    test('sözleşmedeki örnek belgeyi varsayılanlarla çözer', () {
      final MonaryoFlow flow = exampleFlow();
      final FlowDocument doc = flow.document;
      expect(flow.id, 'onboarding');
      expect(flow.version, 3);
      expect(doc.schemaVersion, 1);
      expect(doc.defaultLocale, 'tr');
      expect(doc.progressBar, isTrue);
      expect(doc.backButton, isTrue);
      expect(doc.closeButton, isFalse);
      expect(doc.theme.cornerRadius, 12);
      expect(doc.strings.keys, unorderedEquals(<String>['tr', 'en']));
      expect(doc.screens.map((FlowScreen s) => s.id), <String>[
        'welcome',
        'goal',
        'topics',
        'notifications',
        'offer',
      ]);

      final List<FlowComponent> welcome = doc.screens[0].components;
      final FlowImageComponent image = welcome[0] as FlowImageComponent;
      expect(image.url, 'https://cdn.monaryo.com/paywall/hero.png');
      expect(image.aspectRatio, 1.78);
      expect(image.fit, PaywallImageFit.cover);
      expect(image.altKey, isNull);
      expect((welcome[1] as FlowTitleComponent).textKey, 'welcomeTitle');
      expect((welcome[2] as FlowSubtitleComponent).textKey, 'welcomeBody');
      final FlowButtonComponent start = welcome[3] as FlowButtonComponent;
      expect(start.textKey, 'start');
      expect(start.style, FlowButtonStyle.primary);
      expect(start.action, isA<FlowNextAction>());
      final FlowButtonComponent link = welcome[4] as FlowButtonComponent;
      expect(link.style, FlowButtonStyle.link);
      expect(
        (link.action as FlowOpenUrlAction).url,
        Uri.parse('https://monaryo.com/legal/privacy'),
      );

      final FlowChoiceComponent goal = doc.screens[1].questions.single;
      expect(goal.id, 'goal');
      expect(goal.allowsMultiple, isFalse);
      expect(goal.isRequired, isTrue);
      expect(goal.titleKey, isNull);
      expect(goal.options.map((FlowOption o) => o.id), <String>[
        'work',
        'home',
        'learn',
      ]);
      expect(goal.options[1].icon, PaywallFeatureIcon.heart);
      expect(
        (goal.options[1].action as FlowGoToAction).screenId,
        'notifications',
      );

      expect(doc.screens[2].skip?.action, isA<FlowNextAction>());
      expect(doc.screens[2].skip?.textKey, 'flow.skip');
      final List<FlowComponent> notifications = doc.screens[3].components;
      expect(
        (notifications[0] as FlowIconComponent).icon,
        PaywallFeatureIcon.sparkle,
      );
      expect((notifications[2] as FlowFeaturesComponent).items, hasLength(2));
      expect((notifications[3] as FlowSpacerComponent).size, 16);
      expect(
        ((notifications[4] as FlowButtonComponent).action
                as FlowRequestNotificationsAction)
            .then,
        FlowThen.next,
      );
      final FlowShowPaywallAction paywall =
          (doc.screens[4].components[3] as FlowButtonComponent).action
              as FlowShowPaywallAction;
      expect(paywall.placement, 'onboarding');
      expect(paywall.then, FlowThen.complete);
      expect(
        (doc.screens[4].components[4] as FlowButtonComponent).style,
        FlowButtonStyle.secondary,
      );
    });

    test('sorunun öznitelik anahtarını okur', () {
      final FlowDocument doc = exampleFlow().document;
      expect(doc.screens[1].questions.single.attributeKey, 'onboarding_goal');
      final FlowChoiceComponent topics = doc.screens[2].questions.single;
      expect(topics.attributeKey, 'onboarding_topics');
      expect(topics.allowsMultiple, isTrue);
      expect(topics.titleKey, 'topicsQuestion');
      final FlowDocument plain = exampleFlow(
        screens: <Map<String, dynamic>>[
          flowScreen('one', <Map<String, dynamic>>[
            flowChoice('singleChoice', 'q'),
            flowButton(flowNext),
          ]),
        ],
      ).document;
      expect(plain.screens.single.questions.single.attributeKey, isNull);
    });

    test('tanınmayan ya da bozuk bileşen, eylem ve alanlar hata vermez', () {
      final FlowDocument doc = FlowDocument.fromJson(
        exampleFlowDocument(
          overrides: <String, dynamic>{
            'yeni': true,
            'screens': <Object?>[
              <String, dynamic>{
                'id': 'one',
                'yeni': 1,
                'components': <Object?>[
                  <String, dynamic>{'type': 'video', 'url': 'x'},
                  <String, dynamic>{'url': 'x'},
                  <String, dynamic>{'type': 'title'},
                  <String, dynamic>{
                    'type': 'title',
                    'textKey': 'start',
                    'renk': 'x',
                  },
                  <String, dynamic>{
                    'type': 'features',
                    'items': <Object?>[
                      <String, dynamic>{'icon': 'rocket', 'titleKey': 'start'},
                    ],
                  },
                  flowChoice(
                    'singleChoice',
                    'q',
                    extra: <String, dynamic>{
                      'options': <Object?>[
                        <String, dynamic>{
                          'id': 'a',
                          'textKey': 'start',
                          'icon': 'rocket',
                          'action': <String, dynamic>{'type': 'teleport'},
                        },
                        <String, dynamic>{
                          'id': 'b',
                          'textKey': 'start',
                          'action': flowNext,
                        },
                        <String, dynamic>{
                          'id': 'c',
                          'textKey': 'start',
                          'action': <String, dynamic>{'type': 'back'},
                        },
                      ],
                    },
                  ),
                  flowChoice(
                    'singleChoice',
                    'empty',
                    extra: <String, dynamic>{'options': <Object?>[]},
                  ),
                  flowButton(<String, dynamic>{'type': 'teleport'}),
                  flowButton(<String, dynamic>{
                    'type': 'openUrl',
                    'url': 'http://a.b',
                  }),
                  flowButton(<String, dynamic>{'type': 'showPaywall'}),
                  42,
                  null,
                ],
              },
              'x',
              <String, dynamic>{
                'components': <Object?>[flowButton(flowNext)],
              },
              <String, dynamic>{
                'id': 'one',
                'components': <Object?>[flowButton(flowNext)],
              },
            ],
          },
        ),
      );
      // Kimliksiz ve yinelenen ekranlar yok sayılır.
      expect(doc.screens.map((FlowScreen s) => s.id), <String>['one']);
      final List<FlowComponent> components = doc.screens.single.components;
      expect(components, hasLength(4));
      expect((components[0] as FlowTitleComponent).textKey, 'start');
      final FlowFeaturesComponent features =
          components[1] as FlowFeaturesComponent;
      expect(features.items.single.titleKey, 'start');
      expect(features.items.single.icon, PaywallFeatureIcon.check);
      final FlowChoiceComponent question = components[2] as FlowChoiceComponent;
      expect(question.options.map((FlowOption o) => o.id), <String>[
        'a',
        'b',
        'c',
      ]);
      expect(question.options[0].action, isNull);
      expect(question.options[1].action, isA<FlowNextAction>());
      expect(question.options[2].action, isNull);
      // Seçeneklerin hepsi ilerletmediği için kurtarma düğmesi eklenir.
      expect(_isFallback(components[3]), isTrue);
    });

    test(
      'ilerleme yolu kalmayan ekrana flow.skip metinli next düğmesi ekler',
      () {
        final FlowDocument doc = exampleFlow(
          screens: <Map<String, dynamic>>[
            flowScreen('one', <Map<String, dynamic>>[
              <String, dynamic>{'type': 'video'},
              <String, dynamic>{'type': 'title', 'textKey': 'start'},
              flowButton(<String, dynamic>{'type': 'teleport'}),
            ]),
            flowScreen('two', <Map<String, dynamic>>[
              flowButton(<String, dynamic>{'type': 'back'}),
              flowButton(<String, dynamic>{
                'type': 'showPaywall',
                'placement': 'p',
                'then': 'stay',
              }),
            ]),
            flowScreen('three', <Map<String, dynamic>>[
              <String, dynamic>{'type': 'title', 'textKey': 'start'},
            ], skip: flowNext),
            flowScreen('four', <Map<String, dynamic>>[
              flowButton(<String, dynamic>{'type': 'requestNotifications'}),
            ]),
            flowScreen('five', <Map<String, dynamic>>[
              flowButton(<String, dynamic>{
                'type': 'showPaywall',
                'placement': 'p',
                'then': 'yeni',
              }),
            ]),
          ],
        ).document;
        expect(doc.screens[0].components, hasLength(2));
        expect(_isFallback(doc.screens[0].components.last), isTrue);
        expect(doc.screens[1].components, hasLength(3));
        expect(_isFallback(doc.screens[1].components.last), isTrue);
        expect(doc.screens[2].components, hasLength(1));
        expect(doc.screens[2].hasForwardPath, isTrue);
        expect(doc.screens[3].components, hasLength(1));
        expect(
          ((doc.screens[3].components.single as FlowButtonComponent).action
                  as FlowRequestNotificationsAction)
              .then,
          FlowThen.next,
        );
        // Tanınmayan `then` değeri varsayılan `next` sayılır.
        expect(
          ((doc.screens[4].components.single as FlowButtonComponent).action
                  as FlowShowPaywallAction)
              .then,
          FlowThen.next,
        );
      },
    );

    test(
      'çok seçimli sorunun seçenek eylemi ve desteklenmeyen atlama düşer',
      () {
        final FlowDocument doc = exampleFlow(
          screens: <Map<String, dynamic>>[
            flowScreen(
              'one',
              <Map<String, dynamic>>[
                flowChoice(
                  'multiChoice',
                  'q',
                  extra: <String, dynamic>{
                    'required': false,
                    'options': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'a',
                        'textKey': 'start',
                        'action': flowNext,
                      },
                      <String, dynamic>{'id': 'b', 'textKey': 'start'},
                    ],
                  },
                ),
                flowButton(flowNext),
              ],
              skip: <String, dynamic>{'type': 'back'},
            ),
          ],
        ).document;
        final FlowChoiceComponent question =
            doc.screens.single.questions.single;
        expect(question.isRequired, isFalse);
        expect(question.options.map((FlowOption o) => o.action), <Object?>[
          null,
          null,
        ]);
        expect(doc.screens.single.skip, isNull);
      },
    );

    test('başka şema sürümü ve çizilebilir ekranı olmayan belge hatadır', () {
      for (final Object? version in <Object?>[0, 2, '1', null]) {
        expect(
          () => FlowDocument.fromJson(
            exampleFlowDocument(
              overrides: <String, dynamic>{'schemaVersion': version},
            ),
          ),
          _throwsCode(MonaryoErrorCode.flowUnsupportedSchema),
        );
      }
      for (final Object? screens in <Object?>[
        <Object?>[],
        null,
        'x',
        <Object?>[
          <String, dynamic>{'id': 'a', 'components': <Object?>[]},
        ],
        <Object?>[
          'x',
          <String, dynamic>{
            'id': 'a',
            'components': <Object?>[
              <String, dynamic>{'type': 'video'},
            ],
          },
        ],
      ]) {
        expect(
          () => FlowDocument.fromJson(
            exampleFlowDocument(
              overrides: <String, dynamic>{'screens': screens},
            ),
          ),
          _throwsCode(MonaryoErrorCode.flowInvalidDocument),
        );
      }
      expect(
        () => FlowDocument.fromJson(
          exampleFlowDocument(
            overrides: <String, dynamic>{
              'strings': <String, dynamic>{'en': <String, dynamic>{}},
            },
          ),
        ),
        _throwsCode(MonaryoErrorCode.flowInvalidDocument),
      );
      expect(
        () => FlowDocument.fromJson(exampleFlowDocument()..remove('theme')),
        _throwsCode(MonaryoErrorCode.flowInvalidDocument),
      );
      expect(
        () => MonaryoFlow.fromJson(<String, dynamic>{
          'id': 'onboarding',
          'document': exampleFlowDocument(),
        }),
        _throwsCode(MonaryoErrorCode.unexpectedResponse),
      );
    });
  });

  group('FlowRenderModel', () {
    FlowRenderModel build(
      FlowDocument doc,
      Locale locale, [
      Brightness brightness = Brightness.light,
    ]) => FlowRenderModel.build(
      document: doc,
      locale: locale,
      brightness: brightness,
    );

    test('yerel ayarı, eksik metni, yazı yönünü ve paleti çözer', () {
      final Map<String, dynamic> json = exampleFlowDocument();
      final Map<String, dynamic> strings =
          json['strings'] as Map<String, dynamic>;
      (strings['en'] as Map<String, dynamic>).remove('start');
      strings['ar'] = <String, dynamic>{'start': 'ابدأ'};
      final FlowDocument doc = FlowDocument.fromJson(json);

      final FlowRenderModel english = build(doc, const Locale('en', 'GB'));
      expect(english.localeTag, 'en');
      expect(english.textDirection, TextDirection.ltr);
      expect(english.text('start'), doc.strings['tr']!['start']);
      expect(english.text('yok'), '');
      expect(english.palette, doc.theme.light);
      expect(english.cornerRadius, 12);
      expect(english.closeLabel, doc.strings['en']!['flow.close']);

      final FlowRenderModel arabic = build(
        doc,
        const Locale('ar', 'SA'),
        Brightness.dark,
      );
      expect(arabic.localeTag, 'ar');
      expect(arabic.textDirection, TextDirection.rtl);
      expect(arabic.text('start'), 'ابدأ');
      expect(arabic.palette, doc.theme.dark);
      expect(build(doc, const Locale('ja')).localeTag, 'tr');
    });
  });
}
