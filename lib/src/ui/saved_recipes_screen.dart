import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/recipe.dart';
import '../recipes/recipe_import.dart';
import 'recipe_detail_screen.dart';

/// Mis recetas: las guardadas en el móvil.
class SavedRecipesScreen extends StatefulWidget {
  const SavedRecipesScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<SavedRecipesScreen> createState() => _SavedRecipesScreenState();
}

class _SavedRecipesScreenState extends State<SavedRecipesScreen> {
  List<Recipe> _recetas = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final lista = await widget.services.db.listRecipes();
    if (!mounted) return;
    setState(() {
      _recetas = lista;
      _cargando = false;
    });
  }

  Future<bool> _confirmarBorrado(Recipe r) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Borrar la receta?'),
        content: Text('«${r.titulo}» se quitará de Mis recetas. No se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Borrar'),
          ),
        ],
      ),
    );
    return si == true;
  }

  void _mensaje(String texto) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(texto)));
  }

  /// Importar: abrir un archivo .json, pegar el texto o copiar el prompt para otra IA.
  Future<void> _importar() async {
    final opcion = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      // Con letra grande no cabe en la altura por defecto de la hoja: que pueda crecer y desplazarse.
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Importar una receta'),
                subtitle: Text('Pide la receta a otra IA con las instrucciones y carga aquí el JSON que te dé.'),
              ),
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('Abrir archivo'),
                subtitle: const Text('El receta.json que te has enviado al móvil'),
                onTap: () => Navigator.of(ctx).pop('archivo'),
              ),
              ListTile(
                leading: const Icon(Icons.content_paste),
                title: const Text('Pegar el texto'),
                subtitle: const Text('Si has copiado el JSON'),
                onTap: () => Navigator.of(ctx).pop('pegar'),
              ),
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copiar instrucciones para la IA'),
                subtitle: const Text('Pégalas en ChatGPT, Gemini o Claude y añade la receta que quieres'),
                onTap: () => Navigator.of(ctx).pop('prompt'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || opcion == null) return;

    switch (opcion) {
      case 'prompt':
        await Clipboard.setData(const ClipboardData(text: kPromptRecetaJson));
        _mensaje('Instrucciones copiadas. Pégalas en la IA y escribe al final la receta que quieres.');
      case 'pegar':
        final datos = await Clipboard.getData(Clipboard.kTextPlain);
        final texto = datos?.text?.trim() ?? '';
        if (texto.isEmpty) {
          _mensaje('No hay texto copiado. Copia el JSON que te ha dado la IA y vuelve a probar.');
          return;
        }
        await _leer(texto);
      case 'archivo':
        final PlatformFile? archivo;
        try {
          archivo = await FilePicker.pickFile(dialogTitle: 'Elige el archivo de la receta');
        } catch (e) {
          debugPrint('[importar] selector: $e');
          _mensaje('No se ha podido abrir el selector de archivos.');
          return;
        }
        if (archivo == null) return;
        try {
          if (((await archivo.length()) ?? 0) > 1024 * 1024) {
            _mensaje('El archivo es demasiado grande para ser una receta.');
            return;
          }
          await _leer(await archivo.xFile.readAsString());
        } catch (e) {
          debugPrint('[importar] lectura: $e');
          _mensaje('No se ha podido leer el archivo. ¿Es el .json de la receta?');
        }
    }
  }

  /// Lee el JSON, enseña lo que se va a guardar y, si se confirma, lo guarda en Mis recetas.
  Future<void> _leer(String texto) async {
    final r = RecipeImporter.leer(texto, ahora: DateTime.now());
    if (!r.ok) {
      _mensaje(r.error!);
      return;
    }
    if (!mounted) return;
    final titulos = {for (final x in _recetas) x.titulo.toLowerCase()};
    final guardar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(r.recetas.length == 1 ? '¿Guardar esta receta?' : '¿Guardar ${r.recetas.length} recetas?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final x in r.recetas)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(x.titulo, style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(
                        [
                          '${x.comensales} personas',
                          '${x.ingredientes.length} ingredientes',
                          '${x.pasos.length} pasos',
                          if (x.tiempoMinutos != null) '${x.tiempoMinutos} min',
                          if (x.kcalRacion != null) '${x.kcalRacion} kcal/ración',
                        ].join(' · '),
                      ),
                      if (titulos.contains(x.titulo.toLowerCase()))
                        const Text('Ya tienes una con este nombre: se guardará otra.', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Guardar')),
        ],
      ),
    );
    if (guardar != true) return;
    for (final x in r.recetas) {
      await widget.services.db.saveRecipe(x);
    }
    await _cargar();
    if (!mounted) return;
    if (r.recetas.length == 1) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RecipeDetailScreen(services: widget.services, receta: r.recetas.first),
        ),
      );
      await _cargar();
    } else {
      _mensaje('${r.recetas.length} recetas guardadas en Mis recetas.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis recetas'),
        actions: [
          TextButton.icon(onPressed: _importar, icon: const Icon(Icons.file_download), label: const Text('Importar')),
        ],
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _recetas.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Todavía no tienes recetas guardadas.', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _importar,
                      icon: const Icon(Icons.file_download),
                      label: const Text('Importar una receta'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _recetas.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final r = _recetas[i];
                return Dismissible(
                  key: ValueKey(r.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: Colors.red,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    child: const Icon(Icons.delete, color: Colors.white),
                  ),
                  confirmDismiss: (_) async {
                    final ok = await _confirmarBorrado(r);
                    if (ok) {
                      await widget.services.db.deleteRecipe(r.id);
                      await _cargar();
                    }
                    return false; // _cargar refresca la lista
                  },
                  child: Card(
                    child: ListTile(
                      title: Text(r.titulo),
                      subtitle: Text('${r.comensales} personas · ${r.resumen}'),
                      onTap: () => Navigator.of(context)
                          .push(
                            MaterialPageRoute(
                              builder: (_) => RecipeDetailScreen(services: widget.services, receta: r),
                            ),
                          )
                          .then((_) => _cargar()),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
