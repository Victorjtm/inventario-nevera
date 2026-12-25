import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/inventory_item.dart';
import '../services/compra_foto_store.dart';
import '../services/product_photo_service.dart';
import '../services/vision_client.dart' show VisionException;
import '../utils/format_money.dart';
import '../utils/normalize_key.dart';
import 'product_photo.dart';

/// Revisión de las fotos de una compra: la IA propone qué producto es cada una y el
/// usuario lo confirma. Hasta pulsar «Guardar» no cambia nada en Mi nevera.
class FotosCompraScreen extends StatefulWidget {
  const FotosCompraScreen({super.key, required this.services, required this.compra});

  final AppServices services;
  final CompraFotos compra;

  @override
  State<FotosCompraScreen> createState() => _FotosCompraScreenState();
}

class _FotosCompraScreenState extends State<FotosCompraScreen> {
  /// Fotos que se leen a la vez.
  static const _aLaVez = 3;

  late CompraFotos _compra = widget.compra;
  List<PhotoEntry> _pendientes = [];
  int _asociadas = 0;
  List<InventoryItem> _inventario = [];
  bool _cargando = true;

  /// «No tengo el ticket»: las unidades y los precios se guardan desde aquí.
  bool _sinTicket = false;
  final _tienda = TextEditingController();
  List<String> _tiendas = [];
  bool _leyendo = false;
  bool _guardando = false;
  String? _error;

  ProductPhotoService get _servicio => widget.services.productPhotos!;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _tienda.dispose();
    super.dispose();
  }

  /// Vuelve a mirar qué fotos quedan. Lo que el usuario ya ha cambiado en ellas se conserva.
  Future<void> _cargar() async {
    final compra = await _servicio.compras.leer(_compra.id) ?? _compra;
    final sabidas = await _servicio.db.listPurchasePhotos(compra.id);
    final inventario = await _servicio.db.listInventory();
    final tiendas = {for (final t in await _servicio.db.listTickets()) ?t.store}.take(6).toList();
    final previas = {for (final e in _pendientes) e.foto.path: e};
    final pendientes = <PhotoEntry>[];
    for (final f in compra.fotos) {
      final sabida = sabidas[f.uri.pathSegments.last];
      if (sabida?.productId != null) continue;
      final previa = previas[f.path];
      final e = previa ?? PhotoEntry(f);
      if (previa == null && sabida?.reading != null) e.aplicar(sabida!.reading!, inventario);
      pendientes.add(e);
    }
    if (!mounted) return;
    setState(() {
      _compra = compra;
      _inventario = inventario;
      _tiendas = tiendas;
      _pendientes = pendientes;
      _asociadas = compra.fotos.length - pendientes.length;
      _cargando = false;
    });
  }

  List<PhotoEntry> get _sinLeer => _pendientes.where((e) => !e.lista).toList();

  Future<void> _leerTodas() async {
    final cola = _sinLeer;
    setState(() {
      _leyendo = true;
      _error = null;
    });
    var parar = false;

    Future<void> trabajador() async {
      while (cola.isNotEmpty && !parar && mounted) {
        final e = cola.removeAt(0);
        setState(() {
          e.leyendo = true;
          e.error = null;
        });
        String? error;
        try {
          final lectura = await _servicio.leer(_compra, e.foto, _inventario);
          // Si mientras tanto el usuario la ha rellenado a mano, manda lo suyo.
          if (!e.lista) e.aplicar(lectura, _inventario);
        } on VisionException catch (x) {
          error = x.codigo == 'limite' ? 'Límite de fotos de hoy alcanzado.' : mensajeError(x.codigo);
          // Sin conexión o sin cupo, las demás fallarían igual.
          if (x.codigo == 'limite' || x.codigo == 'red') {
            parar = true;
            _error = '$error Las fotos siguen guardadas: puedes leer el resto más tarde.';
          }
        } on Exception catch (x) {
          debugPrint('[fotos] error al leer ${e.foto.path}: $x');
          error = 'No se ha podido leer esta foto.';
        }
        e.leyendo = false;
        if (error != null && !e.lista) e.error = error;
        if (mounted) setState(() {});
      }
    }

    await Future.wait([for (var i = 0; i < _aLaVez; i++) trabajador()]);
    if (mounted) setState(() => _leyendo = false);
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    setState(() => _guardando = true);
    var n = 0;
    try {
      for (final e in _pendientes.where((e) => e.incluir && e.sePuedeGuardar).toList()) {
        await _servicio.asociar(
          _compra,
          e,
          now: DateTime.now(),
          sinTicket: _sinTicket ? SinTicket(tienda: _tienda.text) : null,
        );
        n++;
      }
      _error = null;
    } on Exception catch (x) {
      debugPrint('[fotos] error al guardar: $x');
      _error = 'No se han podido guardar todas. Las que faltan siguen aquí.';
    }
    await _cargar();
    if (!mounted) return;
    setState(() => _guardando = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(n == 1 ? '1 producto con su foto en Mi nevera' : '$n fotos asociadas en Mi nevera'),
    ));
    if (_pendientes.isEmpty) Navigator.of(context).pop();
  }

  Future<void> _borrar(PhotoEntry e) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Borrar esta foto?'),
        content: const Text('No se puede recuperar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (si != true) return;
    await _servicio.borrarFoto(_compra, e.foto);
    await _cargar();
  }

  Future<void> _editar(PhotoEntry e) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditarFoto(entrada: e, inventario: _inventario, services: widget.services),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final aGuardar = _pendientes.where((e) => e.incluir && e.sePuedeGuardar).length;
    final sinLeer = _sinLeer.length;
    return PopScope(
      canPop: !_guardando,
      child: Scaffold(
        appBar: AppBar(title: const Text('Fotos de la compra')),
        body: _cargando
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        if (_asociadas > 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text('Ya asociadas a su producto: $_asociadas'),
                          ),
                        if (_pendientes.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No quedan fotos por asociar.', textAlign: TextAlign.center),
                          ),
                        if (sinLeer > 0) ...[
                          FilledButton.icon(
                            onPressed: _leyendo ? null : _leerTodas,
                            icon: _leyendo
                                ? const SizedBox(
                                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.auto_awesome),
                            label: Text(_leyendo ? 'Leyendo… quedan $sinLeer' : 'Leer las fotos con IA ($sinLeer)'),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              'Las fotos y los nombres de tus productos se envían a un servicio de IA para saber qué '
                              'es cada una. No se guardan en el servidor.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                          ),
                        if (_pendientes.isNotEmpty) _opcionSinTicket(),
                        for (final e in _pendientes) _tarjeta(e),
                      ],
                    ),
                  ),
                  if (_pendientes.isNotEmpty)
                    SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_sinTicket)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(_resumen(), textAlign: TextAlign.center),
                              ),
                            FilledButton(
                              onPressed: aGuardar == 0 || _guardando || _leyendo ? null : _guardar,
                              child: _guardando
                                  ? const SizedBox(
                                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                  : Text('Guardar en Mi nevera ($aGuardar)'),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _opcionSinTicket() => Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              title: const Text('No tengo el ticket'),
              subtitle: Text(
                _sinTicket
                    ? 'Pon las unidades y comprueba el precio de cada foto. Lo que tenga precio cuenta en Gastos.'
                    : 'Actívalo antes de guardar solo si no vas a leer el ticket de esta compra.',
              ),
              value: _sinTicket,
              onChanged: _guardando ? null : (v) => setState(() => _sinTicket = v),
            ),
            if (_sinTicket)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _tienda,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Supermercado'),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final t in _tiendas) ActionChip(label: Text(t), onPressed: () => _tienda.text = t),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      );

  /// Lo que se va a apuntar, para compararlo con lo que se pagó.
  String _resumen() {
    final elegidas = _pendientes.where((e) => e.incluir && e.sePuedeGuardar && e.unidades > 0).toList();
    final total = elegidas.fold(0.0, (s, e) => s + (e.precio ?? 0) * e.unidades);
    final sinPrecio = elegidas.where((e) => e.precio == null).length;
    return ['Total: ${euros(total)}', if (sinPrecio > 0) 'sin precio: $sinPrecio'].join(' · ');
  }

  /// Hay otra foto que parece del mismo producto: se contaría dos veces.
  bool _repetida(PhotoEntry e) {
    String quien(PhotoEntry x) =>
        x.producto?.key ?? [x.nombre, x.marca, x.detalle].map(normalizeKey).join('|');
    return e.unidades > 0 &&
        _pendientes.any((o) => o != e && o.incluir && o.sePuedeGuardar && o.unidades > 0 && quien(o) == quien(e));
  }

  Widget _unidadesYPrecio(PhotoEntry e) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Menos',
                onPressed: e.unidades > 0 ? () => setState(() => e.unidades--) : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('${e.unidades} ud'),
              IconButton(
                tooltip: 'Más',
                onPressed: e.unidades < 99 ? () => setState(() => e.unidades++) : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  // Cambia al terminar de leer la foto, para mostrar el precio leído.
                  key: ValueKey('precio-${e.foto.path}-${e.lista}'),
                  initialValue: e.precio?.toStringAsFixed(2).replaceAll('.', ','),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Precio/ud', suffixText: '€', isDense: true),
                  onChanged: (v) => setState(() => e.precio = leerPrecio(v)),
                ),
              ),
            ],
          ),
          if (_repetida(e))
            Text(
              'Hay otra foto de este producto. Si es el mismo envase, pon 0 en una de las dos.',
              style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
            ),
        ],
      );

  Widget _tarjeta(PhotoEntry e) {
    final duda = Colors.orange.shade800;
    final titulo = [
      e.producto?.displayName ?? e.nombre,
      e.producto?.brand ?? e.marca,
    ].where((t) => t.isNotEmpty).join(' · ');
    final datos = [
      e.producto?.detail ?? e.detalle,
      e.formato,
      if (!_sinTicket && e.precio != null) 'etiqueta: ${euros(e.precio!)}',
      if (e.producto == null && e.lista) nombreCategoria(e.categoria),
    ].where((t) => t.isNotEmpty).join(' · ');
    return Card(
      key: ValueKey(e.foto.path),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            _filaFoto(e, titulo, datos, duda),
            if (_sinTicket && e.incluir && e.sePuedeGuardar) _unidadesYPrecio(e),
          ],
        ),
      ),
    );
  }

  Widget _filaFoto(PhotoEntry e, String titulo, String datos, Color duda) => Row(
          children: [
            GestureDetector(
              onTap: () => verFoto(context, e.foto),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(e.foto, width: 84, height: 84, fit: BoxFit.cover, cacheWidth: 252),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: InkWell(
                onTap: _guardando || e.leyendo ? null : () => _editar(e),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (e.leyendo)
                      const Text('Leyendo…')
                    else if (titulo.isEmpty)
                      Text(e.error ?? 'Sin leer. Toca para escribirlo a mano.')
                    else ...[
                      Text(titulo, style: Theme.of(context).textTheme.titleMedium),
                      if (datos.isNotEmpty) Text(datos),
                      Text(
                        e.producto == null
                            ? (e.dudoso ? 'Producto nuevo. Comprueba el nombre' : 'Producto nuevo')
                            : (e.dudoso ? '¿Es este producto tuyo? Toca para elegir' : 'Ya lo tienes en Mi nevera'),
                        style: TextStyle(fontSize: 12, color: e.dudoso ? duda : null),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Column(
              children: [
                Checkbox(
                  value: e.incluir && e.sePuedeGuardar,
                  onChanged:
                      e.sePuedeGuardar && !_guardando ? (v) => setState(() => e.incluir = v ?? false) : null,
                ),
                IconButton(
                  tooltip: 'Borrar la foto',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _guardando || _leyendo ? null : () => _borrar(e),
                ),
              ],
            ),
          ],
        );
}

/// Hoja para corregir una foto: a qué producto va o los datos del nuevo.
class _EditarFoto extends StatefulWidget {
  const _EditarFoto({required this.entrada, required this.inventario, required this.services});

  final PhotoEntry entrada;
  final List<InventoryItem> inventario;
  final AppServices services;

  @override
  State<_EditarFoto> createState() => _EditarFotoState();
}

class _EditarFotoState extends State<_EditarFoto> {
  late final _nombre = TextEditingController(text: widget.entrada.nombre);
  late final _marca = TextEditingController(text: widget.entrada.marca);
  late final _detalle = TextEditingController(text: widget.entrada.detalle);
  late final _formato = TextEditingController(text: widget.entrada.formato);
  late String _categoria =
      kCategorias.containsKey(widget.entrada.categoria) ? widget.entrada.categoria : 'otros';
  late String _ubicacion = widget.entrada.ubicacion;
  late InventoryItem? _producto = widget.entrada.producto;

  @override
  void dispose() {
    for (final c in [_nombre, _marca, _detalle, _formato]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _texto(InventoryItem p) => [p.displayName, ?p.brand, ?p.detail].join(' · ');

  Future<void> _elegir() async {
    final nombre = normalizeKey(_nombre.text);
    bool parecido(InventoryItem i) => nombre.isNotEmpty && nameKeyOf(i.key) == nombre;
    final orden = [...widget.inventario]
      ..sort((a, b) => _texto(a).toLowerCase().compareTo(_texto(b).toLowerCase()));
    final productos = [...orden.where(parecido), ...orden.where((i) => !parecido(i))];
    final elegido = await showModalBottomSheet<InventoryItem>(
      context: context,
      isScrollControlled: true,
      builder: (hoja) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(hoja).size.height * 0.7,
          child: ListView.builder(
            itemCount: productos.length,
            itemBuilder: (_, i) => ListTile(
              leading: ProductPhoto(item: productos[i], almacen: widget.services.productPhotos?.fotos),
              title: Text(_texto(productos[i])),
              onTap: () => Navigator.of(hoja).pop(productos[i]),
            ),
          ),
        ),
      ),
    );
    if (elegido != null) setState(() => _producto = elegido);
  }

  void _aceptar() {
    final e = widget.entrada
      ..nombre = _nombre.text.trim()
      ..marca = _marca.text.trim()
      ..detalle = _detalle.text.trim()
      ..formato = _formato.text.trim()
      ..categoria = _categoria
      ..ubicacion = _ubicacion
      ..producto = _producto
      ..dudoso = false
      ..elegido = true;
    e
      ..incluir = e.sePuedeGuardar
      ..lista = e.lista || e.sePuedeGuardar;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = _producto;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (p == null)
                Text('Producto nuevo', style: Theme.of(context).textTheme.titleMedium)
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: ProductPhoto(item: p, almacen: widget.services.productPhotos?.fotos),
                  title: Text(_texto(p)),
                  subtitle: Text(p.photo == null ? 'La foto se pone a este producto' : 'Se cambia la foto que tenía'),
                ),
              const SizedBox(height: 8),
              if (widget.inventario.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _elegir,
                  icon: const Icon(Icons.kitchen),
                  label: Text(p == null ? 'Ya lo tengo en Mi nevera' : 'Es otro de Mi nevera'),
                ),
              if (p != null)
                TextButton(
                  onPressed: () => setState(() => _producto = null),
                  child: const Text('Es un producto nuevo'),
                ),
              if (p == null) ...[
                TextField(
                  controller: _nombre,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Nombre'),
                ),
                TextField(controller: _marca, decoration: const InputDecoration(labelText: 'Marca (opcional)')),
                TextField(
                  controller: _detalle,
                  decoration: const InputDecoration(labelText: 'Descripción (opcional)', hintText: 'semidesnatada'),
                ),
              ],
              TextField(
                controller: _formato,
                decoration: const InputDecoration(labelText: 'Contenido del envase', hintText: '1 L, 500 g'),
              ),
              if (p == null) ...[
                DropdownButtonFormField<String>(
                  initialValue: _categoria,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Familia'),
                  items: [
                    for (final c in kCategorias.entries) DropdownMenuItem(value: c.key, child: Text(c.value)),
                  ],
                  onChanged: (v) => _categoria = v ?? _categoria,
                ),
                DropdownButtonFormField<String>(
                  initialValue: _ubicacion,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Dónde se guarda'),
                  items: [
                    for (final u in kUbicaciones.entries) DropdownMenuItem(value: u.key, child: Text(u.value)),
                  ],
                  onChanged: (v) => _ubicacion = v ?? _ubicacion,
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(onPressed: _aceptar, child: const Text('Aceptar')),
            ],
          ),
        ),
      ),
    );
  }
}
