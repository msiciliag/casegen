import 'dart:async';
import 'dart:convert';

import 'package:casegen/language.dart';
import 'package:casegen/radar.dart';
import 'package:casegen/radar_data.dart';
import 'package:casegen/rounds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> story(
  int id, {
  String? title,
  List<int> kids = const [],
}) => {
  'id': id,
  'type': 'story',
  'title': title ?? 'A new compiler $id',
  'time': 1740000000,
  'score': 55,
  'descendants': kids.length,
  'kids': kids,
  'url': 'https://example.org/article/$id',
};

Map<String, dynamic> reply(
  int id,
  String who,
  String words, {
  int parent = 1,
}) => {'id': id, 'type': 'comment', 'by': who, 'parent': parent, 'text': words};

class MemoryCache extends RadarCache {
  RadarEdition? value;
  final searches = <String, RadarEdition>{};
  MemoryCache([this.value]);
  @override
  Future<RadarEdition?> read({String key = 'best'}) async =>
      key == 'best' ? value : searches[key];
  @override
  Future<void> save(RadarEdition edition, {String key = 'best'}) async {
    if (key == 'best') {
      value = edition;
    } else {
      searches[key] = edition;
    }
  }
}

RadarApi fixture(Map<String, dynamic> items) => RadarApi(
  createClient: () => MockClient((req) async {
    expect(req.url.host, 'hacker-news.firebaseio.com');
    return http.Response(
      utf8.decode(utf8.encode(jsonEncode(items[req.url.path]))),
      200,
      headers: {'Content-Type': 'application/json; charset=utf-8'},
    );
  }),
);

void main() {
  group('Selected voice evidence', () {
    final live = radarRound(RadarStory.parse(story(1))!, const [
      RadarComment(21, 'seltzered_', 'Saved excerpt from the selected author.'),
      RadarComment(22, 'other', 'Another participant’s original words.'),
    ]);
    final curated = CaseRound.fromJson({
      ...live.data,
      'id': 'curated',
      'voices': [
        {
          ...live.data['voices'][0],
          'es': 'Paráfrasis ES.',
          'en': 'Paraphrase EN.',
        },
        live.data['voices'][1],
      ],
    });
    final items = {
      '/v0/item/21.json': reply(
        21,
        'seltzered_',
        '<p>Labels &amp; filters.</p>',
        parent: 8,
      ),
      '/v0/item/8.json': reply(
        8,
        'parent',
        'The parent has a separate opinion.',
      ),
      '/v0/item/1.json': story(1),
    };

    test(
      'only reads the selected author and checks the full ancestry',
      () async {
        final result = await fixture(
          items,
        ).voiceEvidence(curated, 0, language: 'es');
        expect(result, (text: 'Labels & filters.', isOriginal: true));
        final direct = fixture({
          ...items,
          '/v0/item/21.json': reply(21, 'seltzered_', 'Direct reply.'),
        });
        expect(await direct.voiceEvidence(curated, 0, language: 'en'), (
          text: 'Direct reply.',
          isOriginal: true,
        ));
      },
    );

    test(
      'invalid identity, ancestry, content and offline use the labelled paraphrase',
      () async {
        for (final (path, replacement) in [
          ('/v0/item/21.json', reply(21, 'someone_else', 'I use Gmail.')),
          ('/v0/item/21.json', reply(999, 'seltzered_', 'Unrelated comment.')),
          (
            '/v0/item/21.json',
            reply(21, 'seltzered_', '<script>removed</script>'),
          ),
          (
            '/v0/item/21.json',
            {...items['/v0/item/21.json']!, 'deleted': true},
          ),
          ('/v0/item/8.json', story(8)),
          ('/v0/item/8.json', reply(8, 'parent', 'Cycle', parent: 21)),
          ('/v0/item/1.json', reply(1, 'other', 'Unexpected root')),
        ]) {
          expect(
            await fixture({
              ...items,
              path: replacement,
            }).voiceEvidence(curated, 0, language: 'es'),
            (text: 'Paráfrasis ES.', isOriginal: false),
          );
        }
        final offline = RadarApi(
          createClient: () => MockClient((_) async => http.Response('', 503)),
        );
        expect(await offline.voiceEvidence(curated, 0, language: 'en'), (
          text: 'Paraphrase EN.',
          isOriginal: false,
        ));
      },
    );

    testWidgets('a slow request returns the saved paraphrase', (tester) async {
      final response = Completer<http.Response>();
      final api = RadarApi(
        createClient: () => MockClient((_) => response.future),
      );
      final evidence = api.voiceEvidence(curated, 0, language: 'es');
      await tester.pump(const Duration(seconds: 7));
      expect(await evidence, (text: 'Paráfrasis ES.', isOriginal: false));
      response.complete(http.Response('null', 200));
      await tester.pump();
    });

    test('a live round uses the saved original offline', () async {
      final api = RadarApi(
        createClient: () => throw StateError('Unexpected HTTP request'),
      );
      expect(await api.voiceEvidence(live, 1, language: 'es'), (
        text: live.voices[1].en,
        isOriginal: true,
      ));
    });
  });

  test(
    'HN items preserve rank, bound parallel requests and skip missing or removed stories',
    () async {
      var pending = 0, peak = 0;
      final api = RadarApi(
        createClient: () => MockClient((r) async {
          dynamic response;
          if (r.url.path == '/v0/beststories.json') {
            response = [3, 5, 1, 5, ...List.generate(12, (i) => i + 10)];
          } else {
            final id = int.parse(r.url.pathSegments.last.split('.').first);
            pending++;
            if (pending > peak) peak = pending;
            await Future<void>.delayed(const Duration(milliseconds: 3));
            pending--;
            response = switch (id) {
              3 => null,
              10 => {...story(10), 'dead': true},
              11 => {...story(11), 'deleted': true},
              12 => {...story(12), 'type': 'job'},
              _ => story(id),
            };
          }
          return http.Response(jsonEncode(response), 200);
        }),
      );
      final edition = await api.fetch();
      expect(edition.stories.map((s) => s.id), [
        5,
        1,
        ...List.generate(9, (i) => i + 13),
      ]);
      expect(peak, inInclusiveRange(2, 6));
      expect(
        RadarStory.parse({...story(5), 'url': 'javascript:alert(1)'})!.article,
        isNull,
      );
    },
  );

  test(
    'thread retains two distinct original authors and URLs, decodes entities and drops unsafe markup',
    () async {
      final c = RadarStory.parse(
        story(
          1,
          title: 'The Flutter &amp; Dart browser',
          kids: [2, 3, 4, 5, 6, 7, 8],
        ),
      )!;
      final api = fixture({
        '/v0/item/2.json': {
          ...reply(2, 'ghost', 'Unpublished comment in the same discussion.'),
          'dead': true,
        },
        '/v0/item/3.json': reply(
          3,
          'somebody',
          'This opinion is in an entirely different submission.',
          parent: 10,
        ),
        '/v0/item/4.json': reply(
          4,
          'a',
          '<p>First line &amp; evidence<br>Here&#39;s some context.</p><script>doBad()</script>',
        ),
        '/v0/item/5.json': reply(
          5,
          'a',
          'Another long comment from exactly the same person.',
        ),
        '/v0/item/6.json': reply(
          6,
          'b',
          '<p>First line &amp; evidence<br>Here&#39;s some context.</p>',
        ),
        '/v0/item/7.json': reply(
          7,
          'c',
          'I tried this yesterday. I would wait for better data before applying it.',
        ),
      });
      final comments = await api.comments(c);
      expect(c.title, 'The Flutter & Dart browser');
      expect(comments.map((r) => r.id), [4, 7]);
      expect(
        comments.first.text,
        "First line & evidence\nHere's some context.",
      );
      expect(radarMatches(c, {'@flutter'}), isTrue);
      expect(radarMatches(c, {'tech'}), isTrue);
      expect(radarMatches(c, {'culture'}), isFalse);
      final round = radarRound(c, comments);
      expect(round.es.reveal, isEmpty);
      expect(round.es.options, [
        'Partir de la observación de @a',
        'Partir de la observación de @c',
      ]);
      expect(round.en.options.first, contains('@a'));
      expect(round.voices.first.url, endsWith('id=4'));
      expect(round.voices.first.es, comments.first.text);
      expect(round.voices.first.en, comments.first.text);
      expect(() => radarRound(c, [comments.first]), throwsFormatException);
    },
  );

  test(
    'keyword search prefilters candidates, then checks the authoritative story',
    () async {
      final lookedUp = <int>[];
      final api = RadarApi(
        createClient: () => MockClient((req) async {
          if (req.url.host == 'hn.algolia.com') {
            expect(req.url.queryParameters['queryType'], 'prefixNone');
            expect(req.url.queryParameters['typoTolerance'], 'false');
            return http.Response(
              jsonEncode({
                'hits': [
                  for (var i = 1; i < 17; i++)
                    {'objectID': '$i', 'title': 'Ian Murdock'},
                  for (var i = 20; i < 44; i++)
                    {'objectID': '$i', 'title': 'IA research'},
                  {
                    'objectID': '90',
                    'title': 'IA outside the hydration budget',
                  },
                ],
              }),
              200,
            );
          }
          final id = int.parse(req.url.pathSegments.last.split('.').first);
          lookedUp.add(id);
          return http.Response(
            jsonEncode({
              ...story(id, title: 'Archived story', kids: [200, 201]),
              if (id == 38) 'text': 'A paper on <i>IA</i>.',
              if (id == 39) 'url': 'https://ia.example.org/paper',
            }),
            200,
          );
        }),
      );
      final result = await api.search('ia');
      expect(lookedUp, unorderedEquals(List.generate(24, (i) => i + 20)));
      expect(result.edition.stories.map((story) => story.id), [38, 39]);
      expect(result.partial, isFalse);
    },
  );

  testWidgets(
    'offline cached stories can be read, and an unavailable discussion cannot start a game',
    (t) async {
      appLanguage.value = 'es';
      final storyA = RadarStory.parse(story(42))!;
      final cache = MemoryCache((
        fetched: DateTime.utc(2026, 1, 1),
        stories: [storyA],
      ));
      final client = RadarApi(
        createClient: () => MockClient((r) async => http.Response('', 503)),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                RadarScreen(
                  interests: const {},
                  offTopic: false,
                  api: client,
                  cache: cache,
                  onPlay: (_) async => fail('Unexpected game'),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(storyA.title), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(cache.value!.stories.single.id, 42);
      await t.tap(find.text(storyA.title));
      await t.pumpAndSettle();
      expect(find.text('Leer el artículo'), findsOneWidget);
      expect(find.text('Abrir el hilo en Hacker News'), findsOneWidget);
      expect(find.text('Defender mi decisión'), findsNothing);
    },
  );

  testWidgets(
    'personalized story and real replies start a game while Offtopic uses the other story',
    (t) async {
      appLanguage.value = 'en';
      addTearDown(() => appLanguage.value = 'es');
      final api = fixture({
        '/v0/beststories.json': [1, 9],
        '/v0/item/1.json': story(
          1,
          title: 'An interface for Flutter',
          kids: [2, 3],
        ),
        '/v0/item/9.json': story(9, title: 'A lost silent film'),
        '/v0/item/2.json': reply(
          2,
          'blue',
          'It will need a bigger set of tests before I use it.',
        ),
        '/v0/item/3.json': reply(
          3,
          'green',
          'We use a small pilot first and it works well for us.',
        ),
      });
      CaseRound? played;
      final cache = MemoryCache();
      Widget page(bool off) => MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              RadarScreen(
                interests: const {'@flutter'},
                offTopic: off,
                api: api,
                cache: cache,
                onPlay: (c) async => played = c,
              ),
            ],
          ),
        ),
      );
      await t.pumpWidget(page(false));
      await t.pumpAndSettle();
      expect(find.text('A lost silent film'), findsNothing);
      await t.tap(find.text('An interface for Flutter'));
      await t.pumpAndSettle();
      final action = find.text('Defend my decision');
      final arguments = find.byType(SelectableText);
      expect(arguments, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        expect(
          t.getBottomLeft(action).dy,
          lessThan(t.getTopLeft(arguments.at(i)).dy),
        );
      }
      await t.tap(action);
      await t.pumpAndSettle();
      expect(played?.voices.map((v) => v.author), ['blue', 'green']);
      await t.pumpWidget(page(true));
      await t.pumpAndSettle();
      expect(find.text('An interface for Flutter'), findsNothing);
      expect(find.text('A lost silent film'), findsOneWidget);
    },
  );
  testWidgets(
    'a keyword search is opt-in and incomplete responses preserve the last successful search',
    (t) async {
      appLanguage.value = 'es';
      var searches = 0;
      var status = 200;
      var partial = false;
      final api = RadarApi(
        createClient: () => MockClient((req) async {
          final dynamic payload;
          if (req.url.host == 'hn.algolia.com') {
            searches++;
            expect(req.url.queryParameters['query'], 'nintendo');
            expect(req.url.queryParameters['tags'], 'story');
            expect(req.url.queryParameters['numericFilters'], 'num_comments>1');
            if (status != 200) return http.Response('', status);
            payload = {
              'hits': [
                {'objectID': partial ? '71' : '60', 'title': 'A Nintendo game'},
                {
                  'objectID': '61',
                  'title': 'Console',
                  '_snippetResult': {
                    'story_text': {'value': 'The <em>Nintendo</em> release'},
                  },
                },
              ],
            };
          } else {
            expect(req.url.host, 'hacker-news.firebaseio.com');
            if (req.url.path.contains('beststories')) {
              payload = [10];
            } else {
              final id = int.parse(req.url.pathSegments.last.split('.').first);
              if (id == 61 && partial) return http.Response('', 503);
              payload = id == 10
                  ? story(10)
                  : story(id, title: 'Nintendo story $id', kids: [2, 3]);
            }
          }
          return http.Response(jsonEncode(payload), 200);
        }),
      );
      final cache = MemoryCache();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                RadarScreen(
                  interests: const {'@nintendo', '@flutter'},
                  offTopic: false,
                  api: api,
                  cache: cache,
                  onPlay: (_) async {},
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(searches, 0);
      expect(
        find.text('Sin coincidencias en las historias actuales.'),
        findsOneWidget,
      );
      final button = find.text('Buscar «nintendo» en Hacker News');
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.text('Nintendo story 60'), findsOneWidget);
      expect(cache.searches['query:nintendo']!.stories.map((s) => s.id), [
        60,
        61,
      ]);
      partial = true;
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.text('Algunas historias no han cargado.'), findsOneWidget);
      expect(find.text('Nintendo story 71'), findsOneWidget);
      expect(cache.searches['query:nintendo']!.stories.map((s) => s.id), [
        60,
        61,
      ]);
      // Older versions cached prefix hits and other irrelevant search results.
      final saved = cache.searches['query:nintendo']!;
      cache.searches['query:nintendo'] = (
        fetched: saved.fetched,
        stories: [
          ...saved.stories,
          RadarStory.parse(story(200, title: 'A new Flutter release'))!,
          RadarStory.parse(story(201, title: 'NintendoLand festival'))!,
        ],
      );
      status = 503;
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.text('Nintendo story 60'), findsOneWidget);
      expect(find.text('A new Flutter release'), findsNothing);
      expect(find.text('NintendoLand festival'), findsNothing);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(cache.value!.stories.single.id, 10);
      expect(searches, 3);
    },
  );
  testWidgets(
    'a saved live draft resumes offline without loading the discussion',
    (t) async {
      appLanguage.value = 'es';
      final article = RadarStory.parse(
        story(12, title: 'The Flutter compiler'),
      )!;
      final draft = radarRound(article, const [
        RadarComment(30, 'p0', 'A first observation.'),
        RadarComment(31, 'p1', 'A second observation.'),
      ]);
      final saved = SavedRound(
        draft,
        const RoundProgress(argument: 'My draft.'),
      );
      final paths = <String>[];
      final offline = RadarApi(
        createClient: () => MockClient((req) async {
          paths.add(req.url.path);
          return http.Response('', 503);
        }),
      );
      CaseRound? resumed;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                RadarScreen(
                  interests: const {'@flutter'},
                  offTopic: false,
                  saved: {draft.id: saved},
                  api: offline,
                  cache: MemoryCache(),
                  onPlay: (r) async {
                    resumed = r;
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('The Flutter compiler'), findsOneWidget);
      await t.tap(find.text('Retomar mi defensa'));
      await t.pumpAndSettle();
      expect(resumed, same(draft));
      expect(paths, ['/v0/beststories.json']);
    },
  );

  testWidgets(
    'live and editorial defenses share a thread, while reading alone leaves the story available',
    (t) async {
      appLanguage.value = 'es';
      final article = RadarStory.parse(
        story(35, title: 'The archived debate'),
      )!;
      final seed = radarRound(article, const [
        RadarComment(40, 'r0', 'A point to start with.'),
        RadarComment(41, 'r1', 'A point for the reply.'),
      ]);
      final curated = CaseRound.fromJson({
        ...seed.data,
        'id': 'editorial-debate',
        'threadUrl': 'https://news.ycombinator.com/item?ref=archive&id=35',
      });
      final saved = SavedRound(
        curated,
        const RoundProgress(locked: true, complete: true),
      );
      final api = fixture({
        '/v0/beststories.json': [35, 36],
        '/v0/item/35.json': article.raw,
        '/v0/item/36.json': story(36, title: 'The unread discussion'),
      });
      final cache = MemoryCache();
      CaseRound? resumed;
      Widget page(SavedRound progress) => MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              RadarScreen(
                interests: const {},
                offTopic: false,
                saved: {curated.id: progress},
                api: api,
                cache: cache,
                onPlay: (r) async {
                  resumed = r;
                },
              ),
            ],
          ),
        ),
      );
      await t.pumpWidget(page(saved));
      await t.pumpAndSettle();
      expect(find.text('The archived debate'), findsNothing);
      await t.tap(find.text('The unread discussion'));
      await t.pumpAndSettle();
      expect(find.text('Leer el artículo'), findsOneWidget);
      Navigator.of(t.element(find.text('Leer el artículo'))).pop();
      await t.pumpAndSettle();
      expect(find.text('The unread discussion'), findsOneWidget);
      await t.pumpWidget(
        page(
          SavedRound(
            curated,
            const RoundProgress(locked: true, argument: 'My opinion'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('The archived debate'), findsOneWidget);
      await t.tap(find.text('Retomar mi defensa'));
      await t.pumpAndSettle();
      expect(resumed, same(curated));
    },
  );
}
