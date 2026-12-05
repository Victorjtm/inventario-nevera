import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/recipe.dart';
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mis recetas')),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _recetas.isEmpty
              ? const Center(child: Text('Todavía no tienes recetas guardadas.'))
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
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => RecipeDetailScreen(services: widget.services, receta: r),
                          )).then((_) => _cargar()),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
