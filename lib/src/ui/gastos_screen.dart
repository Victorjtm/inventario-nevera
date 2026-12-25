import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_services.dart';
import '../models/ticket.dart';
import '../services/gastos_service.dart';
import '../utils/format_money.dart';
import 'ticket_detail_screen.dart';

/// Qué se ve debajo del resumen.
enum _Vista { productos, tickets, tabla }

/// Gastos: cuánto se ha gastado por semana, mes o año, en qué productos, en qué
/// tiendas y en qué tickets. También exporta las compras como hoja de cálculo.
class GastosScreen extends StatefulWidget {
  const GastosScreen({super.key, required this.services, this.hoy});

  final AppServices services;

  /// Para tests; si no, la fecha de hoy.
  final DateTime? hoy;

  @override
  State<GastosScreen> createState() => _GastosScreenState();
}

class _GastosScreenState extends State<GastosScreen> {
  late final DateTime _hoy = widget.hoy ?? DateTime.now();
  late Tramo _tramo = Tramo.de(Periodo.mes, _hoy);
  _Vista _vista = _Vista.productos;
  bool _cargando = true;

  List<Purchase> _compras = [];
  List<SavedTicket> _tickets = [];
  Map<String, String> _nombres = {};

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final db = widget.services.db;
    final compras = await db.listPurchasesBetween();
    final tickets = await db.listTickets();
    final inventario = await db.listInventory();
    if (!mounted) return;
    setState(() {
      _compras = compras;
      _tickets = tickets;
      _nombres = {
        for (final p in inventario)
          p.key: (p.brand ?? '').trim().isEmpty ? p.displayName : '${p.displayName} · ${p.brand!.trim()}',
      };
      _cargando = false;
    });
  }

  bool get _puedeAvanzar => !_tramo.siguiente.inicio.isAfter(DateTime.utc(_hoy.year, _hoy.month, _hoy.day));

  void _cambiarPeriodo(Periodo periodo) {
    // Al cambiar de semana a mes (o al revés) se queda en el tramo que contiene el día que se miraba.
    final referencia = _tramo.contiene(Tramo.diaIso(_hoy)) ? _hoy : _tramo.inicio;
    setState(() => _tramo = Tramo.de(periodo, referencia));
  }

  Future<void> _exportar(ResumenGasto r) async {
    if (r.compras.isEmpty) return;
    final texto = GastosService.csv(r.compras, nombres: _nombres);
    // Con BOM, Excel abre bien las tildes y la «ñ».
    final bytes = utf8.encode('﻿$texto');
    final nombre = 'gastos-${r.tramo.desde}-a-${r.tramo.hasta}.csv';
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'text/csv', name: nombre)],
        fileNameOverrides: [nombre],
        text: 'Gastos · ${r.tramo.etiqueta}',
      ));
    } catch (e) {
      debugPrint('[gastos] error al exportar: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se ha podido exportar la tabla.')));
      }
    }
  }

  Future<void> _abrirTicket(SavedTicket t) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => TicketDetailScreen(services: widget.services, ticket: t, nombres: _nombres)),
    );
    // Puede haberse borrado o corregido.
    if (mounted) _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final r = GastosService.resumir(_compras, _tramo, nombres: _nombres);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gastos'),
        actions: [
          IconButton(
            tooltip: 'Exportar como hoja de cálculo',
            icon: const Icon(Icons.table_view),
            onPressed: r.compras.isEmpty ? null : () => _exportar(r),
          ),
        ],
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _compras.isEmpty
              ? const _SinDatos()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    SegmentedButton<Periodo>(
                      segments: const [
                        ButtonSegment(value: Periodo.semana, label: Text('Semana')),
                        ButtonSegment(value: Periodo.mes, label: Text('Mes')),
                        ButtonSegment(value: Periodo.anio, label: Text('Año')),
                      ],
                      selected: {_tramo.periodo},
                      onSelectionChanged: (s) => _cambiarPeriodo(s.first),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Anterior',
                          icon: const Icon(Icons.chevron_left),
                          onPressed: () => setState(() => _tramo = _tramo.anterior),
                        ),
                        Expanded(
                          child: Text(
                            _tramo.etiqueta,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Siguiente',
                          icon: const Icon(Icons.chevron_right),
                          onPressed: _puedeAvanzar ? () => setState(() => _tramo = _tramo.siguiente) : null,
                        ),
                      ],
                    ),
                    _Total(resumen: r, anterior: GastosService.resumir(_compras, _tramo.anterior).total),
                    const SizedBox(height: 12),
                    _Barras(
                      serie: GastosService.serie(_compras, _tramo),
                      seleccionado: _tramo,
                      onTap: (t) => setState(() => _tramo = t),
                    ),
                    if (r.tiendas.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _Tiendas(tiendas: r.tiendas, total: r.total),
                    ],
                    const SizedBox(height: 16),
                    SegmentedButton<_Vista>(
                      segments: const [
                        ButtonSegment(value: _Vista.productos, icon: Icon(Icons.shopping_basket), label: Text('Productos')),
                        ButtonSegment(value: _Vista.tickets, icon: Icon(Icons.receipt_long), label: Text('Tickets')),
                        ButtonSegment(value: _Vista.tabla, icon: Icon(Icons.table_rows), label: Text('Tabla')),
                      ],
                      selected: {_vista},
                      onSelectionChanged: (s) => setState(() => _vista = s.first),
                    ),
                    const SizedBox(height: 8),
                    if (r.compras.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('No hay compras en este periodo.', textAlign: TextAlign.center),
                      )
                    else
                      switch (_vista) {
                        _Vista.productos => _Productos(resumen: r),
                        _Vista.tickets => _ListaTickets(
                            tickets: [for (final t in _tickets) if (_tramo.contiene(t.date)) t],
                            fotos: widget.services.ticketPhotos?.file,
                            onTap: _abrirTicket,
                          ),
                        _Vista.tabla => _Tabla(compras: r.compras, nombres: _nombres, total: r.total),
                      },
                  ],
                ),
    );
  }
}

class _SinDatos extends StatelessWidget {
  const _SinDatos();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.savings_outlined, size: 56),
            SizedBox(height: 12),
            Text(
              'Aún no hay tickets guardados.\nLee un ticket y guárdalo para ver aquí lo que gastas.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// El total del periodo, grande, con la comparación con el anterior.
class _Total extends StatelessWidget {
  const _Total({required this.resumen, required this.anterior});

  final ResumenGasto resumen;
  final double anterior;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final r = resumen;
    final v = GastosService.variacion(r.total, anterior);
    final masGasto = v != null && v > 0;
    final color = masGasto ? tema.colorScheme.error : Colors.green.shade700;
    return Card(
      color: tema.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              euros(r.total),
              style: tema.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: tema.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              [
                '${r.tickets} ${r.tickets == 1 ? 'ticket' : 'tickets'}',
                '${r.articulos} ${r.articulos == 1 ? 'artículo' : 'artículos'}',
                if (r.tickets > 1) 'media ${euros(r.mediaPorTicket)}',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: TextStyle(color: tema.colorScheme.onPrimaryContainer),
            ),
            if (v != null && r.total > 0) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(masGasto ? Icons.trending_up : Icons.trending_down, size: 18, color: color),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${(v.abs() * 100).round()} % ${masGasto ? 'más' : 'menos'} que ${r.tramo.anterior.nombreParaComparar}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: color, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Gráfica de barras de los últimos periodos. Tocar una barra la selecciona.
class _Barras extends StatelessWidget {
  const _Barras({required this.serie, required this.seleccionado, required this.onTap});

  final List<({Tramo tramo, double total})> serie;
  final Tramo seleccionado;
  final ValueChanged<Tramo> onTap;

  static const _alto = 110.0;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final maximo = serie.fold(0.0, (m, s) => s.total > m ? s.total : m);
    return SizedBox(
      height: _alto + 44,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final s in serie)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onTap(s.tramo),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      FittedBox(
                        child: Text(
                          s.total == 0 ? '' : s.total.round().toString(),
                          style: tema.textTheme.labelSmall,
                        ),
                      ),
                      const SizedBox(height: 2),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        height: maximo == 0 ? 2 : (s.total / maximo * _alto).clamp(2, _alto),
                        decoration: BoxDecoration(
                          color: s.tramo == seleccionado
                              ? tema.colorScheme.primary
                              : tema.colorScheme.primary.withValues(alpha: 0.3),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        child: Text(
                          s.tramo.etiquetaCorta,
                          style: tema.textTheme.labelSmall?.copyWith(
                            fontWeight: s.tramo == seleccionado ? FontWeight.bold : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Barra fina de proporción, para productos y tiendas.
class _Proporcion extends StatelessWidget {
  const _Proporcion(this.valor);

  final double valor;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(value: valor.clamp(0, 1), minHeight: 6),
    );
  }
}

class _Tiendas extends StatelessWidget {
  const _Tiendas({required this.tiendas, required this.total});

  final List<GastoTienda> tiendas;
  final double total;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Por tienda', style: Theme.of(context).textTheme.titleSmall),
            for (final t in tiendas) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: Text(t.nombre, overflow: TextOverflow.ellipsis)),
                  Text(
                    '${t.tickets} ${t.tickets == 1 ? 'ticket' : 'tickets'} · ',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(euros(t.total), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 4),
              _Proporcion(total == 0 ? 0 : t.total / total),
            ],
          ],
        ),
      ),
    );
  }
}

class _Productos extends StatelessWidget {
  const _Productos({required this.resumen});

  final ResumenGasto resumen;

  void _detalle(BuildContext context, GastoProducto p) {
    final compras = [for (final c in resumen.compras) if (c.productKey == p.clave) c];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(p.nombre, style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text('${resumen.tramo.etiqueta} · ${euros(p.total)}'),
            ),
            for (final c in compras)
              ListTile(
                dense: true,
                title: Text('${_fechaCorta(c.date)} · ${c.store ?? 'Sin tienda'}'),
                subtitle: Text(c.text),
                trailing: Text(
                  '${_cantidad(c)}  ${euros(c.amount)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maximo = resumen.productos.isEmpty ? 0.0 : resumen.productos.first.total;
    return Column(
      children: [
        for (final p in resumen.productos)
          InkWell(
            onTap: () => _detalle(context, p),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(p.nombre, overflow: TextOverflow.ellipsis)),
                      Text(euros(p.total), style: const TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      p.kilos != null ? '${_kg(p.kilos!)} kg' : '${p.unidades} ud',
                      'en ${p.tickets} ${p.tickets == 1 ? 'ticket' : 'tickets'}',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  _Proporcion(maximo == 0 ? 0 : p.total / maximo),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ListaTickets extends StatelessWidget {
  const _ListaTickets({required this.tickets, required this.fotos, required this.onTap});

  final List<SavedTicket> tickets;
  final File Function(String ticketId, String nombre)? fotos;
  final ValueChanged<SavedTicket> onTap;

  @override
  Widget build(BuildContext context) {
    if (tickets.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('Las compras de este periodo se guardaron antes de que se guardaran los tickets.',
            textAlign: TextAlign.center),
      );
    }
    return Column(
      children: [
        for (final t in tickets)
          Card(
            child: ListTile(
              leading: _Miniatura(foto: t.photos.isEmpty || fotos == null ? null : fotos!(t.id, t.photos.first)),
              title: Text(t.store ?? 'Ticket'),
              subtitle: Text('${_fechaCorta(t.date)} · ${t.lineCount} ${t.lineCount == 1 ? 'artículo' : 'artículos'}'),
              trailing: Text(euros(t.total), style: const TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => onTap(t),
            ),
          ),
      ],
    );
  }
}

class _Miniatura extends StatelessWidget {
  const _Miniatura({required this.foto});

  final File? foto;

  @override
  Widget build(BuildContext context) {
    const icono = CircleAvatar(child: Icon(Icons.receipt_long));
    if (foto == null) return icono;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.file(
        foto!,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        cacheWidth: 120,
        errorBuilder: (_, _, _) => icono,
      ),
    );
  }
}

/// Las compras del periodo como una hoja de cálculo.
class _Tabla extends StatelessWidget {
  const _Tabla({required this.compras, required this.nombres, required this.total});

  final List<Purchase> compras;
  final Map<String, String> nombres;
  final double total;

  @override
  Widget build(BuildContext context) {
    final negrita = const TextStyle(fontWeight: FontWeight.bold);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columnSpacing: 16,
        headingRowHeight: 36,
        dataRowMinHeight: 32,
        dataRowMaxHeight: 40,
        columns: const [
          DataColumn(label: Text('Fecha')),
          DataColumn(label: Text('Tienda')),
          DataColumn(label: Text('Producto')),
          DataColumn(label: Text('Cant.'), numeric: true),
          DataColumn(label: Text('Importe'), numeric: true),
        ],
        rows: [
          for (final c in compras)
            DataRow(cells: [
              DataCell(Text(_fechaCorta(c.date))),
              DataCell(Text(c.store ?? '—')),
              DataCell(ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  nombres[c.productKey] ?? GastosService.nombreDeCompra(c),
                  overflow: TextOverflow.ellipsis,
                ),
              )),
              DataCell(Text(_cantidad(c))),
              DataCell(Text(euros(c.amount))),
            ]),
          DataRow(cells: [
            DataCell(Text('Total', style: negrita)),
            const DataCell(Text('')),
            const DataCell(Text('')),
            const DataCell(Text('')),
            DataCell(Text(euros(total), style: negrita)),
          ]),
        ],
      ),
    );
  }
}

String _fechaCorta(String dia) {
  final partes = dia.split('-');
  return partes.length == 3 ? '${partes[2]}/${partes[1]}' : dia;
}

String _kg(double kg) => kg.toStringAsFixed(kg < 10 ? 2 : 1).replaceAll('.', ',');

String _cantidad(Purchase c) => c.weightKg != null ? '${_kg(c.weightKg!)} kg' : '${c.quantity} ud';
