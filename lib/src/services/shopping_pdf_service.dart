import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../app_services.dart' show nombreCategoria;
import '../models/shopping_list_item.dart';

/// PDF de la lista de la compra para mandar por WhatsApp: solo lo que falta por comprar,
/// agrupado por familias, con letra grande y una casilla para ir tachando. Sin precios.
class ShoppingPdfService {
  /// [fuente] y [fuenteNegrita]: TTF (en la app, Roboto de los assets). Sin ellas se usa
  /// Helvetica, que solo cubre los caracteres occidentales básicos (vale para los tests).
  const ShoppingPdfService({this.fuente, this.fuenteNegrita});

  final ByteData? fuente;
  final ByteData? fuenteNegrita;

  /// Orden de las familias en el PDF: el del recorrido típico por el supermercado.
  static const _ordenFamilias = [
    'fruta', 'verdura', 'panaderia', 'carne_pescado', 'huevos', 'lacteos',
    'congelados', 'conservas', 'despensa_seca', 'salsas_condimentos', 'snacks', 'bebidas', 'otros',
  ];

  static const _meses = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
  ];

  /// "9 de diciembre de 2026".
  static String fechaLarga(DateTime d) => '${d.day} de ${_meses[d.month - 1]} de ${d.year}';

  /// Nombre del archivo: "Lista de la compra 09-12-2026.pdf".
  static String nombreArchivo(DateTime d) =>
      'Lista de la compra ${_dos(d.day)}-${_dos(d.month)}-${d.year}.pdf';

  /// Productos pendientes agrupados por familia, en el orden del supermercado. Función pura.
  static List<MapEntry<String, List<ShoppingListItem>>> agrupar(List<ShoppingListItem> lista) {
    final grupos = <String, List<ShoppingListItem>>{};
    for (final i in lista.where((i) => !i.checked)) {
      grupos.putIfAbsent(i.category, () => []).add(i);
    }
    for (final g in grupos.values) {
      g.sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    }
    int posicion(String c) {
      final i = _ordenFamilias.indexOf(c);
      return i < 0 ? _ordenFamilias.length : i;
    }

    return grupos.entries.toList()
      ..sort((a, b) {
        final p = posicion(a.key).compareTo(posicion(b.key));
        return p != 0 ? p : a.key.compareTo(b.key);
      });
  }

  Future<Uint8List> crear(List<ShoppingListItem> lista, {required DateTime fecha}) {
    final grupos = agrupar(lista);
    final total = grupos.fold<int>(0, (n, g) => n + g.value.length);
    const verde = PdfColor.fromInt(0xFF0D9488);

    final doc = pw.Document(title: 'Lista de la compra', author: 'Mi nevera');
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.copyWith(
        marginLeft: 2 * PdfPageFormat.cm,
        marginRight: 2 * PdfPageFormat.cm,
        marginTop: 1.8 * PdfPageFormat.cm,
        marginBottom: 1.8 * PdfPageFormat.cm,
      ),
      theme: pw.ThemeData.withFont(
        base: fuente != null ? pw.Font.ttf(fuente!) : pw.Font.helvetica(),
        bold: fuenteNegrita != null ? pw.Font.ttf(fuenteNegrita!) : pw.Font.helveticaBold(),
      ),
      header: (ctx) => ctx.pageNumber == 1
          ? pw.SizedBox()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 12),
              child: pw.Text('Lista de la compra (sigue)', style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700)),
            ),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Página ${ctx.pageNumber} de ${ctx.pagesCount}',
          style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600),
        ),
      ),
      build: (ctx) => [
        pw.Text('Lista de la compra', style: pw.TextStyle(fontSize: 30, fontWeight: pw.FontWeight.bold, color: verde)),
        pw.SizedBox(height: 4),
        pw.Text(
          '${fechaLarga(fecha)}  ·  ${total == 1 ? '1 producto' : '$total productos'}',
          style: const pw.TextStyle(fontSize: 14, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 18),
        if (total == 0)
          pw.Text('No falta nada por comprar.', style: const pw.TextStyle(fontSize: 18)),
        for (final g in grupos) ...[
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 14, bottom: 6),
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFE6F4F2),
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Text(
              nombreCategoria(g.key).toUpperCase(),
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: verde, letterSpacing: 1),
            ),
          ),
          for (final i in g.value) _fila(i),
        ],
      ],
    ));
    return doc.save();
  }

  pw.Widget _fila(ShoppingListItem i) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 7, horizontal: 4),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.5)),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          // Casilla vacía para tachar a mano o mentalmente.
          pw.Container(
            width: 16,
            height: 16,
            decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey700, width: 1.2)),
          ),
          pw.SizedBox(width: 14),
          pw.Expanded(child: pw.Text(sinEmojis(i.displayName), style: const pw.TextStyle(fontSize: 18))),
          if (i.quantity > 1)
            pw.Text('x ${i.quantity}', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        ],
      ),
    );
  }

  static String _dos(int n) => n.toString().padLeft(2, '0');

  /// Quita los emojis (la fuente del PDF no los tiene y saldrían como un recuadro).
  static String sinEmojis(String texto) {
    final limpio = String.fromCharCodes(texto.runes.where((r) =>
        r <= 0xFFFF && // emojis fuera del plano básico
        !(r >= 0x2600 && r <= 0x27BF) && // símbolos y dingbats
        r != 0xFE0F && // selector de variación de emoji
        r != 0x200D)); // unión de emojis
    return limpio.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
