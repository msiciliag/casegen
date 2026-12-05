import 'dart:async';

import 'package:casegen/ai.dart' show Connection, groqEndpoint, groqModel;
import 'package:casegen/language.dart';
import 'package:casegen/round_player.dart';
import 'package:casegen/rounds.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

CaseRound fixture({bool live = false}) {
  final copy = {
    'setup': 'El equipo tiene que decidir si publica la nueva interfaz.',
    'topic': 'Diseño',
    'title': 'Una interfaz en pruebas',
    'prompt': '¿Qué decisión defenderías?',
    'options': ['Ampliar la prueba', 'Publicar para todos'],
    'clues': live
        ? <String>[]
        : ['Hay un prototipo.', 'Hay un equipo de soporte.'],
    'reveal': live ? '' : 'La empresa amplió la prueba.',
    'debate': live ? '' : 'Las pruebas y los plazos dividen el hilo.',
  };
  return CaseRound.fromJson({
    'id': live ? 'hn-123' : 'prueba',
    'company': 'Equipo de diseño',
    'tags': ['design'],
    'date': '2026-12-01',
    'sourceUrl': 'https://example.org/article',
    'threadUrl': 'https://news.ycombinator.com/item?id=123',
    'es': copy,
    'en': {...copy, 'title': 'An interface under test'},
    'voices': [
      for (final (author, id) in [('one', 124), ('two', 125)])
        {
          'author': author,
          'url': 'https://news.ycombinator.com/item?id=$id',
          'es': 'Intervención de $author.',
          'en': 'Comment from $author.',
        },
    ],
  });
}

Future<void> mount(
  WidgetTester tester,
  CaseRound round,
  RoundProgress initial,
  Future<void> Function(RoundProgress) save, {
  bool hasNext = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: RoundPlayer(
        key: UniqueKey(),
        round: round,
        initial: initial,
        onSave: save,
        hasNext: hasNext,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> touch(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> write(WidgetTester tester, String value) async {
  final input = find.byType(TextField);
  await tester.ensureVisible(input);
  await tester.enterText(input, value);
  await tester.pumpAndSettle();
}

const _closed = RoundProgress(
  pick: 0,
  argument: 'Ampliaría la prueba',
  locked: true,
  replyTo: 1,
  reply: 'Mediría también el coste',
  complete: true,
);

Future<void> mountDebate(
  WidgetTester tester,
  RoundProgress initial,
  Future<void> Function(RoundProgress) store,
  Future<String> Function(Connection, CaseRound, RoundProgress) respond, {
  bool connected = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: RoundPlayer(
        key: UniqueKey(),
        round: fixture(),
        hasNext: true,
        initial: initial,
        onSave: store,
        requestReply: respond,
        readConnection: () async => connected
            ? Connection(Uri.parse(groqEndpoint), groqModel, 'mock-key')
            : null,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> pressDebate(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    appLanguage.value = 'es';
  });
  tearDown(() {
    appLanguage.value = 'es';
  });

  testWidgets(
    'Conserva la defensa y la réplica, identifica al autor y copia el cierre',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1150));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final round = fixture();
      var saved = const RoundProgress();
      var saves = 0;
      Future<void> store(RoundProgress next) async {
        saved = next;
        saves++;
      }

      await mount(tester, round, saved, store);
      expect(find.text('Leer el artículo original'), findsOneWidget);
      expect(find.text('Consultar las dos intervenciones'), findsNothing);
      expect(find.text('@one'), findsNothing);
      expect(find.text(round.copy.reveal), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );

      await touch(tester, find.text('Leer más contexto'));
      await touch(tester, find.text('Leer más contexto'));
      expect(find.text(round.copy.clues.last), findsOneWidget);
      expect(find.text('Leer más contexto'), findsNothing);
      await touch(tester, find.byKey(const ValueKey('position-1')));
      await touch(tester, find.byKey(const ValueKey('position-2')));
      await write(tester, 'Haría dos pilotos por ciudad.');
      expect(saved.pick, 2);
      expect(saved.clues, 2);
      expect(saved.locked, isFalse);

      await mount(tester, round, saved, store);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        saved.argument,
      );
      await touch(tester, find.text('Contrastar mi defensa'));
      expect(saved.locked, isTrue);
      expect(saved.complete, isFalse);
      expect(find.text(round.copy.reveal), findsOneWidget);
      expect(find.text('Comentario de @one'), findsOneWidget);
      expect(find.text('Comentario de @two'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await touch(tester, find.text('@two'));
      await write(tester, 'Mediría también el coste de asistencia.');
      expect(saved.replyTo, 1);
      expect(saved.complete, isFalse);

      await mount(tester, round, saved, store);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        saved.reply,
      );
      await touch(tester, find.text('Guardar mi réplica'));
      expect(saved.complete, isTrue);
      final finalSaves = saves;
      await mount(tester, round, saved, store);
      expect(find.text(saved.argument), findsOneWidget);
      expect(find.text(saved.reply), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Siguiente reto'), findsOneWidget);
      expect(saves, finalSaves);

      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await touch(tester, find.text('Copiar mi defensa'));
      for (final fragment in [
        round.copy.title,
        saved.argument,
        saved.reply,
        '@two',
        round.threadUrl,
      ]) {
        expect(copied, contains(fragment));
      }
    },
  );

  testWidgets(
    'Las rondas del foro identifican el original inglés sin inventar un desenlace',
    (tester) async {
      appLanguage.value = 'en';
      final round = fixture(live: true);
      await mount(tester, round, const RoundProgress(), (_) async {});
      expect(find.text('Read the original article'), findsOneWidget);
      expect(find.text('Read more context'), findsNothing);
      expect(find.text('@one'), findsNothing);
      await touch(tester, find.text('Read both comments'));
      for (final voice in round.voices) {
        expect(find.text('@${voice.author}'), findsOneWidget);
        expect(find.text(voice.text), findsOneWidget);
        expect(find.text('Comment by @${voice.author}'), findsOneWidget);
      }
      await touch(tester, find.text('Read both comments'));
      expect(find.text('@two'), findsNothing);
      await mount(
        tester,
        round,
        const RoundProgress(
          pick: 0,
          argument: 'Run the trial',
          locked: true,
          replyTo: 0,
          reply: 'Use a smaller trial',
          complete: true,
        ),
        (_) async {},
        hasNext: false,
      );
      await tester.scrollUntilVisible(find.text('@one'), 200);
      expect(find.text('Original comment'), findsWidgets);
      expect(find.text('What happened'), findsNothing);
      expect(find.text('Go back'), findsOneWidget);
    },
  );

  testWidgets(
    'Un error al guardar permite reintentar sin revelar comentarios antes de tiempo',
    (tester) async {
      final gate = Completer<void>();
      final states = <RoundProgress>[];
      bool failing = true;
      final round = fixture();
      await mount(
        tester,
        round,
        const RoundProgress(pick: 0, argument: 'Mi defensa'),
        (next) async {
          states.add(next);
          if (failing) {
            await gate.future;
            throw StateError('offline');
          }
        },
      );
      await tester.tap(find.text('Contrastar mi defensa'));
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(find.text('@one'), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('No se pudo guardar. Vuelve a intentarlo.'),
        findsOneWidget,
      );
      failing = false;
      await touch(tester, find.text('Contrastar mi defensa'));
      expect(find.text('@one'), findsOneWidget);
      expect(states.last.argument, 'Mi defensa');
      expect(states.last.locked, isTrue);
    },
  );

  testWidgets(
    'Al volver con una escritura en curso se guarda la última revisión',
    (tester) async {
      final gate = Completer<void>();
      final stored = <String>[];
      await tester.binding.setSurfaceSize(const Size(430, 1150));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => RoundPlayer(
                    round: fixture(),
                    hasNext: false,
                    initial: const RoundProgress(pick: 0),
                    onSave: (next) async {
                      await gate.future;
                      stored.add(next.argument);
                    },
                  ),
                ),
              ),
              child: const Text('Volver a la partida'),
            ),
          ),
        ),
      );
      await touch(tester, find.text('Volver a la partida'));
      await write(tester, 'Primera versión');
      await write(tester, 'Mi argumento revisado');
      await tester.tap(find.byType(BackButtonIcon));
      await tester.pump();
      expect(find.text('Volver a la partida'), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Volver a la partida'), findsOneWidget);
      expect(stored.last, 'Mi argumento revisado');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'La confirmación de defensa y réplica sigue al alcance con el teclado abierto',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.reset);
      for (final locked in [false, true]) {
        tester.view.viewInsets = FakeViewPadding.zero;
        tester.view.padding = const FakeViewPadding(bottom: 24);
        var saved = RoundProgress(
          pick: 0,
          argument: 'Mi defensa',
          locked: locked,
          replyTo: 1,
          reply: 'Mi réplica',
        );
        await mount(tester, fixture(), saved, (next) async {
          saved = next;
        });
        final button = find.byType(FilledButton);
        expect(tester.getBottomLeft(button).dy, lessThanOrEqualTo(640 - 24));
        final field = find.byType(TextField);
        await tester.scrollUntilVisible(
          field,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.showKeyboard(field);
        tester.view.padding = FakeViewPadding.zero;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(button).dy, inInclusiveRange(320, 340));
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(find.byType(ListView)).height, greaterThan(100));
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(saved.locked, isTrue);
        expect(saved.complete, locked);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Al fallar el almacenamiento se puede reintentar, seguir editando o salir expresamente',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1150));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var failing = true;
      RoundProgress? stored;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => RoundPlayer(
                    round: fixture(),
                    hasNext: false,
                    initial: const RoundProgress(pick: 0),
                    onSave: (next) async {
                      if (failing) throw StateError('Storage unavailable');
                      stored = next;
                    },
                  ),
                ),
              ),
              child: const Text('Portada'),
            ),
          ),
        ),
      );
      await touch(tester, find.text('Portada'));
      await write(tester, 'Argumento sin guardar');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Hay cambios sin guardar'), findsOneWidget);
      await touch(tester, find.text('Reintentar'));
      expect(find.text('Hay cambios sin guardar'), findsOneWidget);
      await touch(tester, find.text('Seguir editando'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Argumento sin guardar',
      );
      await write(tester, 'Argumento corregido');
      await touch(tester, find.byType(BackButtonIcon));
      await touch(tester, find.text('Salir sin guardar'));
      expect(find.text('Portada'), findsOneWidget);
      expect(stored, isNull);

      await touch(tester, find.text('Portada'));
      await write(tester, 'Nueva defensa');
      await touch(tester, find.byType(BackButtonIcon));
      failing = false;
      await touch(tester, find.text('Reintentar'));
      expect(find.text('Portada'), findsOneWidget);
      expect(stored?.argument, 'Nueva defensa');
      expect(stored?.locked, isFalse);
    },
  );

  testWidgets(
    'La simulación conserva tres turnos y admite una respuesta final sin conexión',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1150));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var saved = _closed;
      var calls = 0;
      Future<void> store(RoundProgress p) async {
        saved = p;
      }

      Future<String> respond(
        Connection c,
        CaseRound round,
        RoundProgress p,
      ) async {
        expect(c.url.host, 'api.groq.com');
        expect(p.debatePending, isTrue);
        expect(p.debateDraft, isEmpty);
        expect(p.replyTo, 1);
        expect(p.reply, _closed.reply);
        expect(p.debateTurns.length, calls * 2);
        if (calls > 0) expect(p.debateTurns.last.text, 'Contestación $calls');
        calls++;
        return 'Objeción $calls';
      }

      await mountDebate(tester, saved, store, respond);
      expect(find.text('Simulación con IA'), findsOneWidget);
      expect(find.textContaining('api.groq.com'), findsOneWidget);
      expect(find.text('Ver comentario de @two'), findsOneWidget);
      expect(calls, 0);
      await pressDebate(tester, 'Pedir un contraargumento');
      expect(saved.debateTurns.single.text, 'Objeción 1');
      await write(tester, 'Contestación 1');
      expect(saved.debateDraft, 'Contestación 1');
      await mountDebate(tester, saved, store, respond);
      expect(calls, 1);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Contestación 1',
      );
      await pressDebate(tester, 'Responder y pedir otro turno');
      await write(tester, 'Contestación 2');
      await touch(tester, find.text('Solo guardar'));
      expect(calls, 2);
      expect(saved.debateTurns.last.role, 'user');
      await pressDebate(tester, 'Pedir otro contraargumento');
      expect(calls, 3);
      await mountDebate(tester, saved, store, respond, connected: false);
      await write(tester, 'Mi respuesta final');
      await touch(tester, find.text('Guardar mi respuesta'));
      expect(saved.debateDraft, isEmpty);
      expect(saved.debateTurns.map((t) => t.role), [
        'assistant',
        'user',
        'assistant',
        'user',
        'assistant',
        'user',
      ]);
      expect(saved.debateTurns.last.text, 'Mi respuesta final');
      expect(find.text('Pedir otro contraargumento'), findsNothing);
      expect(calls, 3);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await pressDebate(tester, 'Copiar mi defensa');
      for (final text in [
        'Simulación con IA',
        'Contraargumento de la IA',
        'Objeción 1',
        'Mi respuesta final',
      ]) {
        expect(copied, contains(text));
      }
    },
  );

  testWidgets(
    'Con el teclado abierto la respuesta al debate se envía o se guarda desde el pie',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      addTearDown(tester.view.reset);
      for (final (aiTurns, connected, send) in [
        (1, true, true),
        (2, true, false),
        (3, true, false),
        (1, false, false),
      ]) {
        tester.view.viewInsets = FakeViewPadding.zero;
        final turns = <DebateTurn>[
          for (int i = 1; i <= aiTurns; i++) ...[
            DebateTurn('assistant', 'Objeción $i'),
            if (i < aiTurns) DebateTurn('user', 'Mi respuesta $i'),
          ],
        ];
        var saved = RoundProgress.fromJson({
          ..._closed.toJson(),
          'debateTurns': turns.map((t) => t.toJson()).toList(),
        });
        int calls = 0;
        final answer = Completer<String>();
        await mountDebate(
          tester,
          saved,
          (p) async {
            saved = p;
          },
          (_, _, p) {
            expect(p.debateTurns.last.text, 'Probaría con un solo proveedor.');
            calls++;
            return answer.future;
          },
          connected: connected,
        );
        expect(find.text('Siguiente reto'), findsOneWidget);
        final field = find.byType(TextField);
        await tester.scrollUntilVisible(
          field,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.showKeyboard(field);
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.enterText(field, 'Probaría con un solo proveedor.');
        await tester.pumpAndSettle();
        expect(find.text('Siguiente reto'), findsNothing);
        final offered = aiTurns < 3 && connected;
        final primary = find.text(
          offered ? 'Responder y pedir otro turno' : 'Guardar mi respuesta',
        );
        final secondary = find.text('Solo guardar');
        final footer = tester
            .widget<Scaffold>(find.byType(Scaffold))
            .bottomNavigationBar!;
        for (final action in [primary, if (offered) secondary]) {
          expect(action, findsOneWidget);
          expect(
            find.descendant(of: find.byWidget(footer), matching: action),
            findsOneWidget,
          );
          expect(action.hitTestable(), findsOneWidget);
          expect(tester.getBottomLeft(action).dy, lessThan(320));
        }
        if (!offered) expect(secondary, findsNothing);
        await tester.tap(offered && !send ? secondary : primary);
        await tester.pumpAndSettle();
        if (send) {
          expect(calls, 1);
          answer.complete('La siguiente objeción');
          await tester.pumpAndSettle();
          expect(saved.debateTurns.last.text, 'La siguiente objeción');
        } else {
          expect(calls, 0);
          expect(
            saved.debateTurns.last.text,
            'Probaría con un solo proveedor.',
          );
        }
        expect(find.text('Siguiente reto'), findsOneWidget);
        expect(saved.debateDraft, isEmpty);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Reabrir y reintentar guardado reutilizan la petición ya iniciada',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1150));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var saved = _closed;
      final provider = Completer<String>();
      var failWrite = true;
      var calls = 0;
      Future<void> store(RoundProgress p) async {
        if (p.debateTurns.isNotEmpty && failWrite)
          throw StateError('Disk full');
        saved = p;
      }

      Future<String> respond(Connection c, CaseRound round, RoundProgress p) {
        calls++;
        return provider.future;
      }

      await mountDebate(tester, saved, store, respond);
      final ask = find.text('Pedir un contraargumento');
      await tester.ensureVisible(ask);
      await tester.tap(ask);
      await tester.tap(ask);
      await tester.pumpAndSettle();
      expect(saved.debatePending, isTrue);
      expect(calls, 1);
      await mountDebate(tester, saved, store, respond);
      expect(find.text('Esperando al proveedor…'), findsOneWidget);
      expect(calls, 1);
      provider.complete('Respuesta ya recibida');
      await tester.pumpAndSettle();
      expect(find.text('Respuesta ya recibida'), findsOneWidget);
      expect(saved.debatePending, isTrue);
      failWrite = false;
      await pressDebate(tester, 'Reintentar solo el guardado');
      expect(saved.debatePending, isFalse);
      expect(saved.debateTurns.single.text, 'Respuesta ya recibida');
      expect(calls, 1);
    },
  );

  testWidgets(
    'El error de red y la reapertura no reenvían un intercambio sin pedirlo',
    (tester) async {
      appLanguage.value = 'en';
      var calls = 0;
      var saved = RoundProgress.fromJson({
        ..._closed.toJson(),
        'argument': 'Another round',
      });
      Future<void> store(RoundProgress p) async {
        saved = p;
      }

      Future<String> respond(
        Connection c,
        CaseRound round,
        RoundProgress p,
      ) async {
        calls++;
        if (calls == 1) throw StateError('Timeout');
        return 'A follow-up';
      }

      await mountDebate(tester, saved, store, respond, connected: false);
      expect(find.text('Connect my AI provider'), findsOneWidget);
      expect(find.text('Next challenge'), findsOneWidget);
      await mountDebate(tester, saved, store, respond);
      await pressDebate(tester, 'Get a counterargument');
      expect(saved.debatePending, isTrue);
      await mountDebate(tester, saved, store, respond);
      expect(calls, 1);
      expect(find.textContaining('another charge'), findsOneWidget);
      await pressDebate(tester, 'Request this turn again');
      expect(calls, 2);
      expect(saved.debatePending, isFalse);
      expect(saved.debateTurns.single.text, 'A follow-up');
    },
  );
  testWidgets(
    'Si se sale antes del contraargumento la respuesta se guarda en segundo plano',
    (tester) async {
      final provider = Completer<String>();
      var saved = RoundProgress.fromJson({
        ..._closed.toJson(),
        'argument': 'Comprobar el segundo plano',
      });
      var calls = 0, backgroundWrites = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => RoundPlayer(
                    round: fixture(),
                    hasNext: false,
                    initial: saved,
                    onSave: (p) async {
                      saved = p;
                    },
                    readConnection: () async => Connection(
                      Uri.parse(groqEndpoint),
                      groqModel,
                      'mock-key',
                    ),
                    requestReply: (_, _, _) {
                      calls++;
                      return provider.future;
                    },
                    finishInBackground: (pending, received) async {
                      expect(pending, same(saved));
                      expect(pending.debatePending, isTrue);
                      saved = received;
                      backgroundWrites++;
                      return true;
                    },
                  ),
                ),
              ),
              child: const Text('Abrir la defensa'),
            ),
          ),
        ),
      );
      await touch(tester, find.text('Abrir la defensa'));
      await pressDebate(tester, 'Pedir un contraargumento');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Abrir la defensa'), findsOneWidget);
      provider.complete('Respuesta recibida en otra pantalla');
      await tester.pumpAndSettle();
      expect(backgroundWrites, 1);
      expect(saved.debatePending, isFalse);
      expect(
        saved.debateTurns.single.text,
        'Respuesta recibida en otra pantalla',
      );
      await touch(tester, find.text('Abrir la defensa'));
      expect(find.text('Respuesta recibida en otra pantalla'), findsOneWidget);
      expect(calls, 1);
    },
  );

  testWidgets('Un cierre reabierto navega al reto siguiente una sola vez', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => RoundPlayer(
                    round: fixture(),
                    hasNext: true,
                    initial: const RoundProgress(
                      pick: 1,
                      locked: true,
                      argument: 'Publicar',
                      replyTo: 0,
                      reply: 'De acuerdo',
                      complete: true,
                    ),
                    onSave: (_) => throw StateError('Already complete'),
                  ),
                ),
              );
            },
            child: const Text('Abrir'),
          ),
        ),
      ),
    );
    await touch(tester, find.text('Abrir'));
    await touch(tester, find.text('Siguiente reto'));
    expect(result, isTrue);
    expect(find.text('Abrir'), findsOneWidget);
  });
}
