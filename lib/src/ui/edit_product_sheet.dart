import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/inventory_item.dart';
import '../models/ticket.dart';
import '../services/product_photo_store.dart';
import '../utils/format_money.dart';
import 'product_photo.dart';

const _unidades = ['ud', 'paquete', 'botella', 'bote', 'g', 'ml'];

/// Valor que devuelve la hoja cuando el usuario elige eliminar el producto.
const eliminarProducto = #eliminar;

/// Hoja para editar un producto a mano. Al guardar devuelve el producto editado.
class EditProductSheet extends StatefulWidget {
  const EditProductSheet({super.key, required this.item, this.compras = const [], this.fotos, this.decideFoto = false});

  final InventoryItem item;

  /// Historial de compras del producto (de los tickets), lo más reciente primero.
  final List<Purchase> compras;

  final ProductPhotoStore? fotos;

  /// Con la casa en marcha, quien la creó decide si la foto la ve todo el mundo.
  final bool decideFoto;

  @override
  State<EditProductSheet> createState() => _EditProductSheetState();
}

class _EditProductSheetState extends State<EditProductSheet> {
  late final TextEditingController _nombre =
      TextEditingController(text: widget.item.displayName);
  late final TextEditingController _marca =
      TextEditingController(text: widget.item.brand ?? '');
  late final TextEditingController _detalle =
      TextEditingController(text: widget.item.detail ?? '');
  late final TextEditingController _formato =
      TextEditingController(text: widget.item.format ?? '');
  late bool _conFoto = widget.item.photo != null;
  late bool _fotoPrivada = widget.item.photoPrivate;
  late int? _cantidad = widget.item.quantity;
  late String? _unidad = widget.item.unit;
  late String _stock = widget.item.stock;
  late bool _imprescindible = widget.item.isStaple;
  late String _categoria = kCategorias.containsKey(widget.item.category) ? widget.item.category : 'otros';
  late String _ubicacion = kUbicaciones.containsKey(widget.item.location) ? widget.item.location : 'nevera';

  @override
  void dispose() {
    _nombre.dispose();
    _marca.dispose();
    _detalle.dispose();
    _formato.dispose();
    super.dispose();
  }

  void _guardar() {
    final nombre = _nombre.text.trim();
    if (nombre.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text('El producto necesita un nombre.'),
      ));
      return;
    }
    final marca = _marca.text.trim();
    final detalle = _detalle.text.trim();
    final formato = _formato.text.trim();
    final editado = widget.item.copyWith(
      displayName: nombre,
      category: _categoria,
      location: _ubicacion,
      brand: marca,
      clearBrand: marca.isEmpty,
      detail: detalle,
      clearDetail: detalle.isEmpty,
      quantity: _cantidad,
      clearQuantity: _cantidad == null,
      unit: _unidad,
      clearUnit: _unidad == null,
      stock: _stock,
      isStaple: _imprescindible,
      updatedAt: DateTime.now().toUtc().toIso8601String(),
      manualEdit: true,
      format: formato,
      clearFormat: formato.isEmpty,
      clearPhoto: !_conFoto,
      photoPrivate: _fotoPrivada,
    );
    Navigator.of(context).pop(editado);
  }

  /// Pide confirmación. Si el usuario acepta, la hoja se cierra devolviendo [eliminarProducto].
  Future<void> _confirmarEliminar() async {
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Eliminar de la nevera?'),
        content: Text('«${widget.item.displayName}» se quitará de tu nevera. No se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (si == true && mounted) Navigator.of(context).pop(eliminarProducto);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Editar producto', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              if (_conFoto && widget.fotos != null)
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => verFoto(context, widget.fotos!.file(widget.item.photo!)),
                      child: ProductPhoto(item: widget.item, almacen: widget.fotos, lado: 120),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: TextButton(
                        onPressed: () => setState(() => _conFoto = false),
                        child: const Text('Quitar la foto'),
                      ),
                    ),
                  ],
                ),
              if (_conFoto && widget.fotos != null && widget.decideFoto)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Que la vean todos los móviles'),
                  subtitle: const Text('Desactívalo si en la foto sale algún precio.'),
                  value: !_fotoPrivada,
                  onChanged: (v) => setState(() => _fotoPrivada = !v),
                ),
              TextField(
                controller: _nombre,
                decoration: const InputDecoration(labelText: 'Nombre'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _marca,
                decoration: const InputDecoration(labelText: 'Marca (opcional)'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _detalle,
                decoration: const InputDecoration(labelText: 'Descripción (opcional)', hintText: 'tacos para guisar'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _formato,
                decoration: const InputDecoration(labelText: 'Contenido del envase (opcional)', hintText: '1 L, 500 g'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _categoria,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Familia'),
                      items: [
                        for (final e in kCategorias.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => setState(() => _categoria = v ?? _categoria),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _ubicacion,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Dónde está'),
                      items: [
                        for (final e in kUbicaciones.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => setState(() => _ubicacion = v ?? _ubicacion),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Menos',
                    onPressed: (_cantidad ?? 0) <= 0
                        ? null
                        : () => setState(() => _cantidad = (_cantidad ?? 0) - 1),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                  SizedBox(
                    width: 56,
                    child: Text(
                      _cantidad == null ? 'Sin contar' : '$_cantidad',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Más',
                    onPressed: (_cantidad ?? 0) >= 99
                        ? null
                        : () => setState(() => _cantidad = (_cantidad ?? 0) + 1),
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: _unidad,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Unidad'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Sin unidad')),
                        for (final u in _unidades) DropdownMenuItem<String?>(value: u, child: Text(u)),
                      ],
                      onChanged: (v) => setState(() => _unidad = v),
                    ),
                  ),
                ],
              ),
              TextButton(
                onPressed: () => setState(() => _cantidad = null),
                child: const Text('Dejar sin contar'),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final e in kNiveles.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: _stock == e.key,
                      onSelected: (_) => setState(() => _stock = e.key),
                    ),
                ],
              ),
              if (widget.compras.isNotEmpty) _historial(context),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.push_pin_outlined),
                title: const Text('Imprescindible'),
                subtitle: const Text('Siempre debe haber en casa. Si queda poco o se acaba, se sugiere comprarlo primero.'),
                value: _imprescindible,
                onChanged: (v) => setState(() => _imprescindible = v),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _confirmarEliminar,
                icon: const Icon(Icons.delete_outline, color: Colors.red),
                label: const Text('Eliminar de la nevera', style: TextStyle(color: Colors.red)),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _guardar,
                      child: const Text('Guardar'),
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

  /// Lo que ha costado el producto en cada compra, sea cual sea la tienda.
  Widget _historial(BuildContext context) {
    final r = PriceSummary.of(widget.compras)!;
    final unidad = r.perKg ? '/kg' : '';
    final ultimo = PriceSummary.comparable(r.last, perKg: r.perKg)!;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Lo que te ha costado', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Text([
              'Última vez: ${euros(ultimo)}$unidad',
              if (r.last.store != null) r.last.store!,
              fechaCorta(r.last.date),
            ].join(' · ')),
            if (r.count > 1) Text('Media: ${euros(r.average)}$unidad en ${r.count} compras'),
            if (r.cheapestStore != null)
              Text(
                'Más barato en ${r.cheapestStore}: ${euros(r.cheapestPrice!)}$unidad de media',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            const Divider(),
            for (final c in widget.compras.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  [
                    fechaCorta(c.date),
                    c.store ?? 'Tienda sin leer',
                    if (c.weightKg != null)
                      '${c.weightKg!.toStringAsFixed(3).replaceAll('.', ',')} kg'
                    else
                      '${c.quantity} ud',
                    euros(c.amount),
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "2026-12-05" → "05/12/2026".
String fechaCorta(String iso) {
  final p = iso.split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : iso;
}
