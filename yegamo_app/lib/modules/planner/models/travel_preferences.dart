import 'dart:convert';

import '../../../shared/storage/local_storage.dart';
import 'planner_models.dart';

/// Valores por defecto del planificador (RF-003): preferencia de ranking,
/// caminata máxima y margen extra personal. Viven en el dispositivo (también
/// para invitados) y se sincronizan con la cuenta cuando hay sesión.
class TravelPreferences {
  const TravelPreferences({
    this.defaultPreference = TravelPreference.balanced,
    this.maxWalkMin = defaultMaxWalkMin,
    this.extraSafetyMarginMin = 0,
  });

  static const defaultMaxWalkMin = 12;
  static const walkChoices = <int>[8, 12, 20, 30];
  static const marginChoices = <int>[0, 5, 10, 15];

  final TravelPreference defaultPreference;
  final int maxWalkMin;
  final int extraSafetyMarginMin;

  TravelPreferences copyWith({
    TravelPreference? defaultPreference,
    int? maxWalkMin,
    int? extraSafetyMarginMin,
  }) => TravelPreferences(
    defaultPreference: defaultPreference ?? this.defaultPreference,
    maxWalkMin: (maxWalkMin ?? this.maxWalkMin).clamp(1, 60).toInt(),
    extraSafetyMarginMin: (extraSafetyMarginMin ?? this.extraSafetyMarginMin)
        .clamp(0, 60)
        .toInt(),
  );

  /// Cuerpo de `PATCH /v1/me/preferences` (contrato `UserPreferences`).
  Map<String, Object?> toApiJson() => <String, Object?>{
    'defaultPreference': defaultPreference.apiValue,
    'maxWalkMin': maxWalkMin,
    'extraSafetyMarginMin': extraSafetyMarginMin,
  };

  Map<String, Object?> toJson() => <String, Object?>{
    'defaultPreference': defaultPreference.name,
    'maxWalkMin': maxWalkMin,
    'extraSafetyMarginMin': extraSafetyMarginMin,
  };

  static TravelPreferences fromJson(Object? raw) {
    if (raw is! Map) return const TravelPreferences();
    final preference = TravelPreference.values.where(
      (value) => value.name == raw['defaultPreference'],
    );
    final walk = raw['maxWalkMin'];
    final margin = raw['extraSafetyMarginMin'];
    return const TravelPreferences().copyWith(
      defaultPreference: preference.isEmpty ? null : preference.first,
      maxWalkMin: walk is int ? walk : null,
      extraSafetyMarginMin: margin is int ? margin : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TravelPreferences &&
      other.defaultPreference == defaultPreference &&
      other.maxWalkMin == maxWalkMin &&
      other.extraSafetyMarginMin == extraSafetyMarginMin;

  @override
  int get hashCode =>
      Object.hash(defaultPreference, maxWalkMin, extraSafetyMarginMin);
}

class TravelPreferencesStore {
  TravelPreferencesStore(this._storage);

  final LocalStorage _storage;

  Future<TravelPreferences> read() async {
    final raw = await _storage.read(YeGamoStorageKeys.travelPreferences);
    if (raw == null) return const TravelPreferences();
    try {
      return TravelPreferences.fromJson(jsonDecode(raw));
    } on FormatException {
      return const TravelPreferences();
    }
  }

  Future<void> write(TravelPreferences value) => _storage.write(
    YeGamoStorageKeys.travelPreferences,
    jsonEncode(value.toJson()),
  );
}
