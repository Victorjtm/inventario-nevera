import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/hogar.dart';
import '../models/inventory_item.dart';
import '../services/casa_client.dart';
import '../services/casa_service.dart';
import '../services/hogar_service.dart';
import 'casa_screen.dart';
import 'product_photo.dart';

/// Toda la app de un móvil con acceso «Solo nevera»: ver lo que hay y decir qué se ha gastado.
class NeveraScreen extends StatefulWidget {
  const NeveraScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<NeveraScreen> createState() => _NeveraScreenState();
}

class _NeveraScreenState extends State<NeveraScreen> {
  final _buscar = TextEditingController();
  List<InventoryItem>? _productos;

  /// Veces que esta persona ha gastado cada producto. Se lee al abrir: si cambiara a cada
  /// toque, las filas se moverían bajo el dedo.
  Map<String, int>? _uso;
  HomeUser? _persona;

  CasaService get _casa => widget.services.casa!;
  HogarService get _hogar => widget.services.hogar;

  @override
  void initState() {
    super.initState();
    _casa.cambios.addListener(_cargar);
    _cargar();
  }

  @override
  void dispose() {
    _casa.cambios.removeListener(_cargar);
    _buscar.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    final productos = await widget.services.db.listInventory();
    final persona = await _hogar.actual();
    var uso = _uso;
    if (uso == null) {
      uso = {};
      for (final m in await _hogar.historial(limite: 1000)) {
        if (m.type == MovementType.gastado || m.type == MovementType.acabado) {
          uso.update(m.productKey, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _productos = productos;
      _persona = persona;
      _uso = uso;
    });
  }

  Future<void> _hacer(Future<Movement?> movimiento) async {
    final m = await movimiento;
    await _cargar();
    _casa.sincronizar().ignore();
    if (m == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(
          m.stockAfter == 'agotado'
              ? '${m.productName}: se ha acabado'
              : '${m.productName}: gastado, quedan ${m.unitsAfter}',
        ),
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () async {
            await _hogar.deshacer(m, now: DateTime.now());
            await _cargar();
            _casa.sincronizar().ignore();
          },
        ),
      ));
  }

  Future<void> _salir() async {
    final si = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(_persona?.name ?? 'Tu casa'),
        content: const Text('Si sales de la casa, dejarás de ver los productos. Para volver hará falta un código nuevo.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Salir de la casa')),
          FilledButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Seguir')),
        ],
      ),
    );
    if (si != true) return;
    try {
      await _casa.salir();
    } on CasaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.mensaje)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final productos = _productos;
    final uso = _uso ?? const {};
    final buscado = _buscar.text.trim().toLowerCase();
    final visibles = [
      for (final p in productos ?? const <InventoryItem>[])
        if ([p.displayName, ?p.brand, ?p.detail].join(' ').toLowerCase().contains(buscado)) p,
    ]..sort((a, b) {
        int agotado(InventoryItem p) => p.stock == 'agotado' ? 1 : 0;
        final porAgotado = agotado(a).compareTo(agotado(b));
        if (porAgotado != 0) return porAgotado;
        final porUso = (uso[b.key] ?? 0).compareTo(uso[a.key] ?? 0);
        if (porUso != 0) return porUso;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nuestra nevera'),
        actions: [
          if (_persona case final p?)
            TextButton(onPressed: _salir, child: Text(p.name, overflow: TextOverflow.ellipsis)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              controller: _buscar,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Buscar',
                suffixIcon: buscado.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Quitar la búsqueda',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(_buscar.clear),
                      ),
              ),
            ),
          ),
          EstadoCasa(casa: _casa, soloProblemas: true),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _casa.sincronizar,
              child: visibles.isEmpty
                  ? ListView(
                      children: [
                        const SizedBox(height: 120),
                        Center(
                          child: productos == null || (productos.isEmpty && _casa.estado == CasaEstado.enviando)
                              ? const CircularProgressIndicator()
                              : Text(buscado.isEmpty ? 'Todavía no hay productos.' : 'No hay nada con ese nombre.'),
                        ),
                      ],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 80),
                      itemCount: visibles.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => _fila(visibles[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fila(InventoryItem p) {
    final agotado = p.stock == 'agotado';
    final q = p.quantity;
    final porUnidades = (q ?? 0) > 0 && p.unit != 'g' && p.unit != 'ml';
    final queda = switch (q) {
      _ when agotado => 'No queda',
      null || 0 => p.stock == 'bajo' ? 'Queda poco' : 'Hay',
      _ when !porUnidades => 'Quedan $q ${p.unit}',
      1 => 'Queda 1',
      _ => 'Quedan $q',
    };
    return Padding(
      key: ValueKey(p.id),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: switch ((widget.services.productPhotos?.fotos, p.photo)) {
                  (final fotos?, final foto?) => () => verFoto(context, fotos.file(foto)),
                  _ => null,
                },
                child: ProductPhoto(item: p, almacen: widget.services.productPhotos?.fotos, lado: 64),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [p.displayName, ?p.brand].join(' · '),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(queda, style: agotado ? TextStyle(color: Theme.of(context).colorScheme.error) : null),
                  ],
                ),
              ),
            ],
          ),
          if (!agotado) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (porUnidades) ...[
                  Expanded(
                    child: FilledButton(
                      style: _grande,
                      onPressed: () => _hacer(_hogar.gastar(p.key, now: DateTime.now())),
                      child: const Text('Gastar 1'),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: OutlinedButton(
                    style: _grande,
                    onPressed: () => _hacer(_hogar.seAcabo(p.key, now: DateTime.now())),
                    child: const Text('Se acabó'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static const _grande = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));
}
