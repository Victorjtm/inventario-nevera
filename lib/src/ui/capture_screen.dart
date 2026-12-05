import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../app_services.dart';
import '../models/detected_item.dart';
import '../models/scan_session.dart';
import '../services/vision_client.dart';
import 'review_screen.dart';

const int _maxFotos = 6;
const int _analisisSimultaneos = 3;

enum _Estado { pendiente, analizando, ok, error }

class _FotoEscaneada {
  _FotoEscaneada(this.foto);
  final XFile foto;
  _Estado estado = _Estado.pendiente;
  List<DetectedItem> items = const [];
  String? codigoError;
}

/// Pantalla 1: captura de fotos, elección de ubicación y análisis.
class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final _picker = ImagePicker();
  final List<_FotoEscaneada> _fotos = [];
  String _ubicacion = 'nevera';
  bool _estantesDistintos = false;
  bool _analizando = false;

  Future<void> _hacerFoto() async {
    if (_fotos.length >= _maxFotos) return;
    final foto = await _picker.pickImage(source: ImageSource.camera);
    if (foto == null) return;
    setState(() => _fotos.add(_FotoEscaneada(foto)));
  }

  Future<void> _elegirGaleria() async {
    final restantes = _maxFotos - _fotos.length;
    if (restantes <= 0) return;
    final elegidas = await _picker.pickMultiImage(limit: restantes);
    if (elegidas.isEmpty) return;
    setState(() {
      for (final f in elegidas.take(restantes)) {
        _fotos.add(_FotoEscaneada(f));
      }
    });
  }

  void _quitar(int indice) {
    if (_analizando) return;
    setState(() => _fotos.removeAt(indice));
  }

  Future<void> _analizar() async {
    final pendientes = [
      for (var i = 0; i < _fotos.length; i++)
        if (_fotos[i].estado != _Estado.ok) i,
    ];
    if (pendientes.isEmpty) return;

    setState(() => _analizando = true);
    var siguiente = 0;
    Future<void> trabajador() async {
      while (siguiente < pendientes.length) {
        final indice = pendientes[siguiente++];
        await _analizarFoto(indice);
      }
    }

    // Como mucho 3 fotos a la vez: no saturar la red ni el coste.
    await Future.wait(List.generate(min(_analisisSimultaneos, pendientes.length), (_) => trabajador()));

    if (!mounted) return;
    setState(() => _analizando = false);

    final conExito = _fotos.where((f) => f.estado == _Estado.ok).length;
    final fallidas = _fotos.length - conExito;
    if (conExito == 0) return; // se queda aquí para reintentar

    if (fallidas > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('$fallidas foto(s) no se han podido analizar. Puedes reintentarlas.'),
      ));
    }
    await _irARevision();
  }

  Future<void> _analizarFoto(int indice) async {
    final foto = _fotos[indice];
    setState(() {
      foto.estado = _Estado.analizando;
      foto.codigoError = null;
    });
    try {
      final bytes = await foto.foto.readAsBytes();
      final preparada = widget.services.prep.prepare(bytes);
      final r = await widget.services.vision.analyze(
        base64: preparada.base64,
        location: _ubicacion,
        indice: indice,
        total: _fotos.length,
      );
      foto.items = r.items;
      foto.estado = _Estado.ok;
    } on VisionException catch (e) {
      foto.codigoError = e.codigo;
      foto.estado = _Estado.error;
    } on FormatException {
      foto.codigoError = 'imagen_no_valida';
      foto.estado = _Estado.error;
    } catch (_) {
      foto.codigoError = 'desconocido';
      foto.estado = _Estado.error;
    }
    if (mounted) setState(() {});
  }

  Future<void> _irARevision() async {
    final porFoto = [
      for (var i = 0; i < _fotos.length; i++)
        if (_fotos[i].estado == _Estado.ok) _fotos[i].items else <DetectedItem>[],
    ];
    final unidos = widget.services.reconcile.merge(porFoto, separateShelves: _estantesDistintos);

    final escaneo = ScanSession(
      id: 'scan-${DateTime.now().microsecondsSinceEpoch}',
      createdAt: DateTime.now().toUtc().toIso8601String(),
      location: _ubicacion,
      photoCount: _fotos.length,
      status: 'revision',
      detected: unidos,
    );
    // Se guarda antes de revisar: si se cierra la app, la revisión sigue pendiente.
    await widget.services.db.saveScan(escaneo);
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => ReviewScreen(services: widget.services, scan: escaneo),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final puedeAnalizar = _fotos.isNotEmpty && !_analizando;
    return Scaffold(
      appBar: AppBar(title: const Text('Escanear')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _ubicacion,
            decoration: const InputDecoration(labelText: 'Dónde estás escaneando'),
            items: [
              for (final e in kUbicaciones.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: _analizando ? null : (v) => setState(() => _ubicacion = v ?? 'nevera'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Son estantes distintos'),
            subtitle: const Text('Actívalo si cada foto muestra una parte diferente'),
            value: _estantesDistintos,
            onChanged: _analizando ? null : (v) => setState(() => _estantesDistintos = v),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _analizando || _fotos.length >= _maxFotos ? null : _hacerFoto,
                  icon: const Icon(Icons.photo_camera),
                  label: const Text('Hacer foto'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _analizando || _fotos.length >= _maxFotos ? null : _elegirGaleria,
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Galería'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_fotos.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: Text('Haz hasta 6 fotos de la nevera, el congelador o la despensa.')),
            )
          else
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (var i = 0; i < _fotos.length; i++) _miniatura(i),
              ],
            ),
          const SizedBox(height: 16),
          const Text(
            'Las fotos se envían a un servicio de IA para reconocer los alimentos. '
            'No se guardan en el servidor ni llevan datos de ubicación.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: puedeAnalizar ? _analizar : null,
            child: _analizando
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text('Analizar (${_fotos.length})'),
          ),
        ],
      ),
    );
  }

  Widget _miniatura(int indice) {
    final f = _fotos[indice];
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(File(f.foto.path), fit: BoxFit.cover),
        ),
        Container(
          color: switch (f.estado) {
            _Estado.analizando => Colors.black38,
            _Estado.error => Colors.red.withValues(alpha: 0.45),
            _Estado.ok => Colors.green.withValues(alpha: 0.25),
            _Estado.pendiente => Colors.transparent,
          },
          alignment: Alignment.center,
          child: switch (f.estado) {
            _Estado.analizando => const CircularProgressIndicator(strokeWidth: 2),
            _Estado.ok => const Icon(Icons.check_circle, color: Colors.white),
            _Estado.error => IconButton(
                tooltip: 'Reintentar',
                icon: const Icon(Icons.refresh, color: Colors.white),
                onPressed: _analizando ? null : () => _analizarFoto(indice),
              ),
            _Estado.pendiente => const SizedBox.shrink(),
          },
        ),
        Positioned(
          top: 2,
          right: 2,
          child: InkWell(
            onTap: _analizando ? null : () => _quitar(indice),
            child: const CircleAvatar(radius: 12, child: Icon(Icons.close, size: 14)),
          ),
        ),
        if (f.estado == _Estado.error)
          Positioned(
            bottom: 2,
            left: 2,
            right: 2,
            child: Text(
              mensajeError(f.codigoError ?? ''),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 9),
            ),
          ),
      ],
    );
  }
}
