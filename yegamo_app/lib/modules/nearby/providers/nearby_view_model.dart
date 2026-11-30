import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../shared/location/location_service.dart';
import '../../../shared/models/data_state.dart';
import '../models/nearby_models.dart';
import '../services/nearby_repository.dart';

class NearbyViewModel extends ChangeNotifier {
  NearbyViewModel({required NearbyRepository repository}) : this._(repository);

  NearbyViewModel._(this._repository);

  final NearbyRepository _repository;
  NearbySnapshot _snapshot = const NearbySnapshot(state: UxState.empty);
  bool _loading = false;
  GeoCoordinate? _manualOrigin;
  final Map<String, StopRoutesState> _routes = <String, StopRoutesState>{};

  NearbySnapshot get snapshot => _snapshot;
  bool get loading => _loading;

  /// Estado de las líneas de una parada (null si aún no se pidió).
  StopRoutesState? routesFor(String stopId) => _routes[stopId];

  /// Pide las líneas de una parada una sola vez; `force` reintenta tras fallar.
  Future<void> loadRoutes(String stopId, {bool force = false}) async {
    final current = _routes[stopId];
    if (current != null) {
      // Listo o en curso: nada que hacer. Fallido: solo si se pide reintentar.
      if (current.phase != StopRoutesPhase.failed || !force) return;
    }
    _routes[stopId] = const StopRoutesState.loading();
    notifyListeners();
    final result = await _repository.routesFor(stopId);
    _routes[stopId] = result;
    notifyListeners();
  }

  void setManualOrigin(GeoCoordinate? origin) {
    _manualOrigin = origin;
    notifyListeners();
  }

  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    _snapshot = const NearbySnapshot(state: UxState.loading);
    notifyListeners();
    _snapshot = await _repository.load(manualOrigin: _manualOrigin);
    _loading = false;
    notifyListeners();
    // La parada más cercana es la que se muestra seleccionada al abrir.
    final first = _snapshot.stops.isEmpty ? null : _snapshot.stops.first;
    if (first != null) unawaited(loadRoutes(first.id));
  }
}
