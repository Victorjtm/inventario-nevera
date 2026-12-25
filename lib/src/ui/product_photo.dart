import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/inventory_item.dart';
import '../services/product_photo_store.dart';

/// Miniatura cuadrada de la foto de un producto; sin foto, su inicial.
class ProductPhoto extends StatelessWidget {
  const ProductPhoto({super.key, required this.item, required this.almacen, this.lado = 48});

  final InventoryItem item;
  final ProductPhotoStore? almacen;
  final double lado;

  @override
  Widget build(BuildContext context) {
    final foto = item.photo;
    final colores = Theme.of(context).colorScheme;
    final inicial = Container(
      width: lado,
      height: lado,
      color: colores.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Text(
        item.displayName.isEmpty ? '' : item.displayName[0].toUpperCase(),
        style: TextStyle(fontSize: lado * 0.4, color: colores.onSurfaceVariant),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(lado / 6),
      child: foto == null || almacen == null
          ? inicial
          : Image.file(
              almacen!.file(foto),
              width: lado,
              height: lado,
              fit: BoxFit.cover,
              cacheWidth: (lado * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => inicial,
            ),
    );
  }
}

/// Abre una foto a pantalla completa, con zoom.
Future<void> verFoto(BuildContext context, File foto) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: InteractiveViewer(maxScale: 6, child: Center(child: Image.file(foto))),
      ),
    ));
