import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:yegamo_app/env/theme/yegamo_theme.dart';
import 'package:yegamo_app/modules/commutes/models/commute_models.dart';
import 'package:yegamo_app/modules/commutes/pages/commutes_page.dart';
import 'package:yegamo_app/modules/commutes/providers/commutes_view_model.dart';
import 'package:yegamo_app/modules/commutes/services/commutes_repository.dart';
import 'package:yegamo_app/modules/commutes/widgets/routine_widgets.dart';
import 'package:yegamo_app/shared/design_system/yg_components.dart';
import 'package:yegamo_app/env/config/app_config.dart';
import 'package:yegamo_app/shared/services/api_client.dart';
import 'package:yegamo_app/shared/session/session_service.dart';
import 'package:yegamo_app/shared/storage/local_storage.dart';

import '../test_support.dart';

CommuteRoutine routine({CommuteStatus status = CommuteStatus.active}) => CommuteRoutine(
  id: 'r1',
  label: 'Ida al trabajo',
  origin: 'Casa',
  destination: 'Trabajo',
  hour: 7,
  minute: 32,
  days: const [1, 2, 3, 4, 5],
  status: status,
  timeZoneName: 'ECT',
  timeZoneOffsetMinutes: -300,
);

void main() {
  test('next alert text never invents a time', () {
    final now = DateTime(2026, 10, 12, 6); // lunes
    expect(nextAlertText(routine(), now: now), 'Hoy · aviso 07:32');
    expect(nextAlertText(routine(status: CommuteStatus.paused), now: now), 'En pausa · sin avisos');
  });

  testWidgets('routine card toggles and persists the paused state', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final storage = InMemoryLocalStorage();
    final repository = CommutesRepository(
      storage,
      testClient((_) async => jsonResponse(const <Object?>[])),
      SessionManager(storage),
    );
    await repository.save(routine());
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => CommutesViewModel(repository),
        child: MaterialApp(
          theme: YegamoTheme.light(reduceMotion: true),
          builder: (context, child) => YgMotionScope(reduceMotion: true, child: child!),
          home: const CommutesPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ida al trabajo'), findsOneWidget);
    expect(find.text('Casa → Trabajo'), findsOneWidget);

    await tester.tap(find.byType(YgSwitch));
    await tester.pump(const Duration(milliseconds: 300));
    expect((await repository.list()).single.isPaused, isTrue);
    expect(find.text('En pausa · sin avisos'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  group('suggested routine (RF-064)', () {
    const apiSuggestion = <String, Object?>{
      'origin': {'lat': -2.17, 'lon': -79.9},
      'destination': {'lat': -2.14, 'lon': -79.89},
      'weekdays': [1, 3],
      'targetArrival': '08:00:00',
      'occurrences': 5,
      'windowDays': 60,
      'lastSeenAt': '2026-11-23T13:00:00.000Z',
    };

    Future<({CommutesRepository repository, FunctionTransport transport, SessionManager session})> build({
      bool authenticated = true,
      Object? suggestions = const [apiSuggestion],
      int dismissStatus = 204,
    }) async {
      final storage = InMemoryLocalStorage();
      if (authenticated) {
        await storage.write(YeGamoStorageKeys.sessionMode, 'authenticated');
        await storage.writeSecure('access_token', 'test-token');
      }
      final session = SessionManager(storage);
      await session.initialize();
      final transport = FunctionTransport((request) async {
        if (request.uri.path.endsWith('commute-suggestions/dismissals')) {
          return dismissStatus == 204
              ? jsonResponse(null, statusCode: 204)
              : unavailableResponse();
        }
        if (request.uri.path.endsWith('commute-suggestions')) {
          return suggestions == null ? unavailableResponse() : jsonResponse(suggestions);
        }
        return jsonResponse(const <Object?>[]);
      });
      final client = ApiClient(
        config: const AppConfig(apiBaseUrl: 'https://api.test'),
        transport: transport,
        maxRetries: 0,
      );
      return (repository: CommutesRepository(storage, client, session), transport: transport, session: session);
    }

    Widget host(CommutesRepository repository) => ChangeNotifierProvider(
      create: (_) => CommutesViewModel(repository),
      child: MaterialApp(
        theme: YegamoTheme.light(reduceMotion: true),
        builder: (context, child) => YgMotionScope(reduceMotion: true, child: child!),
        home: const CommutesPage(),
      ),
    );

    test('guests never ask the server and a failing API means no suggestion', () async {
      final guest = await build(authenticated: false);
      expect(await guest.repository.suggestions(), isEmpty);
      expect(guest.transport.requests, isEmpty);
      final failing = await build(suggestions: null);
      expect(await failing.repository.suggestions(), isEmpty);
      final malformed = await build(suggestions: [{'weekdays': []}, 'x']);
      expect(await malformed.repository.suggestions(), isEmpty);
    });

    testWidgets('shows the proposal, dismisses it and remembers the choice on the server', (tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final env = await build();
      await tester.pumpWidget(host(env.repository));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Parece que repites este trayecto'), findsOneWidget);
      expect(find.textContaining('Lun, Mié · llegas hacia las 08:00'), findsOneWidget);
      expect(find.textContaining('5 viajes completados'), findsOneWidget);
      // Proposing never creates anything.
      expect(await env.repository.list(), isEmpty);
      expect(env.transport.requests.where((r) => r.method == HttpMethod.post), isEmpty);

      await tester.tap(find.byKey(const ValueKey('suggestion_dismiss')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Parece que repites este trayecto'), findsNothing);
      final post = env.transport.requests.singleWhere((r) => r.method == HttpMethod.post);
      expect(post.uri.path, endsWith('commute-suggestions/dismissals'));
      expect((post.body! as Map)['origin'], {'lat': -2.17, 'lon': -79.9});
      expect(await env.repository.list(), isEmpty);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('accepting opens the editor prefilled and only saves on «Guardar»', (tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final env = await build();
      await tester.pumpWidget(host(env.repository));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byKey(const ValueKey('suggestion_accept')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Nueva rutina'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Trayecto habitual'), findsOneWidget);
      expect(find.widgetWithText(TextField, '-2.17000, -79.90000'), findsOneWidget);
      expect(env.transport.requests.where((r) => r.method == HttpMethod.post), isEmpty);

      await tester.tap(find.text('Cancelar'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 700));
      expect(env.transport.requests.where((r) => r.method == HttpMethod.post), isEmpty);
      expect(await env.repository.list(), isEmpty);
      expect(find.text('Parece que repites este trayecto'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('suggestion_accept')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tap(find.text('Guardar'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 700));
      final created = env.transport.requests.singleWhere(
        (r) => r.method == HttpMethod.post && r.uri.path.endsWith('commute-profiles'),
      );
      final body = created.body! as Map;
      expect(body['weekdays'], [1, 3]);
      expect(body['targetArrival'], '08:00');
      expect(body['origin'], {'lat': -2.17, 'lon': -79.9});
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
