import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yegamo_app/env/config/app_config.dart';
import 'package:yegamo_app/shared/map/yg_map_style.dart';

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

  test('real map is disabled in the test config', () {
    expect(const AppConfig().realMapEnabled, isFalse);
  });
}
