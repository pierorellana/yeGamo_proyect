import 'dart:convert';

abstract final class YgMapStyle {
  static String fallback({required String tileUrl}) {
    return jsonEncode(<String, Object?>{
      'version': 8,
      'name': 'yeGamo OSM fallback',
      'sources': <String, Object?>{
        'yegamo-base': <String, Object?>{
          'type': 'raster',
          'tiles': <String>[tileUrl],
          'tileSize': 256,
          // El servidor de teselas de OSM publica hasta z19; sin tope, MapLibre
          // pide z20+ (404) y el mapa queda borroso al acercar.
          'maxzoom': 19,
          'attribution': '© OpenStreetMap contributors',
        },
        'yegamo-stops': <String, Object?>{
          'type': 'geojson',
          'data': _emptyFeatureCollection,
        },
        'yegamo-places': <String, Object?>{
          'type': 'geojson',
          'data': _emptyFeatureCollection,
        },
        // El mapa actualiza estas dos fuentes al dibujar la ruta del plan; si
        // el estilo no las declara, MapLibre falla y el mapa queda "caído".
        'yegamo-routes': <String, Object?>{
          'type': 'geojson',
          'data': _emptyFeatureCollection,
        },
        'yegamo-endpoints': <String, Object?>{
          'type': 'geojson',
          'data': _emptyFeatureCollection,
        },
      },
      'layers': <Object?>[
        <String, Object?>{
          'id': 'yegamo-background',
          'type': 'background',
          'paint': <String, Object?>{
            'background-color': '#E8EEE8',
          },
        },
        <String, Object?>{
          'id': 'yegamo-base',
          'type': 'raster',
          'source': 'yegamo-base',
        },
        <String, Object?>{
          'id': 'yegamo-stops',
          'type': 'circle',
          'source': 'yegamo-stops',
          'paint': <String, Object?>{
            'circle-radius': 7,
            'circle-color': '#4C583E',
            'circle-stroke-color': '#FFFFFF',
            'circle-stroke-width': 2,
            'circle-opacity': <Object?>[
              'match',
              <Object?>['get', 'dataState'],
              'CURRENT',
              1,
              0.55,
            ],
          },
        },
        <String, Object?>{
          'id': 'yegamo-places',
          'type': 'circle',
          'source': 'yegamo-places',
          'paint': <String, Object?>{
            'circle-radius': 8,
            'circle-color': '#9C4F3A',
            'circle-stroke-color': '#FFFFFF',
            'circle-stroke-width': 2,
            'circle-opacity': <Object?>[
              'match',
              <Object?>['get', 'dataState'],
              'CURRENT',
              1,
              0.55,
            ],
          },
        },
        <String, Object?>{
          'id': 'yegamo-routes-layer',
          'type': 'line',
          'source': 'yegamo-routes',
          'layout': <String, Object?>{'line-cap': 'round'},
          'paint': <String, Object?>{
            'line-color': '#4C583E',
            'line-width': 4,
            'line-dasharray': <Object?>[2, 2],
          },
        },
        <String, Object?>{
          'id': 'yegamo-endpoints-layer',
          'type': 'circle',
          'source': 'yegamo-endpoints',
          'paint': <String, Object?>{
            'circle-radius': 9,
            'circle-color': <Object?>[
              'match',
              <Object?>['get', 'kind'],
              'origin',
              '#2F7D4F',
              '#9C4F3A',
            ],
            'circle-stroke-color': '#FFFFFF',
            'circle-stroke-width': 3,
          },
        },
      ],
    });
  }

  static const Map<String, Object?> _emptyFeatureCollection = <String, Object?>{
    'type': 'FeatureCollection',
    'features': <Object?>[],
  };
}
