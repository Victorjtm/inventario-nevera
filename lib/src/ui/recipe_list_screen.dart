import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/recipe.dart';
import 'recipe_detail_screen.dart';

/// Lista de recetas propuestas, ordenadas por lo que falta.
class RecipeListScreen extends StatelessWidget {
  const RecipeListScreen({
    super.key,
    required this.services,
    required this.recetas,
    required this.soloLoQueTengo,
  });

  final AppServices services;
  final List<Recipe> recetas;
  final bool soloLoQueTengo;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Recetas (${recetas.length})')),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: recetas.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final r = recetas[i];
          final faltan = r.faltan;
          return Card(
            child: ListTile(
              title: Text(r.titulo),
              subtitle: Text(
                [
                  r.resumen,
                  if (r.tiempoMinutos != null) '${r.tiempoMinutos} min',
                  _dificultad(r.dificultad),
                ].join(' · '),
              ),
              trailing: Text(
                faltan == 0 ? 'Tienes todo' : 'Te faltan $faltan',
                style: TextStyle(
                  color: faltan == 0 ? Colors.green : Colors.orange,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => RecipeDetailScreen(services: services, receta: r),
              )),
            ),
          );
        },
      ),
    );
  }

  String _dificultad(String d) {
    switch (d) {
      case 'facil':
        return 'fácil';
      case 'media':
        return 'media';
      default:
        return 'difícil';
    }
  }
}
