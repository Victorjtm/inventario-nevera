import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Cámara para fotos rápidas de productos. En tests se sustituye por una falsa.
abstract class CamaraRapida {
  /// Enciende la cámara. Lanza [CameraException] si no hay permiso o no hay cámara.
  Future<void> preparar();
  bool get lista;
  Widget vista();
  Future<File> disparar();
  Future<void> cerrar();
}

class CamaraTrasera implements CamaraRapida {
  CameraController? _control;
  Future<void>? _preparando;

  @override
  bool get lista => _control?.value.isInitialized ?? false;

  @override
  Future<void> preparar() {
    if (lista) return Future.value();
    return _preparando ??= _abrir().whenComplete(() => _preparando = null);
  }

  Future<void> _abrir() async {
    final camaras = await availableCameras();
    if (camaras.isEmpty) throw CameraException('sin_camara', 'Este móvil no tiene cámara');
    final trasera = camaras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => camaras.first,
    );
    // Resolución alta: hay que poder leer la letra de la etiqueta.
    final control = CameraController(trasera, ResolutionPreset.ultraHigh, enableAudio: false);
    try {
      await control.initialize();
      // El flash deja reflejos en los envases.
      await control.setFlashMode(FlashMode.off);
    } catch (_) {
      await control.dispose();
      rethrow;
    }
    _control = control;
  }

  @override
  Widget vista() => CameraPreview(_control!);

  @override
  Future<File> disparar() async => File((await _control!.takePicture()).path);

  @override
  Future<void> cerrar() async {
    // Si se está encendiendo, se espera para no dejarla abierta.
    try {
      await _preparando;
    } catch (_) {}
    final control = _control;
    _control = null;
    await control?.dispose();
  }
}

/// Botones de volumen y pantalla sobre el bloqueo (ver `MainActivity.kt`). En iOS no hay
/// parte nativa: se usan los botones de la pantalla.
class BotonesCompra {
  static const canal = MethodChannel('inventario_nevera/compra');

  Future<void> activar({required VoidCallback alSubir, required VoidCallback alBajar}) async {
    canal.setMethodCallHandler((llamada) async {
      if (llamada.method != 'volumen') return;
      llamada.arguments == 'mas' ? alSubir() : alBajar();
    });
    await _llamar('activar');
  }

  Future<void> desactivar() async {
    canal.setMethodCallHandler(null);
    await _llamar('desactivar');
  }

  Future<void> _llamar(String metodo) async {
    try {
      await canal.invokeMethod<void>(metodo);
    } on MissingPluginException {
      // Plataforma sin parte nativa.
    }
  }
}
