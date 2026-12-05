import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_services.dart';
import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';
import '../services/shopping_list_service.dart';
import 'edit_product_sheet.dart';
import '../services/shopping_service.dart';

/// Pantalla 3: Mi nevera y lista de la compra.
class PantryScreen extends StatefulWidget {
  const PantryScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<PantryScreen> createState() => _PantryScreenState();
}

/// Valor especial del filtro de familias para ver solo los imprescindibles.
const _filtroImprescindibles = '__imprescindibles__';

class _PantryScreenState extends State<PantryScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  List<InventoryItem> _inventario = [];
  List<ShoppingListItem> _lista = [];
  List<ShoppingSuggestion> _sugerencias = [];
  String _categoria = 'todas';
  String _busqueda = '';
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    final db = widget.services.db;
    final inventario = await db.listInventory();
    final lista = await db.listShopping();
    final sugerencias = widget.services.shopping.suggest(inventario, lista, now: DateTime.now());
    if (!mounted) return;
    setState(() {
      _inventario = inventario;
      _lista = lista;
      _sugerencias = sugerencias;
      _cargando = false;
    });
  }

  ShoppingListService get _listaService => ShoppingListService(widget.services.db);

  Future<void> _anadirALista(String key, String nombre, String categoria, String motivo) async {
    final ok = await _listaService.add(
      key: key,
      displayName: nombre,
      category: categoria,
      reason: motivo,
      now: DateTime.now(),
    );
    _mensaje(ok ? '$nombre añadido a la lista' : '$nombre ya está en la lista');
    await _cargar();
  }

  Future<void> _seAcabo(InventoryItem it) async {
    await _listaService.seAcabo(
      key: it.key,
      displayName: it.displayName,
      category: it.category,
      now: DateTime.now(),
    );
    _mensaje('${it.displayName}: añadido a la lista');
    await _cargar();
  }

  /// «Queda poco»: pasa el producto a stock bajo y ofrece añadirlo a la lista.
  Future<void> _quedaPoco(InventoryItem it) async {
    await widget.services.db.setInventoryStock(
      it.key,
      'bajo',
      ahoraIso: DateTime.now().toUtc().toIso8601String(),
    );
    await _cargar();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text('${it.displayName}: queda poco'),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        label: 'Añadir a la lista',
        onPressed: () => _anadirALista(it.key, it.displayName, it.category, 'stock_bajo'),
      ),
    ));
  }

  Future<void> _editar(InventoryItem it) async {
    final resultado = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      builder: (_) => EditProductSheet(item: it),
    );
    if (resultado == null) return;
    if (resultado == eliminarProducto) {
      await widget.services.db.deleteInventory(it.id);
      _mensaje('${it.displayName} eliminado de la nevera');
    } else if (resultado is InventoryItem) {
      await widget.services.db.updateInventoryManual(resultado);
      _mensaje('${resultado.displayName} actualizado');
    }
    await _cargar();
  }

  Future<void> _marcar(ShoppingListItem it, bool marcado) async {
    await _listaService.setChecked(it, marcado, now: DateTime.now());
    await _cargar();
  }

  Future<void> _vaciarComprados() async {
    await _listaService.clearChecked();
    await _cargar();
  }

  Future<void> _compartir() async {
    final texto = widget.services.shopping.shareText(_lista);
    await SharePlus.instance.share(ShareParams(text: texto));
  }

  void _mensaje(String texto) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(texto)));
  }

  @override
  Widget build(BuildContext context) {
    final pendientes = _lista.where((i) => !i.checked).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mi nevera'),
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            const Tab(text: 'Mi nevera'),
            Tab(text: 'Lista ($pendientes)'),
          ],
        ),
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [_vistaNevera(), _vistaLista()],
            ),
    );
  }

  // ---------------------------------------------------------------- Mi nevera

  Widget _vistaNevera() {
    final visibles = _inventario.where((i) {
      final cumpleCategoria = _categoria == 'todas' ||
          (_categoria == _filtroImprescindibles ? i.isStaple : i.category == _categoria);
      final texto = '${i.displayName} ${i.brand ?? ''} ${i.detail ?? ''}'.toLowerCase();
      final cumpleBusqueda = _busqueda.isEmpty || texto.contains(_busqueda.toLowerCase());
      return cumpleCategoria && cumpleBusqueda;
    }).toList();

    final categorias = {
      'todas',
      if (_inventario.any((i) => i.isStaple)) _filtroImprescindibles,
      ..._inventario.map((i) => i.category),
    }.toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Buscar en mi nevera',
            ),
            onChanged: (v) => setState(() => _busqueda = v.trim()),
          ),
        ),
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            children: [
              for (final c in categorias)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(c == 'todas'
                        ? 'Todas'
                        : c == _filtroImprescindibles
                            ? '📌 Imprescindibles'
                            : _nombreCategoria(c)),
                    selected: _categoria == c,
                    onSelected: (_) => setState(() => _categoria = c),
                  ),
                ),
            ],
          ),
        ),
        if (_sugerencias.isNotEmpty) _tarjetaSugerencias(),
        Expanded(
          child: _inventario.isEmpty
              ? const Center(child: Text('Todavía no hay productos. Escanea tu nevera.'))
              : visibles.isEmpty
                  ? const Center(child: Text('Ningún producto con ese filtro.'))
                  : ListView.separated(
                      itemCount: visibles.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => _filaNevera(visibles[i]),
                    ),
        ),
      ],
    );
  }

  Widget _tarjetaSugerencias() {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: ExpansionTile(
        leading: const Icon(Icons.lightbulb_outline),
        title: Text('Te sugerimos comprar (${_sugerencias.length})'),
        children: [
          for (final s in _sugerencias)
            ListTile(
              dense: true,
              title: Text(s.imprescindible ? '📌 ${s.displayName}' : s.displayName),
              subtitle: Text(s.imprescindible ? 'Imprescindible · ${_motivo(s.reason)}' : _motivo(s.reason)),
              trailing: TextButton(
                onPressed: () => _anadirALista(s.key, s.displayName, s.category, s.reason),
                child: const Text('Añadir'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filaNevera(InventoryItem it) {
    final necesitaCompra = it.stock == 'bajo' || it.stock == 'agotado';
    final fila = ListTile(
      onTap: () => _editar(it),
      leading: CircleAvatar(radius: 6, backgroundColor: _colorStock(it.stock)),
      title: Text([
        if (it.isStaple) '📌',
        it.brand == null ? it.displayName : '${it.displayName} · ${it.brand}',
      ].join(' ')),
      subtitle: Text([
        if (it.quantity != null) '${it.quantity} ${it.unit ?? 'ud'}',
        if (it.detail != null) it.detail!,
        _nombreCategoria(it.category),
        kNiveles[it.stock] ?? it.stock,
      ].join(' · ')),
      trailing: necesitaCompra
          ? OutlinedButton(
              onPressed: () => _anadirALista(it.key, it.displayName, it.category,
                  it.stock == 'agotado' ? 'agotado' : 'stock_bajo'),
              child: const Text('+ Lista'),
            )
          : null,
    );
    return Dismissible(
      key: ValueKey('nevera-${it.key}'),
      // Derecha → «Queda poco». Izquierda → «Se ha acabado».
      direction: DismissDirection.horizontal,
      background: Container(
        color: Colors.amber.shade700,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        child: const Text('Queda poco', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      ),
      secondaryBackground: Container(
        color: Colors.orange,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Text('Se ha acabado', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      ),
      confirmDismiss: (direccion) async {
        if (direccion == DismissDirection.startToEnd) {
          await _quedaPoco(it);
        } else {
          await _seAcabo(it);
        }
        return false; // la fila se queda: se refresca con los datos nuevos
      },
      child: fila,
    );
  }

  // ------------------------------------------------------------ Lista de la compra

  Widget _vistaLista() {
    if (_lista.isEmpty) {
      return const Center(child: Text('La lista está vacía.'));
    }
    final porCategoria = <String, List<ShoppingListItem>>{};
    for (final i in _lista) {
      porCategoria.putIfAbsent(i.category, () => []).add(i);
    }
    final categorias = porCategoria.keys.toList()..sort();

    return Column(
      children: [
        Expanded(
          child: ListView(
            children: [
              for (final c in categorias) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(_nombreCategoria(c),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                for (final it in porCategoria[c]!)
                  CheckboxListTile(
                    value: it.checked,
                    title: Text(
                      it.quantity > 1 ? '${it.displayName} (${it.quantity})' : it.displayName,
                      style: TextStyle(
                        decoration: it.checked ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (v) => _marcar(it, v ?? false),
                    secondary: IconButton(
                      tooltip: 'Quitar',
                      icon: const Icon(Icons.close),
                      onPressed: () async {
                        await _listaService.remove(it.id);
                        await _cargar();
                      },
                    ),
                  ),
              ],
            ],
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _lista.any((i) => !i.checked) ? _compartir : null,
                    icon: const Icon(Icons.share),
                    label: const Text('Compartir'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextButton(
                    onPressed: _lista.any((i) => i.checked) ? _vaciarComprados : null,
                    child: const Text('Vaciar comprados'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- utilidades

  String _nombreCategoria(String c) => nombreCategoria(c);

  String _motivo(String motivo) {
    switch (motivo) {
      case 'agotado':
        return 'Se ha acabado';
      case 'stock_bajo':
        return 'Queda poco';
      case 'habitual_no_visto':
        return 'Lo compras a menudo y hace días que no aparece';
      default:
        return 'Sugerido';
    }
  }

  Color _colorStock(String stock) {
    switch (stock) {
      case 'alto':
        return Colors.green;
      case 'medio':
        return Colors.amber;
      case 'bajo':
        return Colors.orange;
      default:
        return Colors.red;
    }
  }
}
