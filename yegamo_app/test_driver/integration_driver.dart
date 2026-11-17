import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Guarda las capturas del dispositivo en el equipo anfitrión para poder
/// revisarlas, y el JSON con hallazgos/textos que reporta la prueba.
Future<void> main() async {
  final out = Directory(
    Platform.environment['YEGAMO_SHOTS_DIR'] ?? 'build/device_shots',
  )..createSync(recursive: true);
  await integrationDriver(
    onScreenshot: (name, bytes, [args]) async {
      File('${out.path}/$name.png').writeAsBytesSync(bytes);
      return true;
    },
    responseDataCallback: (data) async {
      if (data == null) return;
      File('${out.path}/report.json').writeAsStringSync(
        const JsonEncoderIndent().convert(data),
      );
    },
  );
}

class JsonEncoderIndent {
  const JsonEncoderIndent();
  String convert(Object? data) => _enc(data, 0);
  String _enc(Object? v, int d) {
    final pad = '  ' * d;
    if (v is Map) {
      if (v.isEmpty) return '{}';
      return '{\n${v.entries.map((e) => '$pad  "${e.key}": ${_enc(e.value, d + 1)}').join(',\n')}\n$pad}';
    }
    if (v is List) {
      if (v.isEmpty) return '[]';
      return '[\n${v.map((e) => '$pad  ${_enc(e, d + 1)}').join(',\n')}\n$pad]';
    }
    if (v is String) {
      return '"${v.replaceAll('\\', '\\\\').replaceAll('"', '\\"').replaceAll('\n', '\\n')}"';
    }
    return '$v';
  }
}
