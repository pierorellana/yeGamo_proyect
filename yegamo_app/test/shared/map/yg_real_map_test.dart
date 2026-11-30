import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yegamo_app/env/config/app_config.dart';
import 'package:yegamo_app/shared/location/location_service.dart';
import 'package:yegamo_app/shared/map/yg_map_icons.dart';
import 'package:yegamo_app/shared/map/yg_map_style.dart';
import 'package:yegamo_app/shared/map/yg_real_map.dart';

void main() {
  test('fallback style uses configurable OSM raster tiles', () {
    final style = jsonDecode(
      YgMapStyle.fallback(tileUrl: 'https://tiles.test/{z}/{x}/{y}.png'),
    ) as Map<String, dynamic>;
    final sources = style['sources'] as Map<String, dynamic>;
    final base = sources['yegamo-base'] as Map<String, dynamic>;

    expect(base['type'], 'raster');
    expect(base['tiles'], contains('https://tiles.test/{z}/{x}/{y}.png'));
    expect(base['attribution'], contains('OpenStreetMap contributors'));
    expect(base['maxzoom'], 19);
    expect(style['layers'], isNotEmpty);
  });

  test('fallback style declares every source and layer the map updates', () {
    // Regresión hallada en dispositivo: sin estas fuentes setGeoJsonSource
    // falla y la app mostraba "El mapa no está disponible".
    final style = jsonDecode(
      YgMapStyle.fallback(tileUrl: 'https://tiles.test/{z}/{x}/{y}.png'),
    ) as Map<String, dynamic>;
    final sources = (style['sources'] as Map<String, dynamic>).keys.toSet();
    final layerSources = (style['layers'] as List)
        .map((layer) => (layer as Map<String, dynamic>)['source'])
        .whereType<String>()
        .toSet();
    for (final source in const [
      'yegamo-stops',
      'yegamo-places',
      'yegamo-routes',
      'yegamo-endpoints',
    ]) {
      expect(sources, contains(source));
      expect(layerSources, contains(source));
    }
  });

  brandedStyleTests();
  vehicleAndRouteTests();

  test('real map is disabled in the test config', () {
    expect(const AppConfig().realMapEnabled, isFalse);
  });
}

void brandedStyleTests() {
  group('branded style («Bosque claro»)', () {
    final style = jsonDecode(YgMapStyle.branded()) as Map<String, dynamic>;
    final layers = (style['layers'] as List).cast<Map<String, dynamic>>();
    final sources = (style['sources'] as Map<String, dynamic>).keys.toSet();

    test('uses vector tiles with glyphs and credits OpenFreeMap/OSM', () {
      final vector = (style['sources'] as Map)['openmaptiles'] as Map;
      expect(vector['type'], 'vector');
      expect(vector['attribution'], allOf(contains('OpenFreeMap'), contains('OpenStreetMap')));
      expect(style['glyphs'], contains('{fontstack}'));
    });

    test('every layer points at a declared source and ids are unique', () {
      final ids = layers.map((l) => l['id']).toList();
      expect(ids.toSet().length, ids.length);
      for (final layer in layers) {
        final source = layer['source'];
        if (source != null) expect(sources, contains(source), reason: layer['id'].toString());
      }
    });

    test('declares every source the map updates and draws on top of the base', () {
      for (final id in YgMapStyle.appSources) {
        expect(sources, contains(id));
        expect(layers.any((l) => l['source'] == id), isTrue, reason: id);
      }
      final order = layers.map((l) => l['id']).toList();
      expect(order.indexOf('yegamo-routes-layer'), greaterThan(order.indexOf('road-minor')));
      expect(order.indexOf('yegamo-routes-casing'), lessThan(order.indexOf('yegamo-routes-layer')));
      expect(order.indexOf('yegamo-me'), greaterThan(order.indexOf('yegamo-stops')));
    });

    test('symbol layers only use images the app renders', () {
      final known = {
        YgMapStyle.stopIcon,
        YgMapStyle.placeIcon,
        YgMapStyle.originIcon,
        YgMapStyle.destinationIcon,
        'yg-bus',
      };
      for (final layer in layers.where((l) => l['type'] == 'symbol' && l['source'] != 'openmaptiles')) {
        final image = (layer['layout'] as Map)['icon-image'];
        if (image is String) expect(known, contains(image), reason: layer['id'].toString());
        // Expresiones: solo píldoras dinámicas o selección entre iconos conocidos.
        if (image is List) {
          expect(jsonEncode(image), anyOf(contains('yg-pill-'), contains(YgMapStyle.originIcon)));
        }
      }
    });

    test('walking legs are dotted and the route has a white casing', () {
      final casing = layers.singleWhere((l) => l['id'] == 'yegamo-routes-casing');
      expect((casing['paint'] as Map)['line-color'], '#FFFFFF');
      final walk = layers.singleWhere((l) => l['id'] == 'yegamo-routes-walk');
      expect((walk['paint'] as Map)['line-dasharray'], isNotNull);
    });

    test('no layer shows a live vehicle without a source filter upstream', () {
      // La capa de vehículos existe pero su fuente nace vacía.
      final data = ((style['sources'] as Map)['yegamo-vehicles'] as Map)['data'] as Map;
      expect(data['features'], isEmpty);
    });
  });
}

void vehicleAndRouteTests() {
  group('live vehicles (ADR-005)', () {
    final now = DateTime.utc(2026, 11, 30, 12);
    YgMapVehicle vehicle({bool authorized = true, DateTime? observed, String? line = 'T1'}) => YgMapVehicle(
      id: 'v',
      latitude: -2.17,
      longitude: -79.9,
      line: line,
      observedAt: observed ?? now.subtract(const Duration(seconds: 20)),
      sourceAuthorized: authorized,
    );

    test('only authorized, recent, timestamped positions are drawn', () {
      expect((ygVehicleCollection([vehicle()], now)['features'] as List), hasLength(1));
      expect((ygVehicleCollection([vehicle(authorized: false)], now)['features'] as List), isEmpty);
      expect(
        (ygVehicleCollection([vehicle(observed: now.subtract(const Duration(minutes: 5)))], now)['features'] as List),
        isEmpty,
      );
      expect(
        (ygVehicleCollection([YgMapVehicle(id: 'x', latitude: 0, longitude: 0, observedAt: null, sourceAuthorized: true)], now)['features'] as List),
        isEmpty,
      );
      expect(
        (ygVehicleCollection([vehicle(observed: now.add(const Duration(minutes: 3)))], now)['features'] as List),
        isEmpty,
      );
    });
  });

  group('route draw-in', () {
    const line = [
      GeoCoordinate(latitude: 0, longitude: 0),
      GeoCoordinate(latitude: 0, longitude: 1),
      GeoCoordinate(latitude: 1, longitude: 1),
    ];

    test('grows along the polyline and ends complete', () {
      expect(ygPartialLine(line, 1), line);
      final half = ygPartialLine(line, .5);
      expect(half.first, line.first);
      expect(half.last.latitude, closeTo(0, 1e-9));
      expect(half.last.longitude, closeTo(1, 1e-9));
      final threeQuarters = ygPartialLine(line, .75);
      expect(threeQuarters.last.longitude, 1);
      expect(threeQuarters.last.latitude, closeTo(.5, 1e-6));
      expect(ygPartialLine(line, 0), hasLength(2));
    });
  });

  testWidgets('map icons render as PNG images', (tester) async {
    await tester.runAsync(() async {
      for (final bytes in [
        await YgMapIcons.stop(),
        await YgMapIcons.place(),
        await YgMapIcons.origin(),
        await YgMapIcons.destination(),
        await YgMapIcons.bus(),
        await YgMapIcons.pill('tú'),
        await YgMapIcons.pill('Troncal 1'),
      ]) {
        expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
        expect(bytes.length, greaterThan(200));
      }
    });
  });
}
