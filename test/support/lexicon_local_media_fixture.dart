import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

Future<File> localMediaPng(String root) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xff13578a), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(12, 10);
  try {
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return File(
      p.join(root, 'sample.png'),
    ).writeAsBytes(png.buffer.asUint8List());
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<File> localMediaWave(String root) async {
  const rate = 16000, samples = rate * 3, bytes = samples * 2;
  final wave = Uint8List(44 + bytes);
  final header = ByteData.sublistView(wave);
  wave
    ..setRange(0, 4, ascii.encode('RIFF'))
    ..setRange(8, 16, ascii.encode('WAVEfmt '))
    ..setRange(36, 40, ascii.encode('data'));
  header
    ..setUint32(4, 36 + bytes, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, bytes, Endian.little);
  for (var i = 0; i < samples; i++) {
    header.setInt16(
      44 + i * 2,
      (3000 * sin(2 * pi * 440 * i / rate)).round(),
      Endian.little,
    );
  }
  return File(p.join(root, 'sample.wav')).writeAsBytes(wave);
}
