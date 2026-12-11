import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/ticket.dart';
import '../services/gastos_service.dart';
import '../utils/format_money.dart';

/// Un ticket guardado: sus fotos y sus líneas. Se puede borrar.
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

  SavedTicket get _t => widget.ticket;

  @override
  void initState() {
    super.initState();
    widget.services.db.listTicketPurchases(_t.id).then((l) {
      if (mounted) setState(() => _lineas = l);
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
                if (diferencia >= 0.01) 'en el ticket pone ${euros(_t.printedTotal!)}',
              ].join(' · ')),
            ),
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
          if (lineas == null)
            const Center(child: CircularProgressIndicator())
          else
            for (final c in lineas)
              ListTile(
                contentPadding: EdgeInsets.zero,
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

const _meses = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

String _fechaLarga(String dia) {
  final d = DateTime.tryParse(dia);
  return d == null ? dia : '${d.day} de ${_meses[d.month - 1]} de ${d.year}';
}
