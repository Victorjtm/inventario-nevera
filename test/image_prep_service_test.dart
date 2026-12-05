import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:inventario_nevera/src/services/image_prep_service.dart';
import 'package:test/test.dart';

/// Imagen de prueba con ruido para que el JPEG pese de verdad.
Uint8List _fotoDePrueba(int ancho, int alto) {
  final imagen = img.Image(width: ancho, height: alto);
  var semilla = 12345;
  for (var y = 0; y < alto; y++) {
    for (var x = 0; x < ancho; x++) {
      semilla = (semilla * 1103515245 + 12345) & 0x7fffffff;
      imagen.setPixelRgb(x, y, semilla & 255, (semilla >> 8) & 255, (x + y) & 255);
    }
  }
  return Uint8List.fromList(img.encodeJpg(imagen, quality: 95));
}

void main() {
  const servicio = ImagePrepService();

  test('reduce 4000x3000 a 1024x768', () {
    final salida = servicio.prepare(_fotoDePrueba(4000, 3000));

    expect(salida.width, 1024);
    expect(salida.height, 768);
  });

  test('la salida pesa 400 KB o menos', () {
    final salida = servicio.prepare(_fotoDePrueba(4000, 3000));

    expect(salida.bytes, lessThanOrEqualTo(ImagePrepService.maxBytes));
  });

  test('no amplía una imagen que ya es pequeña', () {
    final salida = servicio.prepare(_fotoDePrueba(640, 480));

    expect(salida.width, 640);
    expect(salida.height, 480);
  });

  test('la salida está en base64 y es un JPEG', () {
    final salida = servicio.prepare(_fotoDePrueba(800, 600));

    expect(salida.base64, isNotEmpty);
    final decodificada = img.decodeJpg(_decodificarBase64(salida.base64));
    expect(decodificada, isNotNull);
  });

  test('la salida no lleva EXIF', () {
    final original = img.Image(width: 300, height: 200);
    original.exif.imageIfd['Make'] = 'MarcaDePrueba';
    final conExif = Uint8List.fromList(img.encodeJpg(original));

    final salida = servicio.prepare(conExif);
    final decodificada = img.decodeJpg(_decodificarBase64(salida.base64))!;

    expect(decodificada.exif.isEmpty, isTrue);
  });

  test('lanza FormatException si no es una imagen', () {
    expect(
      () => servicio.prepare(Uint8List.fromList([1, 2, 3, 4])),
      throwsA(isA<FormatException>()),
    );
  });
}

Uint8List _decodificarBase64(String texto) =>
    Uint8List.fromList(base64Decode(texto));
