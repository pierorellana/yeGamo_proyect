import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yegamo_app/main.dart';
import 'package:yegamo_app/modules/nearby/models/nearby_models.dart';
import 'package:yegamo_app/modules/nearby/widgets/nearby_widgets.dart';
import 'package:yegamo_app/shared/location/location_service.dart';
import 'package:yegamo_app/shared/navigation/app_routes.dart';
import 'package:yegamo_app/shared/services/api_client.dart';
import 'package:yegamo_app/shared/storage/local_storage.dart';

import '../test_support.dart';
import '../../support/fakes.dart';

Future<void> _openNearby(
  WidgetTester tester, {
  LocationAccess access = LocationAccess.granted,
  GeoCoordinate? position = const GeoCoordinate(
    latitude: -2.17,
    longitude: -79.9,
  ),
  bool unavailable = false,
  Future<TransportResponse> Function(HttpRequest request)? handler,
}) async {
  final storage = InMemoryLocalStorage();
  await storage.write('onboarding_completed', 'true');
  await tester.pumpWidget(
    YeGamoApp(
      localStorage: storage,
      apiClient: testClient(
        handler ?? (_) async => unavailable
            ? unavailableResponse()
            : jsonResponse(<String, Object?>{
                'stops': <Object?>[
                  <String, Object?>{
                    'id': 's1',
                    'name': 'Parada Uno',
                    'distanceM': 180,
                    'dataState': 'CURRENT',
                  },
                ],
              }),
      ),
      connectivityService: FakeConnectivityService(),
      locationService: FakeLocationService(
        permission: access,
        position: position,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  Navigator.of(tester.element(find.byType(Navigator).first))
      .pushNamed(AppRoutes.nearby);
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  testWidgets('nearby lists stops and never labels them live', (tester) async {
    await _openNearby(tester);

    expect(find.text('Cerca de ti'), findsWidgets);
    expect(find.text('Parada Uno'), findsWidgets);
    expect(find.text('Llegadas no disponibles'), findsOneWidget);
    expect(find.textContaining('En vivo'), findsNothing);
  });

  testWidgets('nearby keeps the manual origin form reachable', (tester) async {
    await _openNearby(tester);
    await tester.dragFrom(const Offset(195, 450), const Offset(0, -400));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.byKey(const ValueKey('nearby_manual_origin')), findsOneWidget);
    expect(find.byKey(const ValueKey('nearby_refresh')), findsOneWidget);
  });

  testWidgets('nearby asks for permission without inventing stops', (
    tester,
  ) async {
    await _openNearby(tester, access: LocationAccess.denied, position: null);

    expect(find.text('Necesitamos tu ubicación'), findsOneWidget);
    expect(find.text('Parada Uno'), findsNothing);
  });

  testWidgets('nearby degraded provider shows an honest state', (tester) async {
    await _openNearby(tester, unavailable: true);

    expect(find.text('Datos limitados'), findsWidgets);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('selected stop shows its OSM lines, walking time and no schedules', (
    tester,
  ) async {
    final requested = <String>[];
    await _openNearby(
      tester,
      handler: (request) async {
        requested.add(request.uri.path);
        if (request.uri.path.endsWith('/routes')) {
          return jsonResponse(<String, Object?>{
            'stopId': 's1',
            'dataState': 'DEGRADED',
            'attribution': '© OpenStreetMap contributors',
            'routes': <Object?>[
              <String, Object?>{
                'externalId': 'relation:1',
                'shortName': 'Troncal 1',
                'color': 'red',
                'mode': 'BUS',
                'directions': <Object?>['T1 Guasmo - Río Daule'],
              },
              <String, Object?>{'externalId': 'relation:2', 'shortName': '  '},
            ],
          });
        }
        return jsonResponse(<String, Object?>{
          'stops': <Object?>[
            <String, Object?>{
              'id': 's1',
              'name': 'Parada Uno',
              'distanceM': 180,
              'dataState': 'DEGRADED',
            },
          ],
        });
      },
    );

    expect(requested.where((path) => path.endsWith('/stops/s1/routes')), hasLength(1));
    expect(find.byKey(const ValueKey('nearby_line_Troncal 1')), findsOneWidget);
    expect(find.textContaining('Líneas según OpenStreetMap'), findsOneWidget);
    // 180 m / 80 m·min⁻¹ = 2,25 → 3 min.
    expect(find.textContaining('≈ 3 min a pie'), findsWidgets);
    // Una línea sin nombre no se inventa.
    expect(find.byKey(const ValueKey('nearby_line_')), findsNothing);
    expect(find.textContaining('En vivo'), findsNothing);
  });

  testWidgets('a failed lines request is honest and can be retried', (tester) async {
    var routeCalls = 0;
    await _openNearby(
      tester,
      handler: (request) async {
        if (request.uri.path.endsWith('/routes')) {
          routeCalls++;
          return routeCalls == 1
              ? unavailableResponse()
              : jsonResponse(<String, Object?>{
                  'routes': <Object?>[
                    <String, Object?>{'shortName': 'D1', 'directions': <Object?>[]},
                  ],
                });
        }
        return jsonResponse(<String, Object?>{
          'stops': <Object?>[
            <String, Object?>{'id': 's1', 'name': 'Parada Uno', 'distanceM': 90, 'dataState': 'DEGRADED'},
          ],
        });
      },
    );

    expect(find.text('No pudimos consultar las líneas ahora.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nearby_lines_retry')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.byKey(const ValueKey('nearby_line_D1')), findsOneWidget);
    expect(routeCalls, 2);
  });

  test('walking time rounds up and is absent without a distance', () {
    expect(walkingMinutes(80), 1);
    expect(walkingMinutes(81), 2);
    expect(walkingMinutes(1000), 13);
    expect(walkingMinutes(null), isNull);
  });

  test('line colours come from OSM names or hex and never from guesses', () {
    expect(stopLineColor('red'), isNotNull);
    expect(stopLineColor('#00FF00'), const Color(0xFF00FF00));
    expect(stopLineColor('rosa-feo'), isNull);
    expect(stopLineColor(null), isNull);
  });
}
