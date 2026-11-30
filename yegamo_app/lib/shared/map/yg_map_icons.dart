import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Iconos del mapa dibujados con el lenguaje visual del prototipo («Bosque
/// claro»). Se rasterizan a 3x porque el mapa nativo los muestra a escala de
/// pantalla; así `icon-size: 1` equivale a puntos lógicos.
abstract final class YgMapIcons {
  static const double _scale = 3;

  static const _moss = Color(0xFF2C3424);
  static const _cypress = Color(0xFF4C583E);
  static const _clay = Color(0xFF9C4F3A);
  static const _go = Color(0xFF2F7D4F);
  static const _white = Color(0xFFFFFFFF);

  /// Parada de bus: baldosa musgo con el frente de un bus.
  static Future<Uint8List> stop() => _draw(const Size(30, 30), (canvas, size) {
    _shadow(canvas, RRect.fromRectAndRadius(const Rect.fromLTWH(2, 3, 26, 26), const Radius.circular(9)));
    final tile = RRect.fromRectAndRadius(const Rect.fromLTWH(1.5, 1.5, 27, 27), const Radius.circular(9));
    canvas.drawRRect(tile, Paint()..color = _cypress);
    canvas.drawRRect(
      tile,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = _white,
    );
    _busFront(canvas, const Offset(15, 15), 15);
  });

  /// Lugar buscado: pin arcilla.
  static Future<Uint8List> place() => _pin(_clay, const Size(30, 40));

  /// Origen: pin verde; destino: pin arcilla con bandera.
  static Future<Uint8List> origin() => _pin(_go, const Size(30, 40));
  static Future<Uint8List> destination() => _pin(_clay, const Size(30, 40), flag: true);

  /// Etiqueta en píldora (`tú`, `T3`, `14`): fondo musgo, texto blanco.
  static Future<Uint8List> pill(String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _white, letterSpacing: .2, fontFamily: 'Inter'),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width + 26;
    return _draw(Size(width, 26), (canvas, size) {
      final body = RRect.fromRectAndRadius(Rect.fromLTWH(1, 1, width - 2, 20), const Radius.circular(10));
      _shadow(canvas, body.shift(const Offset(0, 1.5)));
      canvas.drawRRect(body, Paint()..color = _moss);
      canvas.drawCircle(Offset(11, 11), 2.6, Paint()..color = const Color(0xFF959581));
      painter.paint(canvas, Offset(18, 11 - painter.height / 2));
    });
  }

  /// Bus visto desde arriba (apunta hacia arriba; el mapa lo gira con `bearing`).
  static Future<Uint8List> bus() => _draw(const Size(24, 44), (canvas, size) {
    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(3, 2, 18, 38), const Radius.circular(7));
    _shadow(canvas, body.shift(const Offset(0, 2)));
    canvas.drawRRect(body, Paint()..color = _moss);
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = _white,
    );
    final window = Paint()..color = _white.withValues(alpha: .92);
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 2; col++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(6.5 + col * 6, 10 + row * 6.2, 4.6, 4.2), const Radius.circular(1.2)),
          window,
        );
      }
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(6, 4.5, 12, 3.6), const Radius.circular(1.6)),
      Paint()..color = _white,
    );
  });

  static void _busFront(Canvas canvas, Offset c, double size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..color = _white;
    final w = size * .62;
    final h = size * .7;
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c.translate(0, -.6), width: w, height: h),
      Radius.circular(size * .16),
    );
    canvas.drawRRect(body, stroke);
    canvas.drawLine(Offset(c.dx - w / 2, c.dy - 1.6), Offset(c.dx + w / 2, c.dy - 1.6), stroke);
    canvas.drawCircle(Offset(c.dx - w * .26, c.dy + h * .22), 1.1, Paint()..color = _white);
    canvas.drawCircle(Offset(c.dx + w * .26, c.dy + h * .22), 1.1, Paint()..color = _white);
    canvas.drawLine(Offset(c.dx - w * .28, c.dy + h / 2 + 1.4), Offset(c.dx - w * .28, c.dy + h / 2 + 3), stroke);
    canvas.drawLine(Offset(c.dx + w * .28, c.dy + h / 2 + 1.4), Offset(c.dx + w * .28, c.dy + h / 2 + 3), stroke);
  }

  static Future<Uint8List> _pin(Color color, Size size, {bool flag = false}) => _draw(size, (canvas, s) {
    final path = Path()
      ..moveTo(15, 38)
      ..cubicTo(15, 38, 4, 26, 4, 14.5)
      ..arcToPoint(const Offset(26, 14.5), radius: const Radius.circular(11), clockwise: true)
      ..cubicTo(26, 26, 15, 38, 15, 38)
      ..close();
    canvas.drawShadow(path, const Color(0x55000000), 3, true);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = _white,
    );
    if (flag) {
      final pole = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..color = _white;
      canvas.drawLine(const Offset(11.5, 20), const Offset(11.5, 9), pole);
      canvas.drawPath(
        Path()
          ..moveTo(11.5, 9)
          ..lineTo(19.5, 11.5)
          ..lineTo(11.5, 14)
          ..close(),
        Paint()..color = _white,
      );
    } else {
      canvas.drawCircle(const Offset(15, 14.5), 4.2, Paint()..color = _white);
    }
  });

  static void _shadow(Canvas canvas, RRect shape) {
    canvas.drawRRect(
      shape,
      Paint()
        ..color = const Color(0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
    );
  }

  static Future<Uint8List> _draw(Size logical, void Function(Canvas, Size) paint) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_scale);
    paint(canvas, logical);
    final image = await recorder.endRecording().toImage(
      (logical.width * _scale).ceil(),
      (logical.height * _scale).ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return bytes!.buffer.asUint8List();
  }
}
