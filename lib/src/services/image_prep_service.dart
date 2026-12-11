import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Foto lista para enviar a la IA.
class PreparedImage {
  const PreparedImage({
    required this.base64,
    required this.width,
    required this.height,
    required this.bytes,
  });

  final String base64;
  final int width;
  final int height;
  final int bytes;
}

/// Reduce la foto antes de subirla: lado mayor de 1024 px, JPEG, sin EXIF.
///
/// Sin EXIF se quitan el GPS y la fecha de la foto. Si el JPEG pasa de 400 KB,
/// se vuelve a codificar con calidad más baja.
class ImagePrepService {
  const ImagePrepService({
    this.lado = maxSide,
    this.pesoMaximo = maxBytes,
    this.calidad = qualityPrimary,
    this.calidadReserva = qualityFallback,
  });

  /// Para tickets: la letra es pequeña, así que se envía más grande que una foto de nevera
  /// (lado mayor de 1600 px, hasta 700 KB). Un ticket largo va en varias fotos (hasta 6).
  const ImagePrepService.ticket()
      : lado = 1600,
        pesoMaximo = 700 * 1024,
        calidad = 80,
        calidadReserva = 60;

  static const int maxSide = 1024;
  static const int maxBytes = 400 * 1024;
  static const int qualityPrimary = 70;
  static const int qualityFallback = 55;

  final int lado;
  final int pesoMaximo;
  final int calidad;
  final int calidadReserva;

  /// Lanza [FormatException] si los bytes no son una imagen válida.
  PreparedImage prepare(Uint8List original) {
    final decodificada = img.decodeImage(original);
    if (decodificada == null) {
      throw const FormatException('La imagen no se puede leer');
    }

    // Aplica la orientación de la cámara y descarta el EXIF.
    final girada = img.bakeOrientation(decodificada);
    girada.exif = img.ExifData();

    final reducida = _reducir(girada);

    var salida = img.encodeJpg(reducida, quality: calidad);
    if (salida.length > pesoMaximo) {
      salida = img.encodeJpg(reducida, quality: calidadReserva);
    }

    return PreparedImage(
      base64: base64Encode(salida),
      width: reducida.width,
      height: reducida.height,
      bytes: salida.length,
    );
  }

  /// Nunca amplía: si el lado mayor ya cabe, la imagen sigue igual.
  img.Image _reducir(img.Image origen) {
    final mayor = origen.width > origen.height ? origen.width : origen.height;
    if (mayor <= lado) return origen;

    final escala = lado / mayor;
    final ancho = (origen.width * escala).round();
    final alto = (origen.height * escala).round();
    return img.copyResize(
      origen,
      width: ancho,
      height: alto,
      interpolation: img.Interpolation.average,
    );
  }
}
