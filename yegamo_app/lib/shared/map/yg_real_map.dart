import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../env/config/app_config.dart';
import '../design_system/yg_tokens.dart';
import '../location/location_service.dart';
import '../design_system/yg_motion.dart';
import 'yg_map_icons.dart';
import 'yg_map_style.dart';
import 'yg_map_view.dart';

class YgMapPoint {
  const YgMapPoint({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.kind,
    required this.dataState,
  });

  final String id;
  final double latitude;
  final double longitude;
  final YgMapPointKind kind;
  final String dataState;
}

enum YgMapPointKind { stop, place, origin, destination }

/// Segmento dibujable. Solo se crea a partir de coordenadas que entrega el plan
/// (extremos de un tramo a pie); nunca se interpola una ruta de transporte.
class YgMapLine {
  const YgMapLine({required this.id, required this.coordinates, this.dashed = true});

  final String id;
  final List<GeoCoordinate> coordinates;
  final bool dashed;
}

/// Vehículo con posición en vivo. Solo se dibuja si viene de una fuente
/// autorizada y con marca de tiempo reciente (ADR-005); si no, se descarta.
class YgMapVehicle {
  const YgMapVehicle({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.observedAt,
    required this.sourceAuthorized,
    this.line,
    this.bearing,
  });

  final String id;
  final double latitude;
  final double longitude;
  final DateTime? observedAt;
  final bool sourceAuthorized;
  final String? line;
  final double? bearing;

  static const maxAge = Duration(seconds: 60);

  bool isLive(DateTime now) =>
      sourceAuthorized &&
      observedAt != null &&
      !observedAt!.isAfter(now.add(const Duration(seconds: 5))) &&
      now.difference(observedAt!) <= maxAge;
}

/// GeoJSON de los vehículos que cumplen las reglas de «en vivo».
Map<String, dynamic> ygVehicleCollection(List<YgMapVehicle> vehicles, DateTime now) => <String, dynamic>{
  'type': 'FeatureCollection',
  'features': [
    for (final v in vehicles)
      if (v.isLive(now))
        <String, dynamic>{
          'type': 'Feature',
          'id': v.id,
          'geometry': <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[v.longitude, v.latitude],
          },
          'properties': <String, dynamic>{
            if (v.line != null) 'line': v.line,
            if (v.bearing != null) 'bearing': v.bearing,
          },
        },
  ],
};

/// Tramo inicial de una polilínea (`t` de 0 a 1 de su longitud); alimenta la
/// animación de trazado de la ruta.
List<GeoCoordinate> ygPartialLine(List<GeoCoordinate> line, double t) {
  if (line.length < 2 || t >= 1) return line;
  if (t <= 0) return <GeoCoordinate>[line.first, line.first];
  double dist(GeoCoordinate a, GeoCoordinate b) {
    final dy = b.latitude - a.latitude;
    final dx = (b.longitude - a.longitude) * cos(a.latitude * pi / 180);
    return sqrt(dx * dx + dy * dy);
  }
  var total = 0.0;
  for (var i = 1; i < line.length; i++) {
    total += dist(line[i - 1], line[i]);
  }
  var remaining = total * t;
  final out = <GeoCoordinate>[line.first];
  for (var i = 1; i < line.length; i++) {
    final seg = dist(line[i - 1], line[i]);
    if (seg >= remaining) {
      final f = seg == 0 ? 0.0 : remaining / seg;
      out.add(GeoCoordinate(
        latitude: line[i - 1].latitude + (line[i].latitude - line[i - 1].latitude) * f,
        longitude: line[i - 1].longitude + (line[i].longitude - line[i - 1].longitude) * f,
      ));
      return out;
    }
    remaining -= seg;
    out.add(line[i]);
  }
  return out;
}

class YgRealMap extends StatefulWidget {
  const YgRealMap({
    super.key,
    required this.view,
    required this.config,
    required this.locationService,
    required this.mapController,
    this.points = const <YgMapPoint>[],
    this.lines = const <YgMapLine>[],
    this.vehicles = const <YgMapVehicle>[],
    this.onTap,
    this.focusTarget,
    this.focusRequestVersion = 0,
  });

  final YgMapView view;
  final AppConfig config;
  final LocationService locationService;
  final YgMapController mapController;
  final List<YgMapPoint> points;
  final List<YgMapLine> lines;

  /// Vehículos en vivo (hoy ninguna fuente autorizada los entrega).
  final List<YgMapVehicle> vehicles;

  /// Toque sobre el mapa con coordenadas válidas (selección de ubicación).
  final ValueChanged<GeoCoordinate>? onTap;
  final GeoCoordinate? focusTarget;
  final int focusRequestVersion;

  @override
  State<YgRealMap> createState() => _YgRealMapState();
}

class _YgRealMapState extends State<YgRealMap> {
  static const _fallbackCenter = GeoCoordinate(
    latitude: -2.1700,
    longitude: -79.9000,
  );

  MapLibreMapController? _controller;
  Timer? _styleFallbackTimer;
  GeoCoordinate _center = _fallbackCenter;
  bool _locationGranted = false;
  bool _styleLoaded = false;
  bool _dynamicLayersAdded = false;
  bool _mapUnavailable = false;
  bool _usingFallbackStyle = false;
  bool _imagesAdded = false;
  bool _reduceMotion = false;
  int _lastFocusRequestVersion = 0;
  GeoCoordinate? _mePosition;
  final Set<String> _pills = <String>{};
  Timer? _pulseTimer;
  Timer? _routeTimer;
  Timer? _locationTimer;
  bool _pulseOut = false;
  String _routeKey = '';

  /// Inclinación de la cámara (el prototipo muestra el mapa en perspectiva).
  static const double _tilt = 52;

  bool get _hasRemoteStyle => widget.config.mapStyleUrl.trim().isNotEmpty;

  /// Estilo propio «Bosque claro» (vectorial) salvo que se configure otro.
  bool get _branded => !_hasRemoteStyle && !_usingFallbackStyle;

  /// Respaldo raster de OSM si el estilo vectorial no carga.
  bool get _usesFallbackStyle => _usingFallbackStyle;

  String get _styleString {
    if (_usingFallbackStyle) {
      return YgMapStyle.fallback(tileUrl: widget.config.mapTileUrl);
    }
    return _hasRemoteStyle ? widget.config.mapStyleUrl : _brandedStyle;
  }

  late final String _brandedStyle = YgMapStyle.branded();

  double get _initialTilt => _branded ? _tilt : 0;

  @override
  void initState() {
    super.initState();
    _attachNativeCamera();
    _loadLocation();
    _scheduleStyleFallback();
    _locationTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && widget.view.locOn) _loadLocation(recenter: false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = YgMotionScope.reduced(context);
    if (reduced != _reduceMotion) {
      _reduceMotion = reduced;
      _startPulse();
    }
  }

  @override
  void didUpdateWidget(covariant YgRealMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mapController != widget.mapController) {
      oldWidget.mapController.detachNativeCamera();
      _attachNativeCamera();
    }
    if (!oldWidget.view.locOn && widget.view.locOn) _loadLocation();
    if (oldWidget.points != widget.points ||
        oldWidget.lines != widget.lines ||
        oldWidget.vehicles != widget.vehicles ||
        oldWidget.view.mode != widget.view.mode) {
      _updateSources();
    }
    if (oldWidget.focusRequestVersion != widget.focusRequestVersion) {
      _focusMap();
    }
  }

  void _attachNativeCamera() {
    widget.mapController.attachNativeCamera(
      zoomBy: _zoomBy,
      panBy: _panBy,
      reset: _resetCamera,
    );
  }

  Future<void> _zoomBy(double factor) async {
    final controller = _controller;
    if (controller == null) return;
    await controller.animateCamera(CameraUpdate.zoomBy(log(factor) / log(2)));
  }

  Future<void> _panBy(Offset delta) async {
    final controller = _controller;
    if (controller == null) return;
    // CameraUpdate.scrollBy moves the camera target. To make the map follow
    // the user's finger, the camera moves in the opposite screen direction.
    await controller.moveCamera(CameraUpdate.scrollBy(-delta.dx, -delta.dy));
  }

  Future<void> _resetCamera() async {
    final controller = _controller;
    if (controller == null) return;
    final position = widget.view.locOn
        ? await widget.locationService.currentPosition()
        : null;
    final target = position ?? _center;
    await _flyTo(controller, target, position == null ? 12.5 : 14.2);
  }

  Future<void> _flyTo(MapLibreMapController controller, GeoCoordinate target, double zoom) {
    return controller.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: LatLng(target.latitude, target.longitude),
          zoom: zoom,
          tilt: _initialTilt,
        ),
      ),
      duration: const Duration(milliseconds: 900),
    );
  }

  void _scheduleStyleFallback() {
    _styleFallbackTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted || _styleLoaded || _usingFallbackStyle) return;
      setState(() {
        _usingFallbackStyle = true;
        _styleLoaded = false;
        _dynamicLayersAdded = false;
        _imagesAdded = false;
        _mapUnavailable = false;
      });
    });
  }

  Future<void> _loadLocation({bool recenter = true}) async {
    if (!widget.view.locOn) return;
    final position = await widget.locationService.currentPosition();
    if (!mounted || position == null) return;
    _locationGranted = true;
    _center = position;
    _mePosition = position;
    final controller = _controller;
    if (controller == null) {
      setState(() {});
      return;
    }
    if (recenter) await _flyTo(controller, position, 14.2);
    await _updateMe(controller);
  }

  /// Punto del usuario y halo; solo existe con una posición real.
  Future<void> _updateMe(MapLibreMapController controller) async {
    if (!_branded || !_styleLoaded) return;
    final position = _mePosition;
    final inJourney = widget.view.mode == YgMapMode.active || widget.view.mode == YgMapMode.getoff;
    try {
      if (inJourney) await _ensurePill(controller, 'tú');
      await controller.setGeoJsonSource('yegamo-me', <String, dynamic>{
        'type': 'FeatureCollection',
        'features': [
          if (position != null && widget.view.locOn)
            <String, dynamic>{
              'type': 'Feature',
              'geometry': <String, dynamic>{
                'type': 'Point',
                'coordinates': <double>[position.longitude, position.latitude],
              },
              'properties': <String, dynamic>{if (inJourney) 'label': 'tú'},
            },
        ],
      });
    } on Exception {
      // El punto es decorativo; si falla no se declara el mapa caído.
    }
  }

  Future<void> _ensurePill(MapLibreMapController controller, String label) async {
    if (!_pills.add(label)) return;
    await controller.addImage('yg-pill-$label', await YgMapIcons.pill(label));
  }

  Future<void> _addImages(MapLibreMapController controller) async {
    final images = <String, Future<Uint8List>>{
      YgMapStyle.stopIcon: YgMapIcons.stop(),
      YgMapStyle.placeIcon: YgMapIcons.place(),
      YgMapStyle.originIcon: YgMapIcons.origin(),
      YgMapStyle.destinationIcon: YgMapIcons.destination(),
      'yg-bus': YgMapIcons.bus(),
    };
    for (final entry in images.entries) {
      await controller.addImage(entry.key, await entry.value);
    }
    _pills.clear();
    _imagesAdded = true;
  }

  /// El halo del usuario «respira» con transiciones nativas (sin repintar en Dart).
  void _startPulse() {
    _pulseTimer?.cancel();
    if (_reduceMotion || !_branded) return;
    _pulseTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) async {
      final controller = _controller;
      if (!mounted || controller == null || !_styleLoaded || _mePosition == null) return;
      _pulseOut = !_pulseOut;
      try {
        await controller.setLayerProperties(
          'yegamo-me-halo',
          CircleLayerProperties(
            circleRadius: _pulseOut ? 26 : 12,
            circleOpacity: _pulseOut ? .05 : .3,
          ),
        );
      } on Exception {
        // decorativo
      }
    });
  }

  void _onMapCreated(MapLibreMapController controller) {
    _controller = controller;
    _focusMap();
  }

  Future<void> _focusMap() async {
    final target = widget.focusTarget;
    final controller = _controller;
    if (target == null ||
        controller == null ||
        widget.focusRequestVersion <= _lastFocusRequestVersion) {
      return;
    }
    _lastFocusRequestVersion = widget.focusRequestVersion;
    await _flyTo(controller, target, 15);
  }

  Future<void> _onStyleLoaded() async {
    _styleFallbackTimer?.cancel();
    _styleLoaded = true;
    final controller = _controller;
    if (controller == null) return;
    try {
      if (_branded && !_imagesAdded) {
        await _addImages(controller);
        _startPulse();
        // El estilo ya está listo: inclinar la cámara como en el prototipo.
        unawaited(controller.animateCamera(
          CameraUpdate.tiltTo(_tilt),
          duration: const Duration(milliseconds: 900),
        ));
      }
      if (!_usesFallbackStyle && !_branded && !_dynamicLayersAdded) {
        await controller.addGeoJsonSource(
          'yegamo-stops',
          _featureCollection(YgMapPointKind.stop),
        );
        await controller.addGeoJsonSource(
          'yegamo-places',
          _featureCollection(YgMapPointKind.place),
        );
        await controller.addCircleLayer(
          'yegamo-stops',
          'yegamo-stops-layer',
          const CircleLayerProperties(
            circleRadius: 7,
            circleColor: '#4C583E',
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 2,
          ),
        );
        await controller.addCircleLayer(
          'yegamo-places',
          'yegamo-places-layer',
          const CircleLayerProperties(
            circleRadius: 8,
            circleColor: '#9C4F3A',
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 2,
          ),
        );
        await controller.addGeoJsonSource('yegamo-routes', _lineCollection());
        await controller.addLineLayer(
          'yegamo-routes',
          'yegamo-routes-layer',
          const LineLayerProperties(
            lineColor: '#4C583E',
            lineWidth: 4,
            lineDasharray: <double>[2, 2],
            lineCap: 'round',
          ),
        );
        await controller.addGeoJsonSource(
          'yegamo-endpoints',
          _featureCollection(YgMapPointKind.origin, YgMapPointKind.destination),
        );
        await controller.addCircleLayer(
          'yegamo-endpoints',
          'yegamo-endpoints-layer',
          const CircleLayerProperties(
            circleRadius: 9,
            circleColor: <dynamic>[
              'match',
              <dynamic>['get', 'kind'],
              'origin',
              '#2F7D4F',
              '#9C4F3A',
            ],
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 3,
          ),
        );
        _dynamicLayersAdded = true;
      }
      await _updateSources();
    } on Exception {
      if (mounted) setState(() => _mapUnavailable = true);
    }
  }

  Future<void> _updateSources() async {
    if (!_styleLoaded) return;
    final controller = _controller;
    if (controller == null) return;
    if (!_usesFallbackStyle && !_branded && !_dynamicLayersAdded) return;
    if (_branded && !_imagesAdded) return;
    try {
      await controller.setGeoJsonSource(
        'yegamo-stops',
        _featureCollection(YgMapPointKind.stop),
      );
      await controller.setGeoJsonSource(
        'yegamo-places',
        _featureCollection(YgMapPointKind.place),
      );
      await _setRoutes(controller);
      await controller.setGeoJsonSource(
        'yegamo-endpoints',
        _featureCollection(YgMapPointKind.origin, YgMapPointKind.destination),
      );
      if (_branded) {
        await _updateMe(controller);
        await _updateVehicles(controller);
      }
      await _fitRoute(controller);
    } on Exception {
      if (mounted) setState(() => _mapUnavailable = true);
    }
  }

  /// Vehículos: solo los de una fuente autorizada y recientes llegan al mapa.
  Future<void> _updateVehicles(MapLibreMapController controller) async {
    final now = DateTime.now();
    for (final vehicle in widget.vehicles) {
      final line = vehicle.line;
      if (line != null && vehicle.isLive(now)) await _ensurePill(controller, line);
    }
    await controller.setGeoJsonSource('yegamo-vehicles', ygVehicleCollection(widget.vehicles, now));
  }

  /// La ruta se traza con una animación corta; con «reducir movimiento» aparece completa.
  Future<void> _setRoutes(MapLibreMapController controller) async {
    final key = widget.lines
        .map((l) => '${l.id}:${l.coordinates.length}:${l.coordinates.firstOrNull?.latitude}')
        .join('|');
    if (_routeTimer?.isActive ?? false) return;
    final fresh = key != _routeKey;
    _routeKey = key;
    if (!fresh || !_branded || _reduceMotion || widget.lines.isEmpty) {
      await controller.setGeoJsonSource('yegamo-routes', _lineCollection());
      return;
    }
    const steps = 16;
    var step = 0;
    _routeTimer = Timer.periodic(const Duration(milliseconds: 45), (timer) async {
      step += 1;
      final progress = Curves.easeOutCubic.transform((step / steps).clamp(0.0, 1.0));
      if (step >= steps) timer.cancel();
      if (!mounted || _controller == null) return;
      try {
        await _controller!.setGeoJsonSource('yegamo-routes', _lineCollection(progress: progress));
      } on Exception {
        timer.cancel();
      }
    });
  }

  Map<String, dynamic> _lineCollection({double progress = 1}) => <String, dynamic>{
    'type': 'FeatureCollection',
    'features': widget.lines
        .where((line) => line.coordinates.length >= 2)
        .map(
          (line) => <String, dynamic>{
            'type': 'Feature',
            'id': line.id,
            'geometry': <String, dynamic>{
              'type': 'LineString',
              'coordinates': [
                for (final c in ygPartialLine(line.coordinates, progress)) <double>[c.longitude, c.latitude],
              ],
            },
            'properties': <String, dynamic>{'dashed': line.dashed},
          },
        )
        .toList(growable: false),
  };

  String _lastFitKey = '';

  /// Encuadra el recorrido (extremos y segmentos) cuando cambia.
  Future<void> _fitRoute(MapLibreMapController controller) async {
    final coords = <GeoCoordinate>[
      for (final p in widget.points)
        if (p.kind == YgMapPointKind.origin || p.kind == YgMapPointKind.destination)
          GeoCoordinate(latitude: p.latitude, longitude: p.longitude),
      for (final l in widget.lines) ...l.coordinates,
    ];
    final key = coords.map((c) => '${c.latitude},${c.longitude}').join('|');
    if (coords.length < 2 || key == _lastFitKey) return;
    _lastFitKey = key;
    var south = coords.first.latitude, north = south;
    var west = coords.first.longitude, east = west;
    for (final c in coords) {
      south = min(south, c.latitude);
      north = max(north, c.latitude);
      west = min(west, c.longitude);
      east = max(east, c.longitude);
    }
    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(south, west), northeast: LatLng(north, east)),
        left: 48,
        right: 48,
        top: 120,
        bottom: 320,
      ),
    );
    if (_branded) {
      await controller.animateCamera(
        CameraUpdate.tiltTo(_tilt),
        duration: const Duration(milliseconds: 600),
      );
    }
  }

  Map<String, dynamic> _featureCollection(
    YgMapPointKind kind, [
    YgMapPointKind? alsoKind,
  ]) {
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': widget.points
          .where((point) => point.kind == kind || point.kind == alsoKind)
          .map(
            (point) => <String, dynamic>{
              'type': 'Feature',
              'id': point.id,
              'geometry': <String, dynamic>{
                'type': 'Point',
                'coordinates': <double>[point.longitude, point.latitude],
              },
              'properties': <String, dynamic>{
                'kind': point.kind.name,
                'dataState': point.dataState,
              },
            },
          )
          .toList(growable: false),
    };
  }

  @override
  void dispose() {
    _styleFallbackTimer?.cancel();
    _pulseTimer?.cancel();
    _routeTimer?.cancel();
    _locationTimer?.cancel();
    widget.mapController.detachNativeCamera();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Mapa real de yeGamo',
      container: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MapLibreMap(
            styleString: _styleString,
            initialCameraPosition: CameraPosition(
              target: LatLng(_center.latitude, _center.longitude),
              zoom: 12.5,
              tilt: _initialTilt,
            ),
            onMapCreated: _onMapCreated,
            onMapClick: (_, latLng) {
              final lat = latLng.latitude;
              final lon = latLng.longitude;
              // Solo coordenadas válidas llegan a la pantalla que seleccionó el punto.
              if (lat.isFinite && lon.isFinite && lat.abs() <= 90 && lon.abs() <= 180) {
                widget.onTap?.call(GeoCoordinate(latitude: lat, longitude: lon));
              }
            },
            onStyleLoadedCallback: _onStyleLoaded,
            gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
              Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
            },
            rotateGesturesEnabled: true,
            scrollGesturesEnabled: true,
            zoomGesturesEnabled: true,
            tiltGesturesEnabled: true,
            doubleClickZoomEnabled: true,
            dragEnabled: true,
            // El punto del usuario lo dibuja yeGamo con su paleta; el nativo solo en estilos remotos.
            myLocationEnabled: !_branded && _locationGranted && widget.view.locOn,
            logoEnabled: false,
            compassEnabled: false,
            attributionButtonPosition: AttributionButtonPosition.bottomLeft,
            attributionButtonMargins: const Point<num>(16, 44),
            foregroundLoadColor: Colors.transparent,
          ),
          // Bruma del horizonte: la perspectiva se funde con el fondo, como en el prototipo.
          if (_branded)
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 220,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xF2EEF1EC), Color(0x00EEF1EC)],
                    ),
                  ),
                ),
              ),
            ),
          if (_branded || _usesFallbackStyle)
            Positioned(
              left: 12,
              bottom: 8,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0xCCF4F5F1),
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Text(
                      _branded
                          ? 'OpenFreeMap © OpenMapTiles Data from OpenStreetMap'
                          : '© OpenStreetMap contributors',
                      style: const TextStyle(fontSize: 10, color: YgColors.text2),
                    ),
                  ),
                ),
              ),
            ),
          if (_mapUnavailable)
            const Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xEEF4F5F1),
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'El mapa no está disponible en este momento.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: YgColors.text2),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
