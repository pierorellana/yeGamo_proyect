import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yegamo_app/shared/design_system/yg_motion.dart';
import 'package:yegamo_app/shared/design_system/yg_sheet.dart';
import 'package:yegamo_app/shared/widgets/yg_page.dart';

void main() {
  testWidgets(
    'el panel se mantiene dentro del viewport cuando aparece el teclado',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 360);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: YgMotionScope(
            reduceMotion: true,
            child: Scaffold(
              resizeToAvoidBottomInset: false,
              body: Stack(
                children: [
                  YgSheet(
                    config: YgSheetConfig.planner,
                    initial: YgSnap.max,
                    body: (context, snap) => const SingleChildScrollView(
                      child: Text('Contenido del planificador'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Contenido del planificador'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Contenido del planificador')).dy,
        greaterThanOrEqualTo(0),
      );
    },
  );

  testWidgets(
    'con teclado la hoja queda bajo la zona segura superior y sobre el teclado',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      tester.view.resetViewPadding();
        tester.view.resetViewPadding();
        tester.view.resetViewInsets();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: YgMotionScope(
            reduceMotion: true,
            child: Scaffold(
              resizeToAvoidBottomInset: false,
              body: Stack(
                children: [
                  YgSheet(
                    config: YgSheetConfig.home,
                    initial: YgSnap.max,
                    body: (context, snap) => const SingleChildScrollView(
                      child: Text('Contenido'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sheet = tester.getRect(find.byType(YgSheet));
      // Nunca invade la isla dinámica / barra superior (59 + 72 reservados).
      expect(sheet.top, greaterThanOrEqualTo(59 + 72 - 1));
      // Se apoya sobre el teclado sin el hueco de 96 de la barra de pestañas.
      expect(sheet.bottom, lessThanOrEqualTo(844 - 336));
      expect(sheet.bottom, greaterThanOrEqualTo(844 - 336 - 12));
    },
  );

  testWidgets('el modal aplica el teclado una sola vez y no pasa del borde superior', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      tester.view.resetViewInsets();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: YgMotionScope(
          reduceMotion: true,
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showYgModalSheet<void>(
                  context,
                  builder: (_) => const YgSheetBody(
                    title: 'Editar',
                    children: [TextField(key: ValueKey('campo'))],
                  ),
                ),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    final field = tester.getRect(find.byKey(const ValueKey('campo')));
    // El campo queda visible por encima del teclado (844 - 336 = 508).
    expect(field.bottom, lessThanOrEqualTo(844 - 336));
    expect(tester.takeException(), isNull);
  });
}
