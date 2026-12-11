import '../models/ticket.dart';

/// Cómo se agrupa el gasto.
enum Periodo { semana, mes, anio }

const _meses = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
  'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];
const _mesesCortos = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];

/// Un tramo de tiempo: una semana (de lunes a domingo), un mes o un año.
/// [inicio] incluido, [fin] excluido; ambos a medianoche en UTC.
class Tramo {
  const Tramo(this.periodo, this.inicio, this.fin);

  final Periodo periodo;
  final DateTime inicio;
  final DateTime fin;

  /// El tramo que contiene [dia].
  factory Tramo.de(Periodo periodo, DateTime dia) {
    final d = DateTime.utc(dia.year, dia.month, dia.day);
    switch (periodo) {
      case Periodo.semana:
        final lunes = d.subtract(Duration(days: d.weekday - 1));
        return Tramo(periodo, lunes, DateTime.utc(lunes.year, lunes.month, lunes.day + 7));
      case Periodo.mes:
        return Tramo(periodo, DateTime.utc(d.year, d.month), DateTime.utc(d.year, d.month + 1));
      case Periodo.anio:
        return Tramo(periodo, DateTime.utc(d.year), DateTime.utc(d.year + 1));
    }
  }

  Tramo get anterior => Tramo.de(periodo, inicio.subtract(const Duration(days: 1)));
  Tramo get siguiente => Tramo.de(periodo, fin);

  /// Primer y último día, AAAA-MM-DD, como se guardan las compras.
  String get desde => diaIso(inicio);
  String get hasta => diaIso(fin.subtract(const Duration(days: 1)));

  bool contiene(String dia) => dia.compareTo(desde) >= 0 && dia.compareTo(hasta) <= 0;

  /// «Semana del 7 al 13 dic», «Diciembre 2026», «2026».
  String get etiqueta {
    switch (periodo) {
      case Periodo.semana:
        final ultimo = fin.subtract(const Duration(days: 1));
        final mismoMes = inicio.month == ultimo.month;
        return mismoMes
            ? 'Semana del ${inicio.day} al ${ultimo.day} ${_mesesCortos[ultimo.month - 1]}'
            : 'Semana del ${inicio.day} ${_mesesCortos[inicio.month - 1]} al ${ultimo.day} ${_mesesCortos[ultimo.month - 1]}';
      case Periodo.mes:
        final m = _meses[inicio.month - 1];
        return '${m[0].toUpperCase()}${m.substring(1)} ${inicio.year}';
      case Periodo.anio:
        return '${inicio.year}';
    }
  }

  /// Para las barras de la gráfica: «7 dic», «dic», «2026».
  String get etiquetaCorta {
    switch (periodo) {
      case Periodo.semana:
        return '${inicio.day} ${_mesesCortos[inicio.month - 1]}';
      case Periodo.mes:
        return _mesesCortos[inicio.month - 1];
      case Periodo.anio:
        return '${inicio.year}';
    }
  }

  /// «la semana anterior», «noviembre», «2025»: para comparar con el tramo anterior.
  String get nombreParaComparar {
    switch (periodo) {
      case Periodo.semana:
        return 'la semana anterior';
      case Periodo.mes:
        return _meses[inicio.month - 1];
      case Periodo.anio:
        return '${inicio.year}';
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Tramo && other.periodo == periodo && other.inicio == inicio;

  @override
  int get hashCode => Object.hash(periodo, inicio);

  /// AAAA-MM-DD.
  static String diaIso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Lo gastado en un producto dentro de un tramo.
class GastoProducto {
  const GastoProducto({
    required this.clave,
    required this.nombre,
    required this.total,
    required this.unidades,
    required this.tickets,
    this.kilos,
  });

  final String clave;
  final String nombre;
  final double total;
  final int unidades;

  /// En cuántos tickets aparece.
  final int tickets;

  /// Kilos comprados, si todo lo de este producto va a peso.
  final double? kilos;
}

/// Lo gastado en una tienda dentro de un tramo.
class GastoTienda {
  const GastoTienda({required this.nombre, required this.total, required this.tickets});

  final String nombre;
  final double total;
  final int tickets;
}

/// Resumen del gasto de un tramo.
class ResumenGasto {
  const ResumenGasto({
    required this.tramo,
    required this.total,
    required this.tickets,
    required this.articulos,
    required this.productos,
    required this.tiendas,
    required this.compras,
  });

  final Tramo tramo;
  final double total;
  final int tickets;

  /// Unidades compradas (una por línea a peso).
  final int articulos;

  /// De más a menos gasto.
  final List<GastoProducto> productos;
  final List<GastoTienda> tiendas;

  /// Las compras del tramo, las más recientes primero.
  final List<Purchase> compras;

  double get mediaPorTicket => tickets == 0 ? 0 : total / tickets;
}

/// Gasto por semana, mes y año a partir del historial de compras. Funciones puras.
class GastosService {
  const GastosService._();

  /// Resumen de [tramo]. [nombres]: clave de producto → nombre para mostrar
  /// (los de Mi nevera); si falta, se usa el nombre de la compra y su marca.
  static ResumenGasto resumir(List<Purchase> todas, Tramo tramo, {Map<String, String> nombres = const {}}) {
    final compras = [for (final c in todas) if (tramo.contiene(c.date)) c]
      ..sort((a, b) {
        final f = b.date.compareTo(a.date);
        return f != 0 ? f : b.createdAt.compareTo(a.createdAt);
      });

    final porProducto = <String, List<Purchase>>{};
    final porTienda = <String, List<Purchase>>{};
    final nombreTienda = <String, String>{};
    for (final c in compras) {
      porProducto.putIfAbsent(c.productKey, () => []).add(c);
      final tienda = (c.store ?? '').trim();
      final claveTienda = tienda.isEmpty ? '' : claveDeTienda(tienda);
      nombreTienda.putIfAbsent(claveTienda, () => tienda.isEmpty ? 'Sin tienda' : tienda);
      porTienda.putIfAbsent(claveTienda, () => []).add(c);
    }

    final productos = [
      for (final MapEntry(key: clave, value: cs) in porProducto.entries)
        GastoProducto(
          clave: clave,
          nombre: nombres[clave] ?? nombreDeCompra(cs.first),
          total: _suma(cs),
          unidades: cs.fold(0, (n, c) => n + c.quantity),
          tickets: cs.map(idTicketDe).toSet().length,
          kilos: cs.every((c) => c.weightKg != null) ? cs.fold<double>(0, (k, c) => k + c.weightKg!) : null,
        ),
    ]..sort((a, b) {
        final t = b.total.compareTo(a.total);
        return t != 0 ? t : a.nombre.compareTo(b.nombre);
      });

    final tiendas = [
      for (final MapEntry(key: clave, value: cs) in porTienda.entries)
        GastoTienda(nombre: nombreTienda[clave]!, total: _suma(cs), tickets: cs.map(idTicketDe).toSet().length),
    ]..sort((a, b) => b.total.compareTo(a.total));

    return ResumenGasto(
      tramo: tramo,
      total: _suma(compras),
      tickets: compras.map(idTicketDe).toSet().length,
      articulos: compras.fold(0, (n, c) => n + c.quantity),
      productos: productos,
      tiendas: tiendas,
      compras: compras,
    );
  }

  /// Total de los [n] tramos que acaban en [ultimo] (el más antiguo primero), para la gráfica.
  static List<({Tramo tramo, double total})> serie(List<Purchase> todas, Tramo ultimo, {int n = 6}) {
    final tramos = <Tramo>[ultimo];
    while (tramos.length < n) {
      tramos.insert(0, tramos.first.anterior);
    }
    return [
      for (final t in tramos) (tramo: t, total: _suma([for (final c in todas) if (t.contiene(c.date)) c])),
    ];
  }

  /// Variación respecto a [anterior], en tanto por uno. null si antes no se gastó nada.
  static double? variacion(double actual, double anterior) => anterior <= 0 ? null : (actual - anterior) / anterior;

  /// Las compras como hoja de cálculo (CSV con «;» y coma decimal, como lo abre Excel en España).
  static String csv(List<Purchase> compras, {Map<String, String> nombres = const {}}) {
    String celda(String? v) {
      final t = (v ?? '').replaceAll('"', '""');
      return t.contains(RegExp(r'[;"\n]')) ? '"$t"' : t;
    }

    String numero(double? v, [int decimales = 2]) => v == null ? '' : v.toStringAsFixed(decimales).replaceAll('.', ',');

    final filas = <String>[
      'Fecha;Tienda;Producto;Marca;Texto del ticket;Unidades;Kilos;Precio unidad;Importe',
      for (final c in compras)
        [
          c.date,
          celda(c.store),
          celda(nombres[c.productKey] ?? nombreDeCompra(c, conMarca: false)),
          celda(c.brand),
          celda(c.text),
          '${c.quantity}',
          numero(c.weightKg, 3),
          numero(c.unitPrice),
          numero(c.amount),
        ].join(';'),
    ];
    return '${filas.join('\r\n')}\r\n';
  }

  /// Nombre legible de una compra cuyo producto no está en Mi nevera: «Leche · Pascual».
  static String nombreDeCompra(Purchase c, {bool conMarca = true}) {
    final base = c.nameKey.isEmpty ? c.text : c.nameKey;
    final nombre = base.isEmpty ? base : '${base[0].toUpperCase()}${base.substring(1)}';
    final marca = c.brand?.trim() ?? '';
    return conMarca && marca.isNotEmpty ? '$nombre · $marca' : nombre;
  }

  /// A qué ticket pertenece una compra. Las guardadas antes de la v7 no tienen ticket:
  /// cuentan como uno por día y tienda.
  static String idTicketDe(Purchase c) => c.ticketId ?? '${c.date}|${claveDeTienda(c.store ?? '')}';

  /// «MERCADONA, S.A.» y «Mercadona» cuentan como la misma tienda.
  static String claveDeTienda(String t) => t
      .toLowerCase()
      .replaceAll(RegExp(r'\bs\.?\s?a\.?(\s?u\.?)?$'), '')
      .replaceAll(RegExp(r'[^a-z0-9ñáéíóúü]+'), ' ')
      .trim();

  static double _suma(List<Purchase> cs) => cs.fold(0.0, (s, c) => s + c.amount);
}
