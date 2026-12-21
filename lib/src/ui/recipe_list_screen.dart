import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/recipe.dart';
import '../recipes/recipe_logic.dart';
import 'recipe_detail_screen.dart';

/// Lista de recetas propuestas, ordenadas por lo que falta. Con [porTipo], agrupadas
/// en ligeras, equilibradas y contundentes según sus calorías por ración.
class RecipeListScreen extends StatelessWidget {
  const RecipeListScreen({
    super.key,
    required this.services,
    required this.recetas,
    required this.soloLoQueTengo,
    this.porTipo = false,
  });

  final AppServices services;
  final List<Recipe> recetas;
  final bool soloLoQueTengo;
  final bool porTipo;

  void _abrir(BuildContext context, Recipe r) => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RecipeDetailScreen(services: services, receta: r),
      ));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(porTipo ? 'Recetas por calorías' : 'Recetas (${recetas.length})')),
      body: porTipo ? _agrupada(context) : _lista(context),
    );
  }

  /// Sin agrupar: ordenadas por lo que falta, con las mismas tarjetas (y sus calorías, si las traen).
  Widget _lista(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        for (final r in recetas) _tarjetaTipo(context, r, TipoCalorico.de(r.kcalRacion)),
      ],
    );
  }

  Widget _agrupada(BuildContext context) {
    final tema = Theme.of(context);
    final grupos = TipoCalorico.agrupar(recetas);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          'Calorías por ración estimadas por la IA: son orientativas.',
          style: tema.textTheme.bodySmall,
        ),
        for (final MapEntry(key: tipo, value: lista) in grupos.entries) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(_icono(tipo), color: _color(tipo)),
              const SizedBox(width: 8),
              Text(tipo?.titulo ?? 'Sin calorías', style: tema.textTheme.titleMedium),
              const SizedBox(width: 8),
              if (tipo != null)
                Expanded(
                  child: Text(tipo.descripcion, style: tema.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final r in lista) _tarjetaTipo(context, r, tipo),
        ],
      ],
    );
  }

  Widget _tarjetaTipo(BuildContext context, Recipe r, TipoCalorico? tipo) {
    final tema = Theme.of(context);
    final faltan = [
      for (final i in r.ingredientes)
        if (!i.loTienes && !i.esBasico) i.nombreGenerico,
    ];
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _abrir(context, r),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.titulo, style: tema.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      [
                        r.resumen,
                        if (r.tiempoMinutos != null) '${r.tiempoMinutos} min',
                        _dificultad(r.dificultad),
                      ].join(' · '),
                      style: tema.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      faltan.isEmpty ? 'Tienes todo' : 'Te falta: ${faltan.join(', ')}',
                      style: TextStyle(
                        color: faltan.isEmpty ? Colors.green.shade700 : Colors.orange.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (r.kcalRacion != null) ...[
                const SizedBox(width: 8),
                Column(
                  children: [
                    Text(
                      '${r.kcalRacion}',
                      style: tema.textTheme.titleLarge?.copyWith(color: _color(tipo), fontWeight: FontWeight.bold),
                    ),
                    Text('kcal', style: tema.textTheme.labelSmall),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static IconData _icono(TipoCalorico? t) => switch (t) {
        TipoCalorico.ligera => Icons.eco,
        TipoCalorico.equilibrada => Icons.balance,
        TipoCalorico.contundente => Icons.local_fire_department,
        null => Icons.help_outline,
      };

  static Color _color(TipoCalorico? t) => switch (t) {
        TipoCalorico.ligera => Colors.green.shade700,
        TipoCalorico.equilibrada => Colors.blue.shade700,
        TipoCalorico.contundente => Colors.deepOrange.shade700,
        null => Colors.grey.shade700,
      };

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
