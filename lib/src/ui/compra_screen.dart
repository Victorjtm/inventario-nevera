import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart' show CameraException;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/camara_rapida.dart';
import '../services/compra_foto_store.dart';

enum _Modo { datos, camara, foto }

/// Modo compra: una foto rápida por producto con los botones de volumen.
///
/// Subir volumen abre la cámara (o la cierra sin hacer foto) y bajar volumen dispara.
/// Tras la foto vuelve sola a los datos. Salir con «atrás» deja la compra abierta.
class CompraScreen extends StatefulWidget {
  const CompraScreen({super.key, required this.almacen, this.camara, this.ahora = DateTime.now});

  final CompraFotoStore almacen;
  final CamaraRapida? camara;
  final DateTime Function() ahora;

  /// Una compra sin terminar de hace más tiempo se da por acabada y se empieza otra.
  static const caducidad = Duration(hours: 12);

  /// La cámara queda encendida este tiempo tras usarla: la siguiente foto sale al momento.
  static const camaraEncendida = Duration(seconds: 60);

  @override
  State<CompraScreen> createState() => _CompraScreenState();
}

class _CompraScreenState extends State<CompraScreen> with WidgetsBindingObserver {
  late final CamaraRapida _camara = widget.camara ?? CamaraTrasera();
  final _botones = BotonesCompra();
  late final Timer _segundero;
  Timer? _apagado;
  CompraFotos? _compra;
  _Modo _modo = _Modo.datos;
  bool _disparando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _segundero = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _modo == _Modo.datos) setState(() {});
    });
    _empezar();
  }

  Future<void> _empezar() async {
    try {
      var compra = await widget.almacen.abierta();
      if (compra != null && widget.ahora().difference(compra.inicio) > CompraScreen.caducidad) {
        final fin = compra.fotos.isEmpty ? compra.inicio : await compra.fotos.last.lastModified();
        await widget.almacen.terminar(compra.id, fin);
        compra = null;
      }
      compra ??= await widget.almacen.iniciar(widget.ahora());
      if (!mounted) return;
      setState(() => _compra = compra);
      await _botones.activar(alSubir: _subir, alBajar: _bajar);
      // Ya desde aquí: así el permiso se pide al empezar y no ante el primer producto.
      await _prepararCamara();
    } on FileSystemException {
      if (mounted) setState(() => _error = 'No se puede guardar en el móvil. Comprueba si queda espacio.');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _segundero.cancel();
    _apagado?.cancel();
    unawaited(_botones.desactivar());
    unawaited(_camara.cerrar());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` no: también llega con el aviso del permiso de la cámara delante.
    if (state == AppLifecycleState.paused) {
      _apagado?.cancel();
      unawaited(_camara.cerrar());
      if (_modo == _Modo.camara) setState(() => _modo = _Modo.datos);
    }
  }

  Future<void> _prepararCamara() async {
    try {
      await _camara.preparar();
      if (!mounted) return;
      setState(() => _error = null);
      _programarApagado();
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() {
        _modo = _Modo.datos;
        _error = e.code.startsWith('CameraAccess')
            ? 'Falta el permiso de la cámara. Actívalo en los ajustes del móvil, en los permisos de esta app.'
            : 'La cámara no se ha podido abrir. Vuelve a intentarlo.';
      });
    }
  }

  void _programarApagado() {
    _apagado?.cancel();
    _apagado = Timer(CompraScreen.camaraEncendida, () {
      if (_modo != _Modo.camara) unawaited(_camara.cerrar());
    });
  }

  void _subir() {
    if (!mounted || _compra == null || _disparando) return;
    if (_modo == _Modo.camara) {
      _volver();
    } else {
      _apagado?.cancel();
      setState(() {
        _modo = _Modo.camara;
        _error = null;
      });
      unawaited(_prepararCamara());
    }
  }

  void _volver() {
    setState(() => _modo = _Modo.datos);
    _programarApagado();
  }

  Future<void> _bajar() async {
    final compra = _compra;
    if (!mounted || compra == null || _modo != _Modo.camara || !_camara.lista || _disparando) return;
    setState(() => _disparando = true);
    try {
      final hecha = await _camara.disparar();
      final actual = await widget.almacen.anadir(compra.id, hecha);
      unawaited(HapticFeedback.mediumImpact());
      if (!mounted) return;
      _compra = actual;
      _error = null;
    } on Exception {
      if (!mounted) return;
      _error = 'La foto no se ha guardado. Repítela.';
    }
    _disparando = false;
    _volver();
  }

  Future<void> _borrarUltima() async {
    final compra = _compra!;
    if (!await _confirmar('¿Borrar esta foto?', 'No se puede recuperar.', 'Borrar')) return;
    await widget.almacen.borrarFoto(compra.fotos.last);
    // El nombre se reutiliza: sin esto se vería la foto borrada en lugar de la nueva.
    imageCache.clear();
    final actual = await widget.almacen.leer(compra.id);
    if (!mounted) return;
    setState(() {
      _compra = actual ?? compra;
      _modo = _Modo.datos;
    });
  }

  Future<void> _terminar() async {
    final n = _compra!.fotos.length;
    final texto = n == 0 ? 'No has hecho ninguna foto, así que no se guardará nada.' : 'Se guardan ${_fotos(n)}.';
    if (!await _confirmar('¿Terminar la compra?', texto, 'Terminar')) return;
    await widget.almacen.terminar(_compra!.id, widget.ahora());
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _confirmar(String titulo, String texto, String accion) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(titulo),
          content: Text(texto),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(accion)),
          ],
        ),
      ) ??
      false;

  static String _fotos(int n) => n == 1 ? '1 foto' : '$n fotos';

  static String _dos(int n) => '$n'.padLeft(2, '0');

  static String _hora(DateTime d) => '${_dos(d.hour)}:${_dos(d.minute)}';

  static String _duracion(Duration d) {
    final s = d.isNegative ? 0 : d.inSeconds;
    return '${s ~/ 3600}:${_dos(s ~/ 60 % 60)}:${_dos(s % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0D9488), brightness: Brightness.dark),
      ),
      child: PopScope(
        canPop: _modo == _Modo.datos,
        onPopInvokedWithResult: (salio, _) {
          if (!salio && !_disparando) _volver();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: switch (_modo) {
              _Modo.datos => _datos(),
              _Modo.camara => _vistaCamara(),
              _Modo.foto => _ultimaFoto(),
            },
          ),
        ),
      ),
    );
  }

  Widget _datos() {
    final compra = _compra;
    if (compra == null) {
      return Center(child: _error == null ? const CircularProgressIndicator() : _aviso());
    }
    final ahora = widget.ahora();
    final n = compra.fotos.length;
    return LayoutBuilder(
      builder: (context, hueco) => SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: hueco.maxHeight - 48),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                children: [
                  Text(_hora(ahora), style: const TextStyle(fontSize: 72, fontWeight: FontWeight.w300)),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      _dato('Inicio', _hora(compra.inicio)),
                      _dato('Tiempo', _duracion(ahora.difference(compra.inicio))),
                      _dato('Fotos', '$n'),
                    ],
                  ),
                  const SizedBox(height: 24),
                  if (n > 0)
                    Semantics(
                      button: true,
                      label: 'Ver la última foto',
                      child: GestureDetector(
                        key: const Key('ultima_foto'),
                        onTap: () => setState(() => _modo = _Modo.foto),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.file(
                            compra.fotos.last,
                            width: 150,
                            height: 150,
                            fit: BoxFit.cover,
                            cacheWidth: 450,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                    ),
                  if (_error != null) _aviso(),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Text(
                      'Volumen +  abre la cámara\nVolumen −  hace la foto',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, height: 1.5),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _subir,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      icon: const Icon(Icons.photo_camera),
                      label: const Text('Foto de un producto'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _terminar, child: const Text('Terminar la compra')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _aviso() => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
      );

  Widget _dato(String nombre, String valor) => Expanded(
        child: Column(
          children: [
            Text(nombre, style: const TextStyle(color: Colors.white70)),
            FittedBox(child: Text(valor, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600))),
          ],
        ),
      );

  Widget _vistaCamara() => Stack(
        fit: StackFit.expand,
        children: [
          Center(child: _camara.lista ? _camara.vista() : const CircularProgressIndicator()),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _disparando
                  ? const Chip(label: Text('No muevas el móvil…'))
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'Volver sin foto',
                          onPressed: _volver,
                          icon: const Icon(Icons.close),
                        ),
                        IconButton.filled(
                          tooltip: 'Hacer la foto',
                          iconSize: 48,
                          onPressed: _camara.lista ? _bajar : null,
                          icon: const Icon(Icons.camera),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
            ),
          ),
        ],
      );

  Widget _ultimaFoto() => Column(
        children: [
          Expanded(
            child: InteractiveViewer(maxScale: 6, child: Center(child: Image.file(_compra!.fotos.last))),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton.icon(
                onPressed: _borrarUltima,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Borrar'),
              ),
              TextButton.icon(onPressed: _volver, icon: const Icon(Icons.check), label: const Text('Está bien')),
            ],
          ),
        ],
      );
}
