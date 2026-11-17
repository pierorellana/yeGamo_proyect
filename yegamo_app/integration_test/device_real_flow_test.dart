// Recorrido REAL en dispositivo: API por túnel, ubicación real, mapa real.
// No usa dobles. No falla ante el primer problema: registra hallazgos y
// capturas para revisar la app completa.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yegamo_app/env/config/app_config.dart';
import 'package:yegamo_app/main.dart';
import 'package:yegamo_app/shared/navigation/app_routes.dart';
import 'package:yegamo_app/shared/storage/local_storage.dart';

final findings = <String>[];
final screens = <String, List<String>>{};
late IntegrationTestWidgetsFlutterBinding binding;

void main() {
  binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('recorrido real en dispositivo', (tester) async {
    final originalOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      findings.add('FLUTTER_ERROR: ${details.exceptionAsString()}');
      // ignore: avoid_print
      print('FLUTTER_ERROR: ${details.exceptionAsString()}');
    };
    addTearDown(() => FlutterError.onError = originalOnError);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final storage = SharedLocalStorage(preferences: prefs);

    Future<void> wait(WidgetTester t, double seconds) async {
      final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
      while (DateTime.now().isBefore(end)) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    const keyShots = {'04_inicio','06_busqueda_resultados','07b_cercanos_15s_despues','09b_planificador_lleno','10_alternativas','11_salida','12_aviso_salida','14_viaje_activo','15_viaje_ubicacion','18_inicio_tras_viaje','19_tab_Avisos','20_ajustes'};

    Future<void> snap(String name) async {
      await wait(tester, 0.6);
      final texts = <String>[];
      for (final w in tester.widgetList<Text>(find.byType(Text))) {
        final s = w.data ?? w.textSpan?.toPlainText();
        if (s != null && s.trim().isNotEmpty) texts.add(s.trim());
      }
      screens[name] = texts;
      // ignore: avoid_print
      print('SCREEN[$name]: ${texts.join(' | ')}');
      if (!keyShots.contains(name)) return;
      try {
        await binding.takeScreenshot(name);
      } catch (e) {
        findings.add('SCREENSHOT_FAILED[$name]: $e');
      }
    }

    Future<bool> tapKey(String key, {String? why}) async {
      final f = find.byKey(ValueKey(key));
      if (f.evaluate().isEmpty) {
        findings.add('MISSING_WIDGET: $key ${why ?? ''}');
        // ignore: avoid_print
        print('MISSING_WIDGET: $key');
        return false;
      }
      await tester.ensureVisible(f.first);
      await tester.tap(f.first, warnIfMissed: false);
      await wait(tester, 0.8);
      return true;
    }

    Future<void> enter(String key, String text) async {
      final f = find.byKey(ValueKey(key));
      if (f.evaluate().isEmpty) {
        findings.add('MISSING_WIDGET: $key');
        return;
      }
      await tester.enterText(f.first, text);
      await wait(tester, 0.4);
    }

    bool hasText(String t) => find.textContaining(t).evaluate().isNotEmpty;

    await tester.pumpWidget(
      YeGamoApp(
        config: AppConfig.fromEnvironment(),
        localStorage: storage,
      ),
    );
    await wait(tester, 4);
    await snap('01_arranque');

    // Onboarding.
    for (var i = 0; i < 3; i++) {
      if (!await tapKey('onboarding_next')) break;
    }
    await snap('02_permiso_ubicacion');

    // Permiso real: si el diálogo de iOS aparece, el usuario ya lo resolvió
    // antes (la app se instaló previamente); aquí solo se registra el resultado.
    await tapKey('permission_allow');
    // Si iOS muestra el diálogo, la persona debe pulsar "Permitir al usar la
    // app" en el teléfono: la prueba espera hasta 120 s a que se resuelva.
    var waited = 0;
    while (find.byKey(const ValueKey('permission_allow')).evaluate().isNotEmpty &&
        waited < 120) {
      await wait(tester, 2);
      waited += 2;
    }
    if (waited >= 120) {
      findings.add('PERMISO_UBICACION_SIN_RESOLVER: la pantalla de permiso siguió en "Solicitando…" tras 120 s');
    } else if (waited > 6) {
      findings.add('INFO: el permiso de ubicación tardó ${waited}s en resolverse (diálogo del sistema)');
    }
    await snap('03_tras_permitir');
    if (find.byKey(const ValueKey('permission_manual')).evaluate().isNotEmpty) {
      await tapKey('permission_manual');
      await wait(tester, 2);
    }
    await snap('04_inicio');

    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);

    // Búsqueda real (Nominatim vía API).
    nav.pushNamed(AppRoutes.search);
    await wait(tester, 1.5);
    await snap('05_busqueda_vacia');
    await enter('search_query', 'Malecon 2000 Guayaquil');
    await tapKey('search_submit');
    await wait(tester, 6);
    await snap('06_busqueda_resultados');
    nav.pop();
    await wait(tester, 1);

    // Cercanos.
    nav.pushNamed(AppRoutes.nearby);
    await wait(tester, 5);
    await snap('07_cercanos');
    await wait(tester, 15);
    await snap('07b_cercanos_15s_despues');
    nav.pop();
    await wait(tester, 1);

    // Planificador con coordenadas de Guayaquil.
    nav.pushNamed(AppRoutes.planner);
    await wait(tester, 2);
    await snap('08_planificador_vacio');
    // Flujo real por búsqueda (independiente del GPS): origen y destino.
    Future<void> pickPlace(String fieldKey, String query, String shot) async {
      final field = find.byKey(ValueKey(fieldKey));
      await tester.ensureVisible(field.first);
      await tester.tap(field.first, warnIfMissed: false);
      await wait(tester, 0.4);
      await tester.enterText(field.first, query);
      await wait(tester, 0.4);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await wait(tester, 6);
      await snap(shot);
      final place = find.byWidgetPredicate(
        (w) => w.key is ValueKey && (w.key! as ValueKey).value.toString().startsWith('planner_place_'),
      );
      if (place.evaluate().isEmpty) {
        findings.add('PLANNER_SIN_SUGERENCIAS[$fieldKey]: la búsqueda "$query" no devolvió filas seleccionables');
      } else {
        await tester.tap(place.first, warnIfMissed: false);
        await wait(tester, 1);
      }
    }

    await pickPlace('planner_origin', 'Parque Centenario Guayaquil', '08b_origen_sugerencias');
    await pickPlace('planner_destination', 'Malecon 2000 Guayaquil', '09_destino_sugerencias');
    await snap('09b_planificador_lleno');
    await tapKey('planner_calculate');
    await wait(tester, 10);
    await snap('10_alternativas');

    if (await tapKey('alternatives_continue')) {
      await wait(tester, 2);
      await snap('11_salida');
      // Aviso de salida (invitado: debe explicar que requiere cuenta).
      if (await tapKey('departure_alert')) {
        await wait(tester, 2);
        await snap('12_aviso_salida');
      }
      if (await tapKey('departure_steps')) {
        await snap('13_pasos');
        if (await tapKey('journey_start')) {
          await wait(tester, 4);
          await snap('14_viaje_activo');
          if (await tapKey('journey_update_location')) {
            await wait(tester, 4);
            await snap('15_viaje_ubicacion');
          }
          if (await tapKey('journey_next_step')) {
            await snap('16_viaje_siguiente');
          }
          if (await tapKey('journey_open_get_off')) {
            await snap('17_aviso_bajada');
            nav.pop();
            await wait(tester, 1);
          }
        }
      }
    }

    // Volver a inicio y revisar pestañas.
    nav.popUntil((r) => r.isFirst);
    await wait(tester, 2);
    await snap('18_inicio_tras_viaje');
    for (final tab in ['Guardados', 'Rutinas', 'Avisos']) {
      final f = find.text(tab);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.last, warnIfMissed: false);
        await wait(tester, 3);
        await snap('19_tab_$tab');
      } else {
        findings.add('MISSING_TAB: $tab');
      }
    }
    nav.pushNamed(AppRoutes.settings);
    await wait(tester, 2);
    await snap('20_ajustes');

    // Heurísticas de honestidad: nada de datos simulados ni "EN VIVO".
    for (final entry in screens.entries) {
      for (final t in entry.value) {
        if (t.contains('EN VIVO') || t.toUpperCase().contains('MOCK')) {
          findings.add('DATO_SIMULADO_O_ENVIVO[${entry.key}]: $t');
        }
      }
    }
    if (hasText('Exception') || hasText('type \'')) {
      findings.add('EXCEPCION_VISIBLE_EN_PANTALLA');
    }

    binding.reportData = <String, dynamic>{
      ...?binding.reportData,
      'findings': findings,
      'screens': screens,
    };
    // ignore: avoid_print
    print('FINDINGS_COUNT=${findings.length}');
  });
}
