import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_services.dart';
import '../models/casa.dart';
import '../models/hogar.dart';
import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';
import '../services/hogar_service.dart';
import '../services/product_photo_store.dart';
import '../services/shopping_list_service.dart';
import '../services/shopping_pdf_service.dart';
import '../services/ticket_service.dart';
import '../utils/format_money.dart';
import '../utils/normalize_key.dart';
import 'edit_product_sheet.dart';
import 'historial_screen.dart';
import 'personas_screen.dart';
import 'product_photo.dart';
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
  late final TabController _tabs = TabController(length: 3, vsync: this);
  List<InventoryItem> _inventario = [];
  List<ShoppingListItem> _lista = [];
  List<TicketExtra> _delTicket = [];
  Map<String, KnownPrice> _precios = {};
  List<ShoppingSuggestion> _sugerencias = [];
  Map<String, String> _personas = {};
  String _categoria = 'todas';
  String _busqueda = '';
  bool _cargando = true;
  bool _creandoPdf = false;

  @override
  void initState() {
    super.initState();
    widget.services.casa?.cambios.addListener(_cargar);
    _cargar();
  }

  @override
  void dispose() {
    widget.services.casa?.cambios.removeListener(_cargar);
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    final db = widget.services.db;
    final inventario = await db.listInventory();
    final lista = await db.listShopping();
    final sugerencias = widget.services.shopping.suggest(inventario, lista, now: DateTime.now());
    final delTicket = await db.listTicketExtras();
    final precios = await db.listPrices();
    final personas = await widget.services.hogar.personas(todas: true);
    if (!mounted) return;
    setState(() {
      _inventario = inventario;
      _lista = lista;
      _delTicket = delTicket;
      _precios = precios;
      _personas = {for (final u in personas) u.id: u.name};
      _sugerencias = sugerencias;
      _cargando = false;
    });
  }

  ProductPhotoStore? get _fotos => widget.services.productPhotos?.fotos;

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

  /// Refresca y cuenta lo que ha cambiado, con la opción de deshacerlo.
  Future<void> _tras(Movement? m) async {
    await _cargar();
    if (m == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text([
          '${m.productName}: ${HogarService.describir(m)}',
          if (m.shoppingId != null) 'Añadido a la lista',
        ].join('. ')),
        persist: false,
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () async {
            final ok = await widget.services.hogar.deshacer(m, now: DateTime.now());
            if (!ok) _mensaje('Ya no se puede deshacer.');
            if (mounted) await _cargar();
          },
        ),
      ));
  }

  Future<void> _gastar(InventoryItem it) async =>
      _tras(await widget.services.hogar.gastar(it.key, now: DateTime.now()));

  Future<void> _seAcabo(InventoryItem it) async =>
      _tras(await widget.services.hogar.seAcabo(it.key, now: DateTime.now()));

  /// «Queda poco»: pasa el producto a stock bajo y ofrece añadirlo a la lista.
  Future<void> _quedaPoco(InventoryItem it) async {
    await widget.services.hogar.quedaPoco(it.key, now: DateTime.now());
    await _cargar();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('${it.displayName}: queda poco'),
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(
          label: 'Añadir a la lista',
          onPressed: () => _anadirALista(it.key, it.displayName, it.category, 'stock_bajo'),
        ),
      ));
  }

  Future<void> _editar(InventoryItem it) async {
    final compras = await widget.services.db.listPurchases(it.key);
    if (!mounted) return;
    final resultado = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      builder: (_) => EditProductSheet(
        item: it,
        compras: compras,
        fotos: _fotos,
        decideFoto: widget.services.casa?.sesion?.acceso == Acceso.dueno,
      ),
    );
    if (resultado == null) return;
    if (resultado == eliminarProducto) {
      await widget.services.db.deleteInventory(it.id);
      await _fotos?.borrar(it.photo);
      _mensaje('${it.displayName} eliminado de la nevera');
    } else if (resultado is InventoryItem) {
      final quitarFoto = it.photo != null && resultado.photo == null;
      await widget.services.db.updateInventoryManual(resultado, quitarFoto: quitarFoto);
      if (resultado.photoPrivate != it.photoPrivate) {
        await widget.services.db.setPhotoPrivate(it.id, resultado.photoPrivate);
      }
      if (quitarFoto) await _fotos?.borrar(it.photo);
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

  Future<void> _delTicketALista(TicketExtra extra) async {
    final ok = await TicketService(widget.services.db).pasarALista(extra, now: DateTime.now());
    _mensaje(ok ? '${extra.displayName} añadido a la lista' : '${extra.displayName} ya estaba en la lista');
    await _cargar();
  }

  /// Crea el PDF de lo que falta por comprar (sin precios) y abre el menú de compartir,
  /// desde el que se elige WhatsApp y el contacto.
  Future<void> _enviarPdf() async {
    setState(() => _creandoPdf = true);
    try {
      final ahora = DateTime.now();
      final servicio = ShoppingPdfService(
        fuente: await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
        fuenteNegrita: await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
      );
      final bytes = await servicio.crear(_lista, fecha: ahora);
      final nombre = ShoppingPdfService.nombreArchivo(ahora);
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: nombre)],
        fileNameOverrides: [nombre],
        text: 'Lista de la compra',
      ));
    } catch (e) {
      debugPrint('[pdf] error: $e');
      _mensaje('No se ha podido crear el PDF.');
    } finally {
      if (mounted) setState(() => _creandoPdf = false);
    }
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
        actions: [
          IconButton(
            tooltip: 'Historial de la casa',
            icon: const Icon(Icons.history),
            onPressed: () async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => HistorialScreen(services: widget.services)),
              );
              if (mounted) await _cargar();
            },
          ),
          PersonaActual(services: widget.services),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            const Tab(text: 'Mi nevera'),
            Tab(text: 'Lista ($pendientes)'),
            Tab(text: 'Del ticket (${_delTicket.length})'),
          ],
        ),
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [_vistaNevera(), _vistaLista(), _vistaDelTicket()],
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
    // Último precio pagado (el del ticket más reciente), por unidad.
    final precio = TicketService.precioDe(it.key, _precios);
    final fila = ListTile(
      onTap: () => _editar(it),
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          ProductPhoto(item: it, almacen: _fotos, lado: 56),
          Positioned(
            right: -3,
            bottom: -3,
            child: CircleAvatar(
              radius: 8,
              backgroundColor: Theme.of(context).colorScheme.surface,
              child: CircleAvatar(radius: 6, backgroundColor: _colorStock(it.stock)),
            ),
          ),
        ],
      ),
      title: Text([
        if (it.isStaple) '📌',
        it.brand == null ? it.displayName : '${it.displayName} · ${it.brand}',
      ].join(' ')),
      subtitle: Text([
        if (it.quantity != null) '${it.quantity} ${it.unit ?? 'ud'}',
        ?it.format,
        if (it.detail != null) it.detail!,
        _nombreCategoria(it.category),
        kNiveles[it.stock] ?? it.stock,
        if (precio != null) '${euros(precio.unitPrice)}${precio.store == null ? '' : ' en ${precio.store}'}',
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          fila,
          if (it.stock != 'agotado')
            Padding(
              // Alineados con el texto, que empieza después de la foto.
              padding: const EdgeInsets.only(left: 76, right: 8, bottom: 4),
              child: Wrap(
                children: [
                  if ((it.quantity ?? 0) > 0 && it.unit != 'g' && it.unit != 'ml')
                    _accion('Gastar 1', () => _gastar(it)),
                  if (it.stock != 'bajo') _accion('Queda poco', () => _quedaPoco(it)),
                  _accion('Se ha acabado', () => _seAcabo(it)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _accion(String texto, VoidCallback alPulsar) => TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: alPulsar,
        child: Text(texto),
      );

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
    final estimacion = TicketService.estimar(_lista, _precios);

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
                    subtitle: _precioEnLista(it),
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
        if (estimacion.conPrecio > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      'Total estimado (${estimacion.conPrecio} de ${estimacion.productos} con precio)',
                      if (estimacion.marcado > 0)
                        'Falta ≈ ${euros(estimacion.pendiente)} · Ya comprado ≈ ${euros(estimacion.marcado)}',
                    ].join('\n'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                Text('≈ ${euros(estimacion.total)}', style: const TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _lista.any((i) => !i.checked) && !_creandoPdf ? _enviarPdf : null,
                    icon: _creandoPdf
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.picture_as_pdf),
                    label: const Text('Enviar la lista en PDF'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _lista.any((i) => !i.checked) ? _compartir : null,
                        icon: const Icon(Icons.share),
                        label: const Text('Compartir texto'),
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
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Lo que tienes en casa de ese producto y el último precio pagado, si se conocen.
  Widget? _precioEnLista(ShoppingListItem it) {
    final enCasa = _enCasa(it.key);
    final p = TicketService.precioDe(it.key, _precios);
    final partes = [
      ?enCasa,
      if (p != null) '≈ ${euros(p.unitPrice * it.quantity)}${p.store == null ? '' : ' en ${p.store}'}',
    ];
    final quien = _personas[it.userId];
    if (quien != null) partes.add('Lo ha apuntado $quien');
    return partes.isEmpty ? null : Text(partes.join(' · '));
  }

  /// "En casa: 2 ud" o "En casa: queda poco": el mismo producto o, si no está, los del mismo nombre.
  String? _enCasa(String key) {
    var productos = _inventario.where((i) => i.key == key).toList();
    if (productos.isEmpty) {
      final nombre = nameKeyOf(key);
      productos = _inventario.where((i) => nameKeyOf(i.key) == nombre).toList();
    }
    if (productos.isEmpty) return null;
    final contados = productos.where((i) => i.quantity != null).toList();
    final unidades = productos.map((i) => i.unit ?? 'ud').toSet();
    if (contados.length == productos.length && unidades.length == 1) {
      final total = contados.fold<int>(0, (s, i) => s + i.quantity!);
      return 'En casa: $total ${productos.first.unit ?? 'ud'}';
    }
    final p = productos.first;
    return 'En casa: ${(kNiveles[p.stock] ?? p.stock).toLowerCase()}';
  }

  // ------------------------------------------------------------------ Del ticket

  /// Lo comprado según los tickets que no estaba en la lista, por si interesa apuntarlo.
  Widget _vistaDelTicket() {
    if (_delTicket.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Aquí aparece lo que compras y no estaba en tu lista. '
            'Lee un ticket de compra desde el inicio.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView.separated(
            itemCount: _delTicket.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final e = _delTicket[i];
              return ListTile(
                title: Text(e.displayName),
                subtitle: Text([
                  if (e.unitPrice != null) euros(e.unitPrice!),
                  if (e.quantity > 1) '${e.quantity} ud',
                  _nombreCategoria(e.category),
                  if (e.store != null) e.store!,
                ].join(' · ')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      onPressed: () => _delTicketALista(e),
                      child: const Text('+ Lista'),
                    ),
                    IconButton(
                      tooltip: 'Quitar',
                      icon: const Icon(Icons.close),
                      onPressed: () async {
                        await widget.services.db.deleteTicketExtra(e.id);
                        await _cargar();
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextButton(
              onPressed: () async {
                await widget.services.db.clearTicketExtras();
                await _cargar();
              },
              child: const Text('Vaciar esta lista'),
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
