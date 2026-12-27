import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/ticket.dart';
import '../services/gastos_service.dart';
import '../utils/format_money.dart';

/// Un ticket guardado: sus fotos y sus líneas. Se puede borrar y corregir cada línea.
/// Devuelve true al cerrarse si se ha borrado.
class TicketDetailScreen extends StatefulWidget {
  const TicketDetailScreen({super.key, required this.services, required this.ticket, this.nombres = const {}});

  final AppServices services;
  final SavedTicket ticket;

  /// Clave de producto → nombre de Mi nevera.
  final Map<String, String> nombres;

  @override
  State<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends State<TicketDetailScreen> {
  List<Purchase>? _lineas;
  String? _comprador;

  late SavedTicket _t = widget.ticket;

  @override
  void dispose() {
    widget.services.casa?.cambios.removeListener(_alRecibir);
    super.dispose();
  }

  /// Han podido llegar sus fotos.
  Future<void> _alRecibir() async {
    final ticket = await widget.services.db.findTicket(_t.id);
    if (mounted && ticket != null) setState(() => _t = ticket);
  }

  @override
  void initState() {
    super.initState();
    widget.services.casa?.cambios.addListener(_alRecibir);
    widget.services.db.listTicketPurchases(_t.id).then((l) {
      if (mounted) setState(() => _lineas = l);
    });
    widget.services.hogar.personas(todas: true).then((personas) {
      for (final p in personas) {
        if (p.id == _t.userId && mounted) setState(() => _comprador = p.name);
      }
    });
  }

  Future<void> _corregir(Purchase c) async {
    final nuevo = await showDialog<({int unidades, double importe})>(
      context: context,
      builder: (_) => _CorregirLinea(
        nombre: widget.nombres[c.productKey] ?? GastosService.nombreDeCompra(c),
        compra: c,
      ),
    );
    if (nuevo == null) return;
    final db = widget.services.db;
    await db.correctPurchase(c.id, quantity: nuevo.unidades, amount: nuevo.importe);
    final lineas = await db.listTicketPurchases(_t.id);
    final ticket = await db.findTicket(_t.id);
    if (!mounted) return;
    setState(() {
      _lineas = lineas;
      _t = ticket ?? _t;
    });
  }

  Future<void> _borrar() async {
    final si = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        title: const Text('¿Borrar este ticket?'),
        content: const Text(
          'Se borran sus fotos y sus compras de los gastos. '
          'Los precios guardados y Mi nevera no cambian. No se puede deshacer.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogo).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(dialogo).pop(true), child: const Text('Borrar')),
        ],
      ),
    );
    if (si != true) return;
    await widget.services.db.deleteTicket(_t.id);
    await widget.services.ticketPhotos?.delete(_t.id);
    if (mounted) Navigator.of(context).pop(true);
  }

  void _verFoto(int inicial) {
    final almacen = widget.services.ticketPhotos;
    if (almacen == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: PageView(
          controller: PageController(initialPage: inicial),
          children: [
            for (final f in _t.photos)
              InteractiveViewer(
                maxScale: 5,
                child: Center(child: Image.file(almacen.file(_t.id, f))),
              ),
          ],
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final almacen = widget.services.ticketPhotos;
    final lineas = _lineas;
    final diferencia = _t.printedTotal == null ? 0.0 : (_t.printedTotal! - _t.total).abs();
    return Scaffold(
      appBar: AppBar(
        title: Text(_t.store ?? 'Ticket'),
        actions: [
          IconButton(tooltip: 'Borrar ticket', icon: const Icon(Icons.delete_outline), onPressed: _borrar),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: tema.colorScheme.primaryContainer,
            child: ListTile(
              title: Text(
                euros(_t.total),
                style: tema.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              subtitle: Text([
                _fechaLarga(_t.date),
                '${_t.lineCount} ${_t.lineCount == 1 ? 'artículo' : 'artículos'}',
                if (_comprador != null) 'compra de $_comprador',
                if (diferencia >= 0.01) 'en el ticket pone ${euros(_t.printedTotal!)}',
              ].join(' · ')),
            ),
          ),
          if (_t.photos.isEmpty && widget.services.casa?.sesion != null)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text('Si este ticket tiene fotos, saldrán aquí cuando lleguen.'),
            ),
          if (_t.photos.isNotEmpty && almacen != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _t.photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => GestureDetector(
                  onTap: () => _verFoto(i),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      almacen.file(_t.id, _t.photos[i]),
                      width: 90,
                      height: 120,
                      fit: BoxFit.cover,
                      cacheWidth: 270,
                      errorBuilder: (_, _, _) => const SizedBox(
                        width: 90,
                        child: Center(child: Icon(Icons.broken_image_outlined)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text('Toca una línea para corregir su importe.', style: tema.textTheme.bodySmall),
          if (lineas == null)
            const Center(child: CircularProgressIndicator())
          else
            for (final c in lineas)
              ListTile(
                contentPadding: EdgeInsets.zero,
                onTap: () => _corregir(c),
                title: Text(widget.nombres[c.productKey] ?? GastosService.nombreDeCompra(c)),
                subtitle: Text(c.text),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(euros(c.amount), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      c.weightKg != null
                          ? '${c.weightKg!.toStringAsFixed(3).replaceAll('.', ',')} kg'
                          : '${c.quantity} × ${euros(c.unitPrice)}',
                      style: tema.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// Unidades e importe total de una línea; enseña a cuánto sale cada unidad.
class _CorregirLinea extends StatefulWidget {
  const _CorregirLinea({required this.nombre, required this.compra});

  final String nombre;
  final Purchase compra;

  @override
  State<_CorregirLinea> createState() => _CorregirLineaState();
}

class _CorregirLineaState extends State<_CorregirLinea> {
  late int _unidades = widget.compra.quantity < 1 ? 1 : widget.compra.quantity;
  late final _importe =
      TextEditingController(text: widget.compra.amount.toStringAsFixed(2).replaceAll('.', ','));

  @override
  void dispose() {
    _importe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final importe = leerPrecio(_importe.text);
    return AlertDialog(
      title: Text(widget.nombre),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Menos',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: _unidades <= 1 ? null : () => setState(() => _unidades--),
              ),
              Text('$_unidades ud'),
              IconButton(
                tooltip: 'Más',
                icon: const Icon(Icons.add_circle_outline),
                onPressed: _unidades >= 99 ? null : () => setState(() => _unidades++),
              ),
            ],
          ),
          TextField(
            controller: _importe,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Importe total', suffixText: '€'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Text(importe == null ? 'Escribe lo que pagaste en total.' : 'Sale a ${euros(importe / _unidades)} la unidad.'),
          const SizedBox(height: 8),
          Text('Mi nevera no cambia.', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton(
          onPressed: importe == null
              ? null
              : () => Navigator.of(context).pop((unidades: _unidades, importe: importe)),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

const _meses = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

String _fechaLarga(String dia) {
  final d = DateTime.tryParse(dia);
  return d == null ? dia : '${d.day} de ${_meses[d.month - 1]} de ${d.year}';
}
