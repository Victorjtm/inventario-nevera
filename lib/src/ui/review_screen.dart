import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/detected_item.dart';
import '../models/scan_session.dart';

/// Una fila editable de la revisión.
class _Fila {
  _Fila({
    required String nombre,
    required this.categoria,
    required this.stock,
    required this.confianza,
    this.cantidad,
    required this.aceptado,
    this.marca,
    this.detalle,
  }) : nombreCtrl = TextEditingController(text: nombre);

  final TextEditingController nombreCtrl;
  final String? marca;
  final String? detalle;
  String categoria;
  String stock;
  final double confianza;
  int? cantidad;
  bool aceptado;

  bool get dudosa => confianza < 0.5;

  void dispose() => nombreCtrl.dispose();
}

/// Pantalla 2: revisión de lo detectado antes de guardar.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.services, required this.scan});

  final AppServices services;
  final ScanSession scan;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late final List<_Fila> _filas;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    _filas = [
      for (final d in widget.scan.detected)
        _Fila(
          nombre: d.name,
          categoria: d.category,
          stock: d.stock,
          confianza: d.confidence,
          cantidad: d.quantity,
          marca: d.brand,
          detalle: d.detail,
          // Por defecto se marca lo que la IA ve con suficiente seguridad.
          aceptado: d.confidence >= 0.5,
        ),
    ];
  }

  @override
  void dispose() {
    for (final f in _filas) {
      f.dispose();
    }
    super.dispose();
  }

  void _anadirManual() {
    setState(() {
      _filas.add(_Fila(
        nombre: '',
        categoria: 'otros',
        stock: 'medio',
        confianza: 1,
        aceptado: true,
      ));
    });
  }

  void _quitarFila(int i) {
    setState(() {
      _filas[i].dispose();
      _filas.removeAt(i);
    });
  }

  Future<void> _guardar() async {
    final revisados = <DetectedItem>[
      for (final f in _filas)
        if (f.aceptado && f.nombreCtrl.text.trim().isNotEmpty)
          DetectedItem(
            name: f.nombreCtrl.text.trim(),
            category: f.categoria,
            stock: f.stock,
            confidence: f.confianza,
            quantity: f.cantidad,
            brand: f.marca,
            detail: f.detalle,
          ),
    ];

    if (revisados.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No hay productos marcados para guardar.'),
      ));
      return;
    }

    setState(() => _guardando = true);
    try {
      final n = await widget.services.inventory.applyScan(
        widget.scan,
        revisados,
        now: DateTime.now(),
      );
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text('$n productos guardados en tu nevera.'),
      ));
    } catch (_) {
      if (!mounted) return;
      setState(() => _guardando = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No se ha podido guardar. Inténtalo de nuevo.'),
      ));
    }
  }

  Future<void> _descartar() async {
    await widget.services.db.saveScan(widget.scan.withStatus('descartado'));
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final seleccionados = _filas.where((f) => f.aceptado && f.nombreCtrl.text.trim().isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(title: Text('Revisar (${_filas.length})')),
      body: _filas.isEmpty
          ? const Center(child: Text('No se ha reconocido ningún alimento.'))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              itemCount: _filas.length,
              separatorBuilder: (_, _) => const Divider(height: 24),
              itemBuilder: (context, i) => _fila(i),
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                onPressed: _guardando ? null : _anadirManual,
                icon: const Icon(Icons.add),
                label: const Text('Añadir algo que no ha visto'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: _guardando ? null : _descartar,
                      child: const Text('Descartar'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _guardando || seleccionados == 0 ? null : _guardar,
                      child: _guardando
                          ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text('Guardar en mi nevera ($seleccionados)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fila(int i) {
    final f = _filas[i];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Checkbox(
              value: f.aceptado,
              onChanged: _guardando ? null : (v) => setState(() => f.aceptado = v ?? false),
            ),
            Expanded(
              child: TextField(
                controller: f.nombreCtrl,
                enabled: !_guardando,
                decoration: InputDecoration(
                  labelText: 'Producto',
                  hintText: 'Escribe el nombre',
                  helperText: f.dudosa ? '¿Seguro que está? La IA no lo tiene claro.' : null,
                  helperStyle: const TextStyle(color: Colors.orange),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            if (f.marca != null || f.detalle != null)
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 4),
                child: Text(
                  [f.marca, f.detalle].whereType<String>().join(' · '),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            IconButton(
              tooltip: 'Quitar',
              onPressed: _guardando ? null : () => _quitarFila(i),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 12, top: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Menos',
                onPressed: _guardando || (f.cantidad ?? 0) <= 0
                    ? null
                    : () => setState(() => f.cantidad = (f.cantidad ?? 0) - 1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text(f.cantidad == null ? 'Sin contar' : '${f.cantidad}'),
              IconButton(
                tooltip: 'Más',
                onPressed: _guardando || (f.cantidad ?? 0) >= 99
                    ? null
                    : () => setState(() => f.cantidad = (f.cantidad ?? 0) + 1),
                icon: const Icon(Icons.add_circle_outline),
              ),
              const Spacer(),
              for (final e in kNiveles.entries)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: f.stock == e.key,
                    onSelected: _guardando ? null : (_) => setState(() => f.stock = e.key),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
