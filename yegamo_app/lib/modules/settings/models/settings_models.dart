import '../../planner/models/travel_preferences.dart';

class SettingsState {
  const SettingsState({
    required this.locationConsent,
    required this.reduceMotion,
    required this.demoCatalogEnabled,
    this.preferences = const TravelPreferences(),
    this.lastExport,
    this.message,
  });

  final bool locationConsent;
  final bool reduceMotion;
  final bool demoCatalogEnabled;
  final TravelPreferences preferences;
  final String? lastExport;
  final String? message;

  SettingsState copyWith({
    bool? locationConsent,
    TravelPreferences? preferences,
    String? lastExport,
    String? message,
  }) => SettingsState(
    locationConsent: locationConsent ?? this.locationConsent,
    reduceMotion: reduceMotion,
    demoCatalogEnabled: demoCatalogEnabled,
    preferences: preferences ?? this.preferences,
    lastExport: lastExport ?? this.lastExport,
    message: message ?? this.message,
  );
}

class DemoStateEntry {
  const DemoStateEntry({required this.name, required this.description});

  final String name;
  final String description;
}

const demoStateCatalog = <DemoStateEntry>[
  DemoStateEntry(name: 'ok', description: 'Datos actuales con calidad visible.'),
  DemoStateEntry(name: 'offline', description: 'Cache local con frescura explícita.'),
  DemoStateEntry(name: 'stale', description: 'Datos que deben revisarse antes de salir.'),
  DemoStateEntry(name: 'degraded', description: 'Fuente disponible con calidad reducida.'),
  DemoStateEntry(name: 'permission', description: 'Ubicación opcional pendiente de permiso.'),
  DemoStateEntry(name: 'nocoverage', description: 'La fuente no cubre la ubicación consultada.'),
];
