import '../../../shared/models/api_error.dart';
import '../../../shared/models/data_state.dart';
import '../../../shared/location/location_service.dart';

class NearbyStop {
  const NearbyStop({
    required this.id,
    required this.name,
    required this.distanceM,
    required this.dataState,
    this.source,
    this.latitude,
    this.longitude,
  });

  final String id;
  final String name;
  final double? distanceM;
  final DataState dataState;
  final String? source;
  final double? latitude;
  final double? longitude;

  factory NearbyStop.fromJson(Map<String, Object?> json) {
    return NearbyStop(
      id: json['id'] as String? ?? 'unknown',
      name: json['name'] as String? ?? 'Parada sin nombre',
      distanceM: _number(json['distanceM']),
      dataState:
          DataStateParsing.fromApiValue(json['dataState']) ?? DataState.current,
      source: json['source'] as String?,
      latitude: _number(_location(json)['lat'] ?? json['lat']),
      longitude: _number(_location(json)['lon'] ?? json['lon']),
    );
  }

  static Map<String, Object?> _location(Map<String, Object?> json) =>
      json['location'] is Map
      ? Map<String, Object?>.from(json['location'] as Map)
      : const <String, Object?>{};

  static double? _number(Object? value) => switch (value) {
    num number => number.toDouble(),
    String text => double.tryParse(text),
    _ => null,
  };
}

class NearbySnapshot {
  const NearbySnapshot({
    required this.state,
    this.stops = const <NearbyStop>[],
    this.origin,
    this.error,
  });

  final UxState state;
  final List<NearbyStop> stops;
  final GeoCoordinate? origin;
  final ApiError? error;
}

/// Línea que pasa por una parada según OpenStreetMap (RF-021). No trae
/// horarios ni posiciones: solo qué líneas existen y en qué sentidos.
class StopLine {
  const StopLine({
    required this.shortName,
    this.longName,
    this.color,
    this.operator,
    this.directions = const <String>[],
  });

  final String shortName;
  final String? longName;
  final String? color;
  final String? operator;
  final List<String> directions;

  static StopLine? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final shortName = raw['shortName'];
    if (shortName is! String || shortName.trim().isEmpty) return null;
    final directions = raw['directions'];
    return StopLine(
      shortName: shortName.trim(),
      longName: raw['longName'] as String?,
      color: raw['color'] as String?,
      operator: raw['operator'] as String?,
      directions: directions is List
          ? directions.whereType<String>().toList(growable: false)
          : const <String>[],
    );
  }
}

enum StopRoutesPhase { loading, ready, failed }

class StopRoutesState {
  const StopRoutesState._(this.phase, this.lines, this.attribution);

  const StopRoutesState.loading()
    : this._(StopRoutesPhase.loading, const <StopLine>[], null);

  const StopRoutesState.failed()
    : this._(StopRoutesPhase.failed, const <StopLine>[], null);

  const StopRoutesState.ready(List<StopLine> lines, {String? attribution})
    : this._(StopRoutesPhase.ready, lines, attribution);

  final StopRoutesPhase phase;
  final List<StopLine> lines;
  final String? attribution;
}

/// RF-022: tiempo caminando a ~4,8 km/h (80 m/min) sobre la distancia en línea
/// recta del API. Es una estimación, por eso lleva «≈».
int? walkingMinutes(double? distanceM) {
  if (distanceM == null || distanceM < 0) return null;
  return (distanceM / 80).ceil().clamp(1, 999).toInt();
}
