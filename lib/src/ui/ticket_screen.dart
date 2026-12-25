import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/hogar.dart';
import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';
import '../services/image_prep_service.dart';
import '../services/ticket_client.dart';
import '../services/ticket_service.dart';
import '../services/vision_client.dart' show VisionException;
import '../utils/format_money.dart';
import '../utils/normalize_key.dart';
import 'product_photo.dart';

/// Opción «es un producto nuevo» al elegir a qué producto de casa va una línea.
const _productoNuevo = #nuevo;

/// Para qué se lee el ticket.
enum _Modo {
  /// Ticket de una compra anterior: solo sirve para saber los precios.
  anterior,

  /// Ticket de la compra de hoy: además llena Mi nevera, tras revisarlo.
  hoy,
}

/// Lee las fotos de un ticket de compra, lo compara con la lista de la compra y,
/// tras la revisión del usuario, guarda precios y la lista «Del ticket». Con el
/// ticket de la compra de hoy también propone qué meter en Mi nevera.
class TicketScreen extends StatefulWidget {
  const TicketScreen({super.key, required this.services, this.revision, this.compraDeHoy = false});

  final AppServices services;

  /// Ticket ya leído con el que abrir la revisión. Solo para tests.
  final Ticket? revision;

  /// Empieza en «Compra de hoy».
  final bool compraDeHoy;

  @override
  State<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends State<TicketScreen> {
  final _picker = ImagePicker();
  final List<XFile> _fotos = [];
  late _Modo _modo = widget.compraDeHoy ? _Modo.hoy : _Modo.anterior;
  bool _leyendo = false;
  bool _guardando = false;
  String? _error;

  Ticket? _ticket;
  List<TicketReviewLine> _lineas = [];
  List<FridgeEntry> _nevera = [];
  List<ShoppingListItem> _pendientes = [];
  List<InventoryItem> _inventario = [];

  /// Día de la compra, AAAA-MM-DD. null = no se ha leído: hay que elegirlo antes de guardar.
  String? _fecha;

  /// Los productos de este ticket ya se sumaron a Mi nevera.
  bool _repetido = false;
  List<HomeUser> _personas = [];
  String? _comprador;

  @override
  void initState() {
    super.initState();
    final t = widget.revision;
    if (t != null) _abrirRevision(t, const [], const [], const {});
  }

  /// Prepara la revisión de un ticket leído.
  Future<void> _abrirRevision(
    Ticket ticket,
    List<ShoppingListItem> pendientes,
    List<InventoryItem> inventario,
    Map<String, String> enlaces,
  ) async {
    final hogar = widget.services.hogar;
    final lineas = TicketService.revisar(ticket, pendientes, inventario: inventario, enlaces: enlaces);
    final nevera =
        _modo == _Modo.hoy ? await TicketService(widget.services.db).proponerNevera(lineas) : <FridgeEntry>[];
    final personas = await hogar.personas();
    final actual = await hogar.actual();
    final fecha = TicketService.fechaValida(ticket.fecha, hoy: DateTime.now());
    final repetido = await _yaEntro(ticket, fecha);
    if (!mounted) return;
    setState(() {
      _pendientes = pendientes;
      _inventario = inventario;
      _lineas = lineas;
      _nevera = nevera;
      _personas = personas;
      _comprador = actual?.id;
      _fecha = fecha;
      _repetido = repetido;
      _ticket = ticket;
    });
  }

  Future<bool> _yaEntro(Ticket t, String? fecha) async =>
      fecha != null &&
      await TicketService(widget.services.db).yaEntro(fecha: fecha, comercio: t.comercio, lineas: t.lineas);

  /// Devuelve true si se ha elegido una fecha.
  Future<bool> _elegirFecha() async {
    final hoy = DateTime.now();
    final elegida = await showDatePicker(
      context: context,
      helpText: 'Fecha del ticket',
      initialDate: _fecha == null ? hoy : DateTime.parse(_fecha!),
      firstDate: DateTime(2000),
      lastDate: hoy,
    );
    if (elegida == null) return false;
    final fecha = TicketService.diaIso(elegida);
    final repetido = await _yaEntro(_ticket!, fecha);
    if (!mounted) return false;
    setState(() {
      _fecha = fecha;
      _repetido = repetido;
    });
    return true;
  }

  /// Las fotos tal como se enviaron a leer: son las que se guardan con el ticket.
  List<Uint8List> _fotosLeidas = [];

  Future<void> _hacerFoto() async {
    if (_fotos.length >= TicketClient.maxFotos) return;
    final foto = await _picker.pickImage(source: ImageSource.camera);
    if (foto == null) return;
    setState(() {
      _fotos.add(foto);
      _error = null;
    });
  }

  Future<void> _elegirGaleria() async {
    final restantes = TicketClient.maxFotos - _fotos.length;
    if (restantes <= 0) return;
    // pickMultiImage no admite un límite de 1: con un solo hueco se elige una foto suelta.
    final elegidas = restantes == 1
        ? [await _picker.pickImage(source: ImageSource.gallery)].whereType<XFile>().toList()
        : await _picker.pickMultiImage(limit: restantes);
    if (elegidas.isEmpty) return;
    setState(() {
      _fotos.addAll(elegidas.take(restantes));
      _error = null;
    });
  }

  Future<void> _leer() async {
    if (_fotos.isEmpty) return;
    setState(() {
      _leyendo = true;
      _error = null;
    });
    try {
      final db = widget.services.db;
      final pendientes = (await db.listShopping()).where((i) => !i.checked).toList();
      final inventario = await db.listInventory();
      final enlaces = await db.listTicketLinks();
      final prep = widget.services.ticketPrep;
      final preparadas = <String>[];
      for (final foto in _fotos) {
        final bytes = await foto.readAsBytes();
        // La foto de la cámara es grande: se reduce fuera del hilo de la interfaz.
        preparadas.add(await _prepararEnSegundoPlano(prep, bytes));
      }
      final ticket = await widget.services.tickets.read(
        fotos: preparadas,
        lista: pendientes,
        productos: inventario,
      );
      if (ticket.lineas.isEmpty) {
        _error = ticket.warnings.contains('no_es_ticket')
            ? 'Las fotos no parecen un ticket de compra.'
            : 'No se ha podido leer ningún artículo. Prueba con fotos más nítidas.';
      } else {
        _fotosLeidas = [for (final f in preparadas) base64Decode(f)];
        await _abrirRevision(ticket, pendientes, inventario, enlaces);
      }
    } on VisionException catch (e) {
      _error = e.codigo == 'limite' ? 'Has alcanzado el límite de tickets de hoy.' : mensajeError(e.codigo);
    } on FormatException {
      _error = 'Una de las imágenes no se puede leer. Quítala y prueba de nuevo.';
    } catch (e, pila) {
      // Queda en el registro del móvil (adb logcat, etiqueta «flutter») para diagnosticar.
      debugPrint('[ticket] error al leer: $e\n$pila');
      _error = 'No se ha podido leer el ticket. Reintenta.';
    }
    if (mounted) setState(() => _leyendo = false);
  }

  /// Reduce una foto fuera del hilo de la interfaz y la devuelve en base64.
  /// Es estática a propósito: así lo que se envía al otro hilo es solo [prep] y [bytes].
  /// Desde un método de la pantalla se enviaría también la pantalla, y eso falla.
  static Future<String> _prepararEnSegundoPlano(ImagePrepService prep, Uint8List bytes) =>
      Isolate.run(() => prep.prepare(bytes).base64);

  /// Las unidades entran en Mi nevera: compra de hoy que no se había guardado ya.
  bool get _llenaNevera => _modo == _Modo.hoy && !_repetido;

  Future<void> _guardar() async {
    // Sin fecha no se guarda: con la de hoy, el gasto y los precios quedarían mal.
    if (_fecha == null && !await _elegirFecha()) return;
    if (!mounted) return;
    var llenar = _llenaNevera;
    if (llenar && TicketService.esAntiguo(_fecha!, hoy: DateTime.now())) {
      final sumar = await _confirmarAntiguo();
      if (sumar == null || !mounted) return;
      llenar = sumar;
    }
    setState(() => _guardando = true);
    final r = await TicketService(widget.services.db).guardar(
      lineas: _lineas,
      comercio: _ticket?.comercio,
      now: DateTime.now(),
      nevera: llenar ? _nevera : null,
      fecha: _fecha,
      comprador: _comprador,
      totalImpreso: _ticket?.total,
      fotos: _fotosLeidas,
      almacenFotos: widget.services.ticketPhotos,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text([
        '${r.precios} precios guardados',
        if (r.nevera > 0) '${r.nevera} productos en Mi nevera',
        if (r.extras > 0) '${r.extras} en «Del ticket»',
      ].join(' · ')),
    ));
    Navigator.of(context).pop();
  }

  /// Un ticket de hace días como «Compra de hoy»: true = sumar a Mi nevera, false = solo
  /// precios, null = no guardar todavía.
  Future<bool?> _confirmarAntiguo() => showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Este ticket no es reciente'),
          content: Text(
            'Es del ${_fechaCorta(_fecha!)}. Si lo sumas, Mi nevera tendrá productos que quizá ya os habéis comido.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(d).pop(), child: const Text('Volver')),
            TextButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Sumar a Mi nevera')),
            FilledButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Solo precios')),
          ],
        ),
      );

  /// Relaciona a mano un artículo del ticket con un producto de la lista.
  Future<void> _relacionar(TicketReviewLine linea) async {
    final elegido = await showModalBottomSheet<ShoppingListItem>(
      context: context,
      builder: (hoja) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('«${linea.linea.texto}» era de mi lista:'),
              dense: true,
            ),
            for (final p in _pendientes)
              ListTile(
                title: Text(p.displayName),
                onTap: () => Navigator.of(hoja).pop(p),
              ),
          ],
        ),
      ),
    );
    if (elegido != null) setState(() => linea.enLista = elegido);
  }

  /// Elige a qué producto de Mi nevera se asignan la cantidad y el precio de una línea.
  /// Primero salen los que tienen el mismo nombre.
  Future<void> _elegirProducto(TicketReviewLine linea) async {
    final nombre = normalizeKey(linea.linea.nombre);
    final parecidos = _inventario.where((i) => nameKeyOf(i.key) == nombre).toList();
    final resto = _inventario.where((i) => nameKeyOf(i.key) != nombre).toList()
      ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    final elegido = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (hoja) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(hoja).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                dense: true,
                title: Text('«${linea.linea.texto}» es en casa:'),
                subtitle: const Text('La cantidad y el precio se apuntan a ese producto.'),
              ),
              ListTile(
                leading: const Icon(Icons.add_circle_outline),
                title: const Text('Un producto nuevo'),
                onTap: () => Navigator.of(hoja).pop(_productoNuevo),
              ),
              for (final p in [...parecidos, ...resto])
                ListTile(
                  leading: ProductPhoto(item: p, almacen: widget.services.productPhotos?.fotos),
                  selected: p.key == linea.producto?.key,
                  trailing: p.key == linea.producto?.key ? const Icon(Icons.check) : null,
                  title: Text(_nombreProducto(p)),
                  subtitle: p.quantity == null ? null : Text('Tienes ${p.quantity} ${p.unit ?? 'ud'}'),
                  onTap: () => Navigator.of(hoja).pop(p),
                ),
            ],
          ),
        ),
      ),
    );
    if (elegido == null) return;
    linea.elegirProducto(elegido is InventoryItem ? elegido : null);
    final i = _lineas.indexOf(linea);
    if (_modo == _Modo.hoy) {
      final entrada = await TicketService(widget.services.db).entradaNevera(linea, i);
      final j = _nevera.indexWhere((e) => e.linea == i);
      if (j >= 0) _nevera[j] = entrada;
    }
    if (mounted) setState(() {});
  }

  static String _nombreProducto(InventoryItem p) =>
      [p.displayName, if (p.brand != null) p.brand!, if (p.detail != null) p.detail!].join(' · ');

  /// Lo que se dice de la línea respecto a Mi nevera, debajo de cada artículo.
  Widget _textoProducto(TicketReviewLine l) {
    final p = l.producto;
    final texto = p == null
        ? (_inventario.isEmpty ? null : 'No lo tenías en casa')
        : l.productoDudoso
            ? '¿Es tu ${_nombreProducto(p)}? Toca para elegir'
            : 'Va a tu ${_nombreProducto(p)}';
    if (texto == null) return const SizedBox.shrink();
    return InkWell(
      onTap: () => _elegirProducto(l),
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          children: [
            if (p?.photo != null) ...[
              ProductPhoto(item: p!, almacen: widget.services.productPhotos?.fotos, lado: 36),
              const SizedBox(width: 6),
            ],
            Icon(
              l.productoDudoso ? Icons.help_outline : Icons.kitchen_outlined,
              size: 16,
              color: l.productoDudoso ? Colors.orange : null,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                texto,
                style: TextStyle(
                  fontSize: 12,
                  color: l.productoDudoso ? Colors.orange.shade800 : null,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Cambia nombre, familia, sitio o cantidad de lo que va a entrar en Mi nevera.
  Future<void> _editarNevera(FridgeEntry e) async {
    final nombre = TextEditingController(text: e.nombre);
    var categoria = e.categoria;
    var ubicacion = e.ubicacion;
    var cantidad = e.cantidad;
    final aceptado = await showDialog<bool>(
      context: context,
      builder: (dialogo) => StatefulBuilder(
        builder: (_, actualizar) => AlertDialog(
          title: const Text('Producto para Mi nevera'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nombre,
                  decoration: const InputDecoration(labelText: 'Nombre'),
                  textCapitalization: TextCapitalization.sentences,
                ),
                DropdownButtonFormField<String>(
                  initialValue: kCategorias.containsKey(categoria) ? categoria : 'otros',
                  decoration: const InputDecoration(labelText: 'Familia'),
                  items: [
                    for (final c in kCategorias.entries) DropdownMenuItem(value: c.key, child: Text(c.value)),
                  ],
                  onChanged: (v) => categoria = v ?? categoria,
                ),
                DropdownButtonFormField<String>(
                  initialValue: kUbicaciones.containsKey(ubicacion) ? ubicacion : 'despensa',
                  decoration: const InputDecoration(labelText: 'Dónde se guarda'),
                  items: [
                    for (final u in kUbicaciones.entries) DropdownMenuItem(value: u.key, child: Text(u.value)),
                  ],
                  onChanged: (v) => ubicacion = v ?? ubicacion,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(child: Text('Cantidad')),
                    IconButton(
                      tooltip: 'Menos',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: cantidad > 1 ? () => actualizar(() => cantidad--) : null,
                    ),
                    Text('$cantidad'),
                    IconButton(
                      tooltip: 'Más',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: cantidad < 99 ? () => actualizar(() => cantidad++) : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogo).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(dialogo).pop(true), child: const Text('Aceptar')),
          ],
        ),
      ),
    );
    final nuevoNombre = nombre.text.trim();
    nombre.dispose();
    if (aceptado != true || nuevoNombre.isEmpty) return;
    setState(() {
      e.nombre = nuevoNombre;
      e.categoria = categoria;
      e.ubicacion = ubicacion;
      e.cantidad = cantidad;
      e.incluir = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ticket de compra')),
      body: _ticket == null ? _vistaCaptura() : _vistaRevision(_ticket!),
    );
  }

  // ------------------------------------------------------------------ captura

  Widget _vistaCaptura() {
    final lleno = _fotos.length >= TicketClient.maxFotos;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SegmentedButton<_Modo>(
          segments: const [
            ButtonSegment(value: _Modo.anterior, icon: Icon(Icons.history), label: Text('Ticket anterior')),
            ButtonSegment(value: _Modo.hoy, icon: Icon(Icons.kitchen), label: Text('Compra de hoy')),
          ],
          selected: {_modo},
          onSelectionChanged: _leyendo ? null : (s) => setState(() => _modo = s.first),
        ),
        const SizedBox(height: 12),
        Text(
          _modo == _Modo.anterior
              ? 'Ticket de una compra anterior: se leen los precios y se ponen en tu lista de la compra '
                  'para ver cuánto costará. No se marca nada como comprado ni se toca la nevera.'
              : 'Ticket de la compra que acabas de hacer: además de los precios, te propone qué meter '
                  'en Mi nevera. Lo revisas y lo cambias antes de guardar.',
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _leyendo || lleno ? null : _hacerFoto,
                icon: const Icon(Icons.photo_camera),
                label: const Text('Hacer foto'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _leyendo || lleno ? null : _elegirGaleria,
                icon: const Icon(Icons.photo_library),
                label: const Text('Galería'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_fotos.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'Si el ticket es largo, haz varias fotos de arriba abajo, en orden y repitiendo '
              'un par de líneas entre una y otra. Hasta 6 fotos del mismo ticket.',
              textAlign: TextAlign.center,
            ),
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
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _fotos.isEmpty || _leyendo ? null : _leer,
          child: _leyendo
              ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_fotos.length <= 1 ? 'Leer el ticket' : 'Leer el ticket (${_fotos.length} fotos)'),
        ),
        if (_leyendo)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Leyendo el ticket… suele tardar menos de un minuto.', textAlign: TextAlign.center),
          ),
        const SizedBox(height: 16),
        const Text(
          'Las fotos y los nombres de tu lista y de tus productos se envían a un servicio de IA para leer el ticket. '
          'No se guardan en el servidor. Al guardar el ticket, sus fotos se quedan en tu móvil, en «Gastos».',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }

  Widget _miniatura(int indice) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(File(_fotos[indice].path), fit: BoxFit.cover),
        ),
        Positioned(
          left: 4,
          bottom: 4,
          child: CircleAvatar(radius: 11, child: Text('${indice + 1}', style: const TextStyle(fontSize: 12))),
        ),
        Positioned(
          top: 2,
          right: 2,
          child: InkWell(
            onTap: _leyendo ? null : () => setState(() => _fotos.removeAt(indice)),
            child: const CircleAvatar(radius: 12, child: Icon(Icons.close, size: 14)),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------------- revisión

  Widget _vistaRevision(Ticket ticket) {
    final deLaLista = _lineas.where((l) => l.enLista != null).toList();
    final extras = _lineas.where((l) => l.enLista == null).toList();
    final sinComprar = TicketService.noComprados(_lineas, _pendientes);
    final total = ticket.total ?? ticket.sumaLineas;
    // Si la suma de lo leído no cuadra con el total impreso, falta o sobra alguna línea.
    final descuadre = ticket.total != null && (ticket.total! - ticket.sumaLineas).abs() > 0.05;
    final paraNevera = _nevera.where((e) => e.incluir).length;
    final dudosos = _lineas.where((l) => l.productoDudoso).length;

    return Column(
      children: [
        Expanded(
          child: ListView(
            children: [
              ListTile(
                leading: const Icon(Icons.receipt_long),
                title: Text(ticket.comercio ?? 'Ticket'),
                subtitle: Text('${_lineas.length} artículos · ${euros(total)}'),
              ),
              ListTile(
                leading: const Icon(Icons.event),
                title: Text(_fecha == null ? 'Elige la fecha del ticket' : 'Fecha: ${_fechaCorta(_fecha!)}'),
                subtitle: _fecha == null
                    ? Text(
                        'No se ha podido leer. Hace falta para guardar.',
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      )
                    : const Text('Toca para cambiarla'),
                trailing: const Icon(Icons.edit_calendar),
                onTap: _guardando ? null : _elegirFecha,
              ),
              if (_personas.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: const Text('Quién ha comprado'),
                  trailing: DropdownButton<String>(
                    value: _comprador,
                    onChanged: (v) => setState(() => _comprador = v),
                    items: [for (final p in _personas) DropdownMenuItem(value: p.id, child: Text(p.name))],
                  ),
                ),
              if (_modo == _Modo.hoy && _repetido)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Los productos de este ticket ya están sumados en Mi nevera. '
                    'Si lo guardas, no se suman otra vez.',
                    style: TextStyle(color: Colors.orange.shade800, fontSize: 13),
                  ),
                ),
              if (descuadre || ticket.warnings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    [
                      if (ticket.warnings.contains('ticket_parcial')) 'El ticket parece cortado.',
                      if (ticket.warnings.contains('imagen_borrosa')) 'Hay partes que no se leen bien.',
                      if (descuadre)
                        'Los artículos leídos suman ${euros(ticket.sumaLineas)} y el ticket dice ${euros(ticket.total!)}: '
                            'puede faltar o estar repetida alguna línea.',
                    ].join(' '),
                    style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13),
                  ),
                ),
              if (dudosos > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    dudosos == 1
                        ? 'Hay 1 artículo sin marca que puede ser de varios productos tuyos: '
                            'comprueba el que tiene el signo de interrogación.'
                        : 'Hay $dudosos artículos sin marca que pueden ser de varios productos tuyos: '
                            'comprueba los que tienen el signo de interrogación.',
                    style: TextStyle(color: Colors.orange.shade800, fontSize: 13),
                  ),
                ),
              _cabecera('Estaban en tu lista (${deLaLista.length})'),
              if (deLaLista.isEmpty)
                const ListTile(dense: true, title: Text('Ningún artículo coincide con tu lista.')),
              for (final l in deLaLista) _filaDeLaLista(l),
              _cabecera('No estaban en tu lista (${extras.length})'),
              if (extras.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text('Los marcados se guardan en la lista «Del ticket».', style: TextStyle(fontSize: 12)),
                ),
              for (final l in extras) _filaExtra(l),
              if (sinComprar.isNotEmpty) ...[
                _cabecera('De tu lista, no están en el ticket (${sinComprar.length})'),
                for (final p in sinComprar)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.remove_shopping_cart_outlined),
                    title: Text(p.displayName),
                  ),
              ],
              if (_llenaNevera) ...[
                const Divider(height: 32),
                _cabecera('Se añadirá a Mi nevera ($paraNevera de ${_nevera.length})'),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    'Desmarca lo que no quieras guardar y toca el lápiz para cambiar nombre, familia, sitio o cantidad.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                for (final e in _nevera) _filaNevera(e),
              ],
            ],
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                TextButton(
                  onPressed: _guardando ? null : () => setState(() => _ticket = null),
                  child: const Text('Volver a las fotos'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _guardando ? null : _guardar,
                    child: Text(_llenaNevera ? 'Guardar y llenar la nevera' : 'Guardar precios'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _cabecera(String texto) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(texto, style: const TextStyle(fontWeight: FontWeight.bold)),
      );

  Widget _filaDeLaLista(TicketReviewLine l) {
    return ListTile(
      leading: Icon(
        l.linea.relacionDudosa ? Icons.help_outline : Icons.check_circle_outline,
        color: l.linea.relacionDudosa ? Colors.orange : Colors.green,
      ),
      title: Text(l.enLista!.displayName),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_detalleLinea(l, dudosa: l.linea.relacionDudosa)),
          _textoProducto(l),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(euros(l.linea.importe)),
          IconButton(
            tooltip: 'No es este producto',
            icon: const Icon(Icons.link_off),
            onPressed: () => setState(() => l.enLista = null),
          ),
        ],
      ),
    );
  }

  Widget _filaExtra(TicketReviewLine l) {
    return CheckboxListTile(
      value: l.guardarExtra,
      controlAffinity: ListTileControlAffinity.leading,
      onChanged: (v) => setState(() => l.guardarExtra = v ?? false),
      title: Text(_mayuscula(l.linea.nombre)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_detalleLinea(l)),
          _textoProducto(l),
        ],
      ),
      secondary: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(euros(l.linea.importe)),
          if (_pendientes.isNotEmpty)
            IconButton(
              tooltip: 'Era de mi lista',
              icon: const Icon(Icons.link),
              onPressed: () => _relacionar(l),
            ),
        ],
      ),
    );
  }

  Widget _filaNevera(FridgeEntry e) {
    return CheckboxListTile(
      value: e.incluir,
      controlAffinity: ListTileControlAffinity.leading,
      onChanged: (v) => setState(() => e.incluir = v ?? false),
      title: Text(e.nombre),
      subtitle: Text([
        nombreCategoria(e.categoria),
        kUbicaciones[e.ubicacion] ?? e.ubicacion,
        if (e.reponeExistente) '+${e.cantidad} a lo que tenías' else '${e.cantidad} ud',
      ].join(' · ')),
      secondary: IconButton(
        tooltip: 'Cambiar',
        icon: const Icon(Icons.edit_outlined),
        onPressed: () => _editarNevera(e),
      ),
    );
  }

  static String _detalleLinea(TicketReviewLine l, {bool dudosa = false}) => [
        l.linea.texto,
        if (l.linea.cantidad > 1) '${l.linea.cantidad} ud',
        if (l.linea.pesoKg != null) '${l.linea.pesoKg!.toStringAsFixed(3).replaceAll('.', ',')} kg',
        if (l.linea.precioKg != null) '${euros(l.linea.precioKg!)}/kg',
        if (dudosa) 'relación dudosa',
      ].join(' · ');

  static String _mayuscula(String t) => t.isEmpty ? t : '${t[0].toUpperCase()}${t.substring(1)}';

  /// "2026-12-05" → "05/12/2026".
  static String _fechaCorta(String iso) {
    final p = iso.split('-');
    return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : iso;
  }
}
