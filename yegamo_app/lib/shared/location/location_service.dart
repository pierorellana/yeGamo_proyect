import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../storage/local_storage.dart';

enum LocationAccess {
  granted,
  denied,
  deniedForever,
  serviceDisabled,
  restricted,
}

class GeoCoordinate {
  const GeoCoordinate({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;
}

abstract interface class LocationService {
  Future<LocationAccess> checkPermission();

  Future<LocationAccess> requestWhileInUse();

  Future<GeoCoordinate?> currentPosition();
}

/// Owns the consent decision separately from the OS permission.
/// OS permission means the platform allows access; this consent means yeGamo
/// may include a precise coordinate in an active-journey request.
class LocationConsentStore {
  LocationConsentStore(this._storage);

  final LocalStorage _storage;

  Future<bool> read() async {
    return await _storage.read(YeGamoStorageKeys.locationConsent) == 'true';
  }

  Future<void> set(bool value) async {
    if (value) {
      await _storage.write(YeGamoStorageKeys.locationConsent, 'true');
    } else {
      await _storage.remove(YeGamoStorageKeys.locationConsent);
    }
  }
}

class PrivacyAwareLocationReader {
  PrivacyAwareLocationReader(this._locationService, this._consentStore);

  final LocationService _locationService;
  final LocationConsentStore _consentStore;

  Future<GeoCoordinate?> readIfConsented() async {
    if (!await _consentStore.read()) return null;
    return _locationService.currentPosition();
  }
}

class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService();

  @override
  Future<LocationAccess> checkPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return LocationAccess.serviceDisabled;
    }
    return _mapPermission(await Geolocator.checkPermission());
  }

  @override
  Future<LocationAccess> requestWhileInUse() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return LocationAccess.serviceDisabled;
    }
    return _mapPermission(await Geolocator.requestPermission());
  }

  // Inicio, Cercanos, búsqueda y planificador piden la posición casi a la vez;
  // cada pedido lanzaba un fix de GPS nuevo y todas las pantallas esperaban.
  // Se comparte la lectura en curso y se reutiliza un fix reciente.
  static const _freshFor = Duration(seconds: 45);
  static GeoCoordinate? _cached;
  static DateTime? _cachedAt;
  static Future<GeoCoordinate?>? _inFlight;

  @override
  Future<GeoCoordinate?> currentPosition() async {
    final permission = await checkPermission();
    if (permission != LocationAccess.granted) return null;
    final cachedAt = _cachedAt;
    if (_cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _freshFor) {
      return _cached;
    }
    final pending = _inFlight ??= _readFix().whenComplete(() => _inFlight = null);
    return pending;
  }

  static Future<GeoCoordinate?> _readFix() async {
    try {
      // Sin límite de tiempo, un GPS sin señal dejaba la UI esperando siempre.
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 25),
        ),
      );
      return _remember(position.latitude, position.longitude);
    } on TimeoutException {
      // Sin fix nuevo a tiempo: la última posición real del dispositivo es
      // preferible a no tener origen; nunca se inventa una.
      return _lastKnown();
    } on LocationServiceDisabledException {
      return null;
    } on PermissionDeniedException {
      return null;
    }
  }

  static GeoCoordinate _remember(double latitude, double longitude) {
    _cached = GeoCoordinate(latitude: latitude, longitude: longitude);
    _cachedAt = DateTime.now();
    return _cached!;
  }

  static Future<GeoCoordinate?> _lastKnown() async {
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last == null) return null;
      return GeoCoordinate(latitude: last.latitude, longitude: last.longitude);
    } on Exception {
      return null;
    }
  }

  static LocationAccess _mapPermission(LocationPermission permission) =>
      switch (permission) {
        LocationPermission.always ||
        LocationPermission.whileInUse => LocationAccess.granted,
        LocationPermission.denied => LocationAccess.denied,
        LocationPermission.deniedForever => LocationAccess.deniedForever,
        LocationPermission.unableToDetermine => LocationAccess.restricted,
      };
}
