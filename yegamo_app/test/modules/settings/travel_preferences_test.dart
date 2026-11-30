import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:yegamo_app/env/config/app_config.dart';
import 'package:yegamo_app/env/theme/yegamo_theme.dart';
import 'package:yegamo_app/modules/planner/models/planner_models.dart';
import 'package:yegamo_app/modules/planner/models/travel_preferences.dart';
import 'package:yegamo_app/modules/planner/providers/planner_view_model.dart';
import 'package:yegamo_app/modules/planner/services/journey_repository.dart';
import 'package:yegamo_app/modules/settings/pages/settings_page.dart';
import 'package:yegamo_app/modules/settings/providers/settings_view_model.dart';
import 'package:yegamo_app/modules/settings/services/settings_repository.dart';
import 'package:yegamo_app/shared/design_system/yg_components.dart';
import 'package:yegamo_app/shared/services/api_client.dart';
import 'package:yegamo_app/shared/session/session_service.dart';
import 'package:yegamo_app/shared/storage/local_storage.dart';

import '../test_support.dart';

SettingsRepository _repo(
  InMemoryLocalStorage storage,
  FunctionTransport transport,
  SessionManager session,
) => SettingsRepository(
  storage,
  ApiClient(
    config: const AppConfig(apiBaseUrl: 'https://api.test'),
    transport: transport,
    maxRetries: 0,
  ),
  session,
  const AppConfig(),
);

void main() {
  test('parsing is tolerant and clamps out-of-range values', () {
    expect(TravelPreferences.fromJson('basura'), const TravelPreferences());
    final parsed = TravelPreferences.fromJson(<String, Object?>{
      'defaultPreference': 'lessWalking',
      'maxWalkMin': 500,
      'extraSafetyMarginMin': -3,
    });
    expect(parsed.defaultPreference, TravelPreference.lessWalking);
    expect(parsed.maxWalkMin, 60);
    expect(parsed.extraSafetyMarginMin, 0);
  });

  test('guest preferences persist locally and never touch the network', () async {
    final storage = InMemoryLocalStorage();
    final transport = FunctionTransport(
      (_) async => throw StateError('guests must not call the API'),
    );
    final repository = _repo(storage, transport, SessionManager(storage));

    final state = await repository.savePreferences(
      const TravelPreferences(
        defaultPreference: TravelPreference.fewerTransfers,
        maxWalkMin: 20,
        extraSafetyMarginMin: 10,
      ),
    );

    expect(state.preferences.maxWalkMin, 20);
    expect((await repository.load()).preferences.defaultPreference,
        TravelPreference.fewerTransfers);
    expect(transport.requests, isEmpty);
  });

  test('signed-in preferences sync with the contract body', () async {
    final storage = InMemoryLocalStorage();
    final session = SessionManager(storage);
    await session.setAuthenticated(accessToken: 't');
    final transport = FunctionTransport(
      (_) async => jsonResponse(const <String, Object?>{}),
    );
    final repository = _repo(storage, transport, session);

    await repository.savePreferences(
      const TravelPreferences(
        defaultPreference: TravelPreference.reliable,
        maxWalkMin: 30,
        extraSafetyMarginMin: 5,
      ),
    );

    final request = transport.requests.single;
    expect(request.method, HttpMethod.patch);
    expect(request.uri.path, '/v1/me/preferences');
    expect(request.body, <String, Object?>{
      'defaultPreference': 'RELIABLE',
      'maxWalkMin': 30,
      'extraSafetyMarginMin': 5,
      'locationConsent': false,
    });
  });

  test('a failed sync keeps the local value and says so', () async {
    final storage = InMemoryLocalStorage();
    final session = SessionManager(storage);
    await session.setAuthenticated(accessToken: 't');
    final transport = FunctionTransport(
      (_) async => jsonResponse(
        const <String, Object?>{
          'code': 'INTERNAL',
          'message': 'x',
          'traceId': 't',
        },
        statusCode: 500,
      ),
    );
    final state = await _repo(storage, transport, session).savePreferences(
      const TravelPreferences(maxWalkMin: 20),
    );

    expect(state.preferences.maxWalkMin, 20);
    expect(state.message, contains('no pudimos sincronizarlas'));
  });

  test('planner starts from the saved defaults but never overrides a result', () async {
    final storage = InMemoryLocalStorage();
    await TravelPreferencesStore(storage).write(
      const TravelPreferences(
        defaultPreference: TravelPreference.lessWalking,
        maxWalkMin: 8,
        extraSafetyMarginMin: 15,
      ),
    );
    final vm = PlannerViewModel(
      repository: JourneyRepository(
        apiClient: testClient((_) async => jsonResponse(validPlanBody())),
        storage: storage,
      ),
      preferences: TravelPreferencesStore(storage),
    );

    await vm.loadDefaults();
    expect(vm.preference, TravelPreference.lessWalking);
    expect(vm.maxWalkMin, 8);
    expect(vm.extraSafetyMarginMin, 15);

    vm.setPoints(
      origin: const JourneyPoint(latitude: -2.1, longitude: -79.9),
      destination: const JourneyPoint(latitude: -2.2, longitude: -79.8),
    );
    await vm.calculate();
    await TravelPreferencesStore(storage).write(const TravelPreferences());
    await vm.loadDefaults();
    expect(vm.maxWalkMin, 8, reason: 'no cambia tras calcular');
  });

  testWidgets('Settings shows the group and saves a tapped choice', (tester) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final storage = InMemoryLocalStorage();
    final session = SessionManager(storage);
    final repository = _repo(
      storage,
      FunctionTransport((_) async => jsonResponse(const <String, Object?>{})),
      session,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: session),
          ChangeNotifierProvider(create: (_) => SettingsViewModel(repository)),
        ],
        child: MaterialApp(
          theme: YegamoTheme.light(reduceMotion: true),
          builder: (context, child) =>
              YgMotionScope(reduceMotion: true, child: child!),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('PREFERENCIAS DE VIAJE'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pref_lessWalking')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('+10 min'));
    await tester.pump(const Duration(milliseconds: 200));

    final saved = await TravelPreferencesStore(storage).read();
    expect(saved.defaultPreference, TravelPreference.lessWalking);
    expect(saved.extraSafetyMarginMin, 10);
  });
}
