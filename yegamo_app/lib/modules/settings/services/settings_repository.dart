import 'dart:convert';

import '../../../env/config/app_config.dart';
import '../../../shared/location/location_service.dart';
import '../../../shared/services/api_client.dart';
import '../../../shared/session/session_service.dart';
import '../../../shared/storage/local_storage.dart';
import '../../planner/models/travel_preferences.dart';
import '../models/settings_models.dart';

class SettingsRepository {
  SettingsRepository(this._storage, this._apiClient, this._session, this._config)
    : _consent = LocationConsentStore(_storage),
      _privacy = PrivacyDataRepository(_storage),
      _preferences = TravelPreferencesStore(_storage);

  final LocalStorage _storage;
  final ApiClient _apiClient;
  final SessionManager _session;
  final AppConfig _config;
  final LocationConsentStore _consent;
  final PrivacyDataRepository _privacy;
  final TravelPreferencesStore _preferences;

  Future<SettingsState> load() async => SettingsState(
    locationConsent: await _consent.read(),
    reduceMotion: _config.reduceMotion,
    demoCatalogEnabled: _config.demoDataEnabled && !_config.isProduction,
    preferences: await _preferences.read(),
  );

  /// Guarda las preferencias en el dispositivo y, con sesión, las sincroniza.
  /// Si la sincronización falla, el valor local se conserva y se avisa.
  Future<SettingsState> savePreferences(TravelPreferences value) async {
    await _preferences.write(value);
    final state = await load();
    if (!_session.isAuthenticated) return state;
    final response = await _apiClient.patch<Object?>(
      'me/preferences',
      body: <String, Object?>{
        ...value.toApiJson(),
        'locationConsent': await _consent.read(),
      },
    );
    return response.isSuccess
        ? state
        : state.copyWith(
            message:
                'Guardamos tus preferencias en este dispositivo; no pudimos sincronizarlas con tu cuenta.',
          );
  }

  Future<SettingsState> setLocationConsent(bool value) async {
    await _consent.set(value);
    return load();
  }

  /// Invitado: exporta el contenido local. Con sesión además solicita al API la
  /// exportación de la cuenta (`POST /v1/me/data-export`, respuesta 202).
  Future<SettingsState> exportLocalData() async {
    String? accountMessage;
    if (_session.isAuthenticated) {
      final response = await _apiClient.post<Object?>(
        'me/data-export',
        idempotencyKey: 'privacy-export-${DateTime.now().toUtc().toIso8601String().substring(0, 10)}',
      );
      accountMessage = response.isSuccess
          ? 'Solicitamos la exportación de tu cuenta.'
          : response.error?.message ?? 'No fue posible solicitar la exportación de la cuenta.';
    }
    final data = await _privacy.exportLocalData();
    await _storage.write(
      YeGamoStorageKeys.privacyExportedAt,
      DateTime.now().toUtc().toIso8601String(),
    );
    final state = (await load()).copyWithExport(jsonEncode(data));
    return accountMessage == null ? state : state.withMessage(accountMessage);
  }

  Future<SettingsState> deleteData() async {
    if (_session.isAuthenticated) {
      final response = await _apiClient.delete<Object?>(
        'me',
        // Una clave fija repetiría la respuesta de un borrado anterior.
        idempotencyKey:
            'privacy-delete-account-${DateTime.now().toUtc().millisecondsSinceEpoch}',
      );
      if (!response.isSuccess) {
        return (await load()).withMessage(
          response.error?.message ?? 'No fue posible solicitar la eliminación.',
        );
      }
    }
    await _privacy.deleteLocalData();
    await _session.signOut();
    return load();
  }

  Future<void> signOut() => _session.signOut();
}

extension on SettingsState {
  SettingsState copyWithExport(String value) => copyWith(lastExport: value);

  SettingsState withMessage(String value) => copyWith(message: value);
}
