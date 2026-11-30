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


  /// Estilo propio de yeGamo (paleta «Bosque claro» del prototipo) sobre teselas
  /// vectoriales de OpenFreeMap (esquema OpenMapTiles, datos de OpenStreetMap).
  /// Declara también las fuentes y capas que la app actualiza en tiempo real.
  static String branded({String tilesUrl = defaultVectorTiles, String glyphsUrl = defaultGlyphs}) {
    return jsonEncode(<String, Object?>{
      'version': 8,
      'name': 'yeGamo Bosque claro',
      'glyphs': glyphsUrl,
      'sources': <String, Object?>{
        'openmaptiles': <String, Object?>{
          'type': 'vector',
          'url': tilesUrl,
          'attribution':
              '<a href="https://openfreemap.org">OpenFreeMap</a> © OpenMapTiles Data from OpenStreetMap',
        },
        for (final id in appSources)
          id: <String, Object?>{'type': 'geojson', 'data': _emptyFeatureCollection},
      },
      'layers': <Object?>[..._baseLayers(), ..._appLayers()],
    });
  }

  static const defaultVectorTiles = 'https://tiles.openfreemap.org/planet';
  static const defaultGlyphs = 'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf';

  /// Fuentes GeoJSON que la app reemplaza con datos reales.
  static const appSources = <String>[
    'yegamo-stops',
    'yegamo-places',
    'yegamo-routes',
    'yegamo-endpoints',
    'yegamo-me',
    'yegamo-vehicles',
  ];

  /// Imágenes (renderizadas en Flutter) que usan las capas de símbolos.
  static const stopIcon = 'yg-stop';
  static const placeIcon = 'yg-place';
  static const originIcon = 'yg-origin';
  static const destinationIcon = 'yg-destination';

  // Paleta del prototipo (DESIGN-TOKENS) sobre un mapa muy claro.
  static const _land = '#EEF1EC';
  static const _landAlt = '#E8ECE4';
  static const _park = '#DCE5D3';
  static const _water = '#C8D6CF';
  static const _waterLine = '#B9CAC2';
  static const _building = '#E2E6DD';
  static const _road = '#FBFCFA';
  static const _roadCasing = '#D8DDD3';
  static const _label = '#8B917D';

  static Object? _zoomWidth(List<List<num>> stops, {double base = 1.4}) => <Object?>[
    'interpolate',
    <Object?>['exponential', base],
    <Object?>['zoom'],
    for (final stop in stops) ...stop,
  ];

  static List<Object?> _baseLayers() {
    final roads = <String, List<List<num>>>{
      'motorway': [[8, .8], [12, 3], [16, 10], [20, 34]],
      'trunk': [[8, .6], [12, 2.6], [16, 9], [20, 30]],
      'primary': [[9, .5], [12, 2.2], [16, 8], [20, 28]],
      'secondary': [[10, .5], [12, 1.8], [16, 6.5], [20, 24]],
      'tertiary': [[11, .5], [13, 1.6], [16, 5.5], [20, 21]],
      'minor': [[12, .4], [14, 1.2], [16, 4.2], [20, 17]],
      'service': [[14, .4], [16, 2.2], [20, 9]],
    };
    final majorClasses = <String, List<String>>{
      'motorway': ['motorway'],
      'trunk': ['trunk'],
      'primary': ['primary'],
      'secondary': ['secondary'],
      'tertiary': ['tertiary'],
      'minor': ['minor', 'residential', 'unclassified', 'living_street'],
      'service': ['service'],
    };
    List<Object?> roadFilter(String key) => <Object?>[
      'all',
      <Object?>['==', <Object?>['geometry-type'], 'LineString'],
      <Object?>['in', <Object?>['get', 'class'], <Object?>['literal', majorClasses[key]]],
      <Object?>['!=', <Object?>['get', 'brunnel'], 'tunnel'],
    ];
    return <Object?>[
      <String, Object?>{
        'id': 'yegamo-background',
        'type': 'background',
        'paint': <String, Object?>{'background-color': _land},
      },
      <String, Object?>{
        'id': 'landcover',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'landcover',
        'paint': <String, Object?>{
          'fill-color': <Object?>[
            'match',
            <Object?>['get', 'class'],
            ['wood', 'grass', 'farmland'],
            _park,
            ['sand', 'wetland'],
            _landAlt,
            _land,
          ],
          'fill-opacity': .75,
        },
      },
      <String, Object?>{
        'id': 'landuse',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'landuse',
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', ['residential', 'suburb', 'neighbourhood', 'commercial', 'retail', 'industrial', 'cemetery', 'school', 'hospital', 'stadium', 'pitch', 'playground']],
        ],
        'paint': <String, Object?>{
          'fill-color': <Object?>[
            'match',
            <Object?>['get', 'class'],
            ['cemetery', 'pitch', 'playground', 'stadium'],
            _park,
            ['industrial', 'commercial', 'retail', 'hospital', 'school'],
            _landAlt,
            _land,
          ],
          'fill-opacity': .8,
        },
      },
      <String, Object?>{
        'id': 'park',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'park',
        'paint': <String, Object?>{'fill-color': _park, 'fill-opacity': .9},
      },
      <String, Object?>{
        'id': 'water',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'water',
        'paint': <String, Object?>{'fill-color': _water},
      },
      <String, Object?>{
        'id': 'waterway',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'waterway',
        'paint': <String, Object?>{
          'line-color': _waterLine,
          'line-width': _zoomWidth([[8, .4], [14, 1.2], [18, 4]]),
        },
      },
      <String, Object?>{
        'id': 'aeroway',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'aeroway',
        'minzoom': 11,
        'filter': <Object?>['==', <Object?>['geometry-type'], 'Polygon'],
        'paint': <String, Object?>{'fill-color': _landAlt},
      },
      <String, Object?>{
        'id': 'building',
        'type': 'fill',
        'source': 'openmaptiles',
        'source-layer': 'building',
        'minzoom': 14,
        'maxzoom': 15.2,
        'paint': <String, Object?>{
          'fill-color': _building,
          'fill-opacity': <Object?>['interpolate', ['linear'], ['zoom'], 14, 0, 15, 1],
        },
      },
      // Edificios en 3D con la cámara inclinada, muy suaves (el prototipo
      // inclina el mapa y deja ver las manzanas).
      <String, Object?>{
        'id': 'building-3d',
        'type': 'fill-extrusion',
        'source': 'openmaptiles',
        'source-layer': 'building',
        'minzoom': 15,
        'paint': <String, Object?>{
          'fill-extrusion-color': _building,
          'fill-extrusion-height': <Object?>['coalesce', ['get', 'render_height'], 6],
          'fill-extrusion-base': <Object?>['coalesce', ['get', 'render_min_height'], 0],
          'fill-extrusion-opacity': .92,
          'fill-extrusion-vertical-gradient': true,
        },
      },
      <String, Object?>{
        'id': 'rail',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'transportation',
        'minzoom': 12,
        'filter': <Object?>[
          'all',
          <Object?>['==', <Object?>['get', 'class'], 'rail'],
          <Object?>['!=', <Object?>['get', 'brunnel'], 'tunnel'],
        ],
        'paint': <String, Object?>{
          'line-color': '#C3C8BC',
          'line-width': _zoomWidth([[12, .6], [18, 2]]),
          'line-dasharray': <Object?>[3, 3],
        },
      },
      <String, Object?>{
        'id': 'path',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'transportation',
        'minzoom': 15,
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', ['path', 'track', 'pedestrian']],
        ],
        'paint': <String, Object?>{
          'line-color': '#CBD0C4',
          'line-width': _zoomWidth([[15, .6], [19, 2]]),
          'line-dasharray': <Object?>[2, 2],
        },
      },
      for (final entry in roads.entries) ...<Object?>[
        <String, Object?>{
          'id': 'road-${entry.key}-casing',
          'type': 'line',
          'source': 'openmaptiles',
          'source-layer': 'transportation',
          'filter': roadFilter(entry.key),
          'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
          'paint': <String, Object?>{
            'line-color': _roadCasing,
            'line-width': _zoomWidth([for (final stop in entry.value) [stop[0], stop[1] + (stop[1] < 3 ? .8 : 2)]]),
          },
        },
      ],
      for (final entry in roads.entries) ...<Object?>[
        <String, Object?>{
          'id': 'road-${entry.key}',
          'type': 'line',
          'source': 'openmaptiles',
          'source-layer': 'transportation',
          'filter': roadFilter(entry.key),
          'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
          'paint': <String, Object?>{
            'line-color': _road,
            'line-width': _zoomWidth(entry.value),
          },
        },
      ],
      <String, Object?>{
        'id': 'boundary',
        'type': 'line',
        'source': 'openmaptiles',
        'source-layer': 'boundary',
        'maxzoom': 10,
        'filter': <Object?>['<=', <Object?>['get', 'admin_level'], 4],
        'paint': <String, Object?>{
          'line-color': '#BFC5B7',
          'line-width': .8,
          'line-dasharray': <Object?>[3, 2],
        },
      },
      <String, Object?>{
        'id': 'road-label',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'transportation_name',
        'minzoom': 14,
        'layout': <String, Object?>{
          'symbol-placement': 'line',
          'text-field': <Object?>['coalesce', ['get', 'name:es'], ['get', 'name']],
          'text-font': <Object?>['Noto Sans Regular'],
          'text-size': <Object?>['interpolate', ['linear'], ['zoom'], 14, 9, 19, 12],
          'text-letter-spacing': .12,
          'text-transform': 'uppercase',
          'text-max-angle': 30,
        },
        'paint': <String, Object?>{
          'text-color': _label,
          'text-halo-color': _land,
          'text-halo-width': 1.4,
        },
      },
      <String, Object?>{
        'id': 'water-label',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'water_name',
        'layout': <String, Object?>{
          'text-field': <Object?>['coalesce', ['get', 'name:es'], ['get', 'name']],
          'text-font': <Object?>['Noto Sans Italic'],
          'text-size': 11,
          'text-letter-spacing': .2,
        },
        'paint': <String, Object?>{'text-color': '#86A096', 'text-halo-color': _water, 'text-halo-width': 1},
      },
      <String, Object?>{
        'id': 'park-label',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'park',
        'minzoom': 14,
        'layout': <String, Object?>{
          'text-field': <Object?>['coalesce', ['get', 'name:es'], ['get', 'name']],
          'text-font': <Object?>['Noto Sans Regular'],
          'text-size': 11,
          'text-letter-spacing': .1,
          'text-max-width': 7,
        },
        'paint': <String, Object?>{'text-color': '#7C8E70', 'text-halo-color': _park, 'text-halo-width': 1.2},
      },
      <String, Object?>{
        'id': 'place-label',
        'type': 'symbol',
        'source': 'openmaptiles',
        'source-layer': 'place',
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', ['city', 'town', 'village', 'suburb', 'neighbourhood', 'quarter']],
        ],
        'layout': <String, Object?>{
          'text-field': <Object?>['coalesce', ['get', 'name:es'], ['get', 'name']],
          'text-font': <Object?>['Noto Sans Bold'],
          'text-size': <Object?>['interpolate', ['linear'], ['zoom'], 8, 11, 16, 14],
          'text-letter-spacing': .16,
          'text-transform': 'uppercase',
          'text-max-width': 8,
        },
        'paint': <String, Object?>{
          'text-color': '#7B8170',
          'text-halo-color': _land,
          'text-halo-width': 1.6,
        },
      },
    ];
  }

  static List<Object?> _appLayers() {
    List<Object?> byState(Object? current, Object? other) => <Object?>[
      'match',
      <Object?>['get', 'dataState'],
      'CURRENT',
      current,
      other,
    ];
    return <Object?>[
      // Lejos: puntos discretos (49 insignias a la vez tapan el mapa); cerca: la
      // insignia de bus del prototipo.
      <String, Object?>{
        'id': 'yegamo-stops-dots',
        'type': 'circle',
        'source': 'yegamo-stops',
        'maxzoom': 15,
        'paint': <String, Object?>{
          'circle-radius': _zoomWidth([[10, 2.2], [14, 4]]),
          'circle-color': '#4C583E',
          'circle-stroke-color': '#FFFFFF',
          'circle-stroke-width': 1.4,
          'circle-opacity': byState(1, .55),
          'circle-stroke-opacity': byState(1, .55),
        },
      },
      <String, Object?>{
        'id': 'yegamo-stops',
        'type': 'symbol',
        'source': 'yegamo-stops',
        'minzoom': 15,
        'layout': <String, Object?>{
          'icon-image': stopIcon,
          'icon-size': _zoomWidth([[10, .62], [15, .85], [19, 1.15]]),
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
        'paint': <String, Object?>{
          'icon-opacity': byState(1, .6),
          'icon-opacity-transition': <String, Object?>{'duration': 450, 'delay': 0},
        },
      },
      <String, Object?>{
        'id': 'yegamo-places',
        'type': 'symbol',
        'source': 'yegamo-places',
        'layout': <String, Object?>{
          'icon-image': placeIcon,
          'icon-size': _zoomWidth([[10, .75], [15, 1], [19, 1.25]]),
          'icon-anchor': 'bottom',
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
        'paint': <String, Object?>{'icon-opacity': byState(1, .65)},
      },
      // Borde blanco bajo la ruta, como en el prototipo.
      <String, Object?>{
        'id': 'yegamo-routes-casing',
        'type': 'line',
        'source': 'yegamo-routes',
        'filter': <Object?>['!=', <Object?>['get', 'dashed'], true],
        'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': '#FFFFFF',
          'line-width': _zoomWidth([[10, 5], [16, 11], [19, 16]]),
          'line-opacity': .96,
        },
      },
      <String, Object?>{
        'id': 'yegamo-routes-layer',
        'type': 'line',
        'source': 'yegamo-routes',
        'filter': <Object?>['!=', <Object?>['get', 'dashed'], true],
        'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': '#2C3424',
          'line-width': _zoomWidth([[10, 3], [16, 6.5], [19, 10]]),
        },
      },
      // Tramos a pie: punteados en oliva, igual que el prototipo.
      <String, Object?>{
        'id': 'yegamo-routes-walk',
        'type': 'line',
        'source': 'yegamo-routes',
        'filter': <Object?>['==', <Object?>['get', 'dashed'], true],
        'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': '#4C583E',
          'line-width': _zoomWidth([[10, 3.6], [16, 6], [19, 8]]),
          'line-dasharray': <Object?>[0.05, 2],
        },
      },
      <String, Object?>{
        'id': 'yegamo-endpoints-layer',
        'type': 'symbol',
        'source': 'yegamo-endpoints',
        'layout': <String, Object?>{
          'icon-image': <Object?>['match', ['get', 'kind'], 'origin', originIcon, destinationIcon],
          'icon-size': _zoomWidth([[10, .8], [15, 1], [19, 1.25]]),
          'icon-anchor': 'bottom',
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
      },
      // Posición del usuario: halo que respira + punto.
      <String, Object?>{
        'id': 'yegamo-me-halo',
        'type': 'circle',
        'source': 'yegamo-me',
        'paint': <String, Object?>{
          'circle-radius': 14,
          'circle-color': '#768064',
          'circle-opacity': .28,
          'circle-radius-transition': <String, Object?>{'duration': 1400, 'delay': 0},
          'circle-opacity-transition': <String, Object?>{'duration': 1400, 'delay': 0},
          'circle-pitch-alignment': 'map',
        },
      },
      <String, Object?>{
        'id': 'yegamo-me',
        'type': 'circle',
        'source': 'yegamo-me',
        'paint': <String, Object?>{
          'circle-radius': 7.5,
          'circle-color': '#2C3424',
          'circle-stroke-color': '#FFFFFF',
          'circle-stroke-width': 3,
        },
      },
      <String, Object?>{
        'id': 'yegamo-me-label',
        'type': 'symbol',
        'source': 'yegamo-me',
        'filter': <Object?>['has', 'label'],
        'layout': <String, Object?>{
          'icon-image': <Object?>['concat', 'yg-pill-', ['get', 'label']],
          'icon-anchor': 'bottom',
          'icon-offset': <Object?>[0, -14],
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
      },
      // Vehículos: solo con posición en vivo de una fuente autorizada. Mientras
      // no exista, la fuente queda vacía y no se dibuja nada.
      <String, Object?>{
        'id': 'yegamo-vehicles',
        'type': 'symbol',
        'source': 'yegamo-vehicles',
        'layout': <String, Object?>{
          'icon-image': 'yg-bus',
          'icon-rotate': <Object?>['coalesce', ['get', 'bearing'], 0],
          'icon-rotation-alignment': 'map',
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
      },
      <String, Object?>{
        'id': 'yegamo-vehicles-label',
        'type': 'symbol',
        'source': 'yegamo-vehicles',
        'filter': <Object?>['has', 'line'],
        'layout': <String, Object?>{
          'icon-image': <Object?>['concat', 'yg-pill-', ['get', 'line']],
          'icon-anchor': 'bottom',
          'icon-offset': <Object?>[0, -16],
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
      },
    ];
  }

  static const Map<String, Object?> _emptyFeatureCollection = <String, Object?>{
    'type': 'FeatureCollection',
    'features': <Object?>[],
  };
}
