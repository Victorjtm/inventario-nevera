import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../services/compra_foto_store.dart';
import '../services/product_photo_service.dart';
import 'fotos_compra_screen.dart';

/// Compras terminadas con sus fotos: desde aquí se asocian a los productos.
class ComprasScreen extends StatefulWidget {
  const ComprasScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<ComprasScreen> createState() => _ComprasScreenState();
}

class _ComprasScreenState extends State<ComprasScreen> {
  List<(CompraFotos, int)>? _compras;

  ProductPhotoService get _servicio => widget.services.productPhotos!;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final compras = [
      for (final c in await _servicio.compras.listar())
        if (c.fin != null) (c, await _servicio.pendientes(c)),
    ];
    if (mounted) setState(() => _compras = compras);
  }

  Future<void> _borrar(CompraFotos c) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Borrar las fotos de esta compra?'),
        content: const Text('Los productos que ya tienen foto la conservan. No se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (si != true) return;
    await _servicio.borrarCompra(c);
    await _cargar();
  }

  static String _fecha(DateTime d) {
    String dos(int n) => '$n'.padLeft(2, '0');
    return '${dos(d.day)}/${dos(d.month)}/${d.year} · ${dos(d.hour)}:${dos(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final compras = _compras;
    return Scaffold(
      appBar: AppBar(title: const Text('Fotos de mis compras')),
      body: compras == null
          ? const Center(child: CircularProgressIndicator())
          : compras.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Aquí salen las compras terminadas con sus fotos.', textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  children: [
                    for (final (c, pendientes) in compras)
                      ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: c.fotos.isEmpty
                              ? const SizedBox(width: 48, height: 48, child: Icon(Icons.shopping_cart))
                              : Image.file(c.fotos.first, width: 48, height: 48, fit: BoxFit.cover, cacheWidth: 144),
                        ),
                        title: Text(_fecha(c.inicio)),
                        subtitle: Text([
                          'Fotos: ${c.fotos.length}',
                          pendientes == 0 ? 'todas asociadas' : 'sin asociar: $pendientes',
                        ].join(' · ')),
                        trailing: IconButton(
                          tooltip: 'Borrar',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _borrar(c),
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => FotosCompraScreen(services: widget.services, compra: c),
                          ));
                          await _cargar();
                        },
                      ),
                  ],
                ),
    );
  }
}
