import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/recipe.dart';
import '../recipes/recipe_logic.dart';
import '../services/shopping_list_service.dart';
import '../utils/normalize_key.dart';

/// Detalle de una receta. Sirve tanto para una propuesta nueva como para una guardada.
class RecipeDetailScreen extends StatefulWidget {
  const RecipeDetailScreen({super.key, required this.services, required this.receta});

  final AppServices services;

  /// La receta tal como vino de la IA (o como se guardó). Se escala desde aquí.
  final Recipe receta;

  @override
  State<RecipeDetailScreen> createState() => _RecipeDetailScreenState();
}

class _RecipeDetailScreenState extends State<RecipeDetailScreen> {
  late int _comensales = widget.receta.comensales;
  late Recipe _mostrada = widget.receta;
  final Set<int> _pasosHechos = {};
  bool _guardada = false;

  @override
  void initState() {
    super.initState();
    _comprobarGuardada();
    _recalcular();
  }

  Future<void> _comprobarGuardada() async {
    final r = await widget.services.db.findRecipe(widget.receta.id);
    if (mounted) setState(() => _guardada = r != null);
  }

  /// Escala a los comensales elegidos y vuelve a marcar «lo tienes» con la nevera actual.
  Future<void> _recalcular() async {
    final nevera = await widget.services.db.listInventory();
    final basicos = await widget.services.cooking.basicos();
    final escalada = RecipeScaler.escalar(widget.receta, _comensales);
    final marcada = RecipeRanker.aplicar(
      [escalada],
      nevera,
      basicos: basicos.toSet(),
      soloLoQueTengo: false,
    ).first;
    if (mounted) setState(() => _mostrada = marcada);
  }

  void _mensaje(String texto) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(texto)));
  }

  Future<void> _anadirFaltan() async {
    final faltan = _mostrada.ingredientes.where((i) => !i.loTienes && !i.esBasico).toList();
    if (faltan.isEmpty) {
      _mensaje('No te falta nada para esta receta.');
      return;
    }
    final lista = ShoppingListService(widget.services.db);
    final ahora = DateTime.now();
    var anadidos = 0;
    var yaEstaban = 0;
    for (final i in faltan) {
      final ok = await lista.add(
        key: normalizeKey(i.nombreGenerico),
        displayName: i.nombre,
        category: i.familia,
        reason: 'receta',
        now: ahora,
      );
      if (ok) {
        anadidos++;
      } else {
        yaEstaban++;
      }
    }
    _mensaje(yaEstaban == 0
        ? '$anadidos añadidos a la lista de la compra.'
        : '$anadidos añadidos. $yaEstaban ya estaban en la lista.');
  }

  /// Ya se ha respondido a «¿guardar?» (sí o no): se puede salir sin volver a preguntar.
  bool _decidido = false;

  /// Pregunta si guardar y, si dice que sí, guarda. Devuelve false si el usuario
  /// cierra el diálogo sin elegir (entonces no se sale de la receta).
  Future<bool> _preguntarYGuardar() async {
    final guardar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Quieres guardar esta receta?'),
        content: const Text('Se guardará en «Mis recetas» para volver a cocinarla.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('No guardar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Guardar')),
        ],
      ),
    );
    if (!mounted || guardar == null) return false;
    if (guardar) {
      try {
        await widget.services.db.saveRecipe(_mostrada);
        _guardada = true;
        _mensaje('Receta guardada en «Mis recetas».');
      } catch (e, pila) {
        debugPrint('[Recetas] No se pudo guardar la receta: $e\n$pila');
        _mensaje('No se ha podido guardar la receta: $e');
        return false; // se queda en la receta para poder reintentar
      }
    }
    _decidido = true;
    return true;
  }

  Future<void> _terminar() async {
    if (_guardada) {
      Navigator.of(context).pop();
      return;
    }
    final listo = await _preguntarYGuardar();
    if (listo && mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  /// Volver con la flecha o el gesto de atrás también pregunta si guardar.
  Future<void> _alVolver(bool yaSalio, Object? _) async {
    if (yaSalio) return;
    final listo = await _preguntarYGuardar();
    if (listo && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final r = _mostrada;
    final faltan = r.faltan;
    return PopScope(
      canPop: _guardada || _decidido,
      onPopInvokedWithResult: _alVolver,
      child: Scaffold(
      appBar: AppBar(title: Text(r.titulo)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(r.resumen),
          if (r.utensilio != null)
            Card(
              margin: const EdgeInsets.only(top: 8),
              color: r.adaptadaUtensilio ? Colors.teal.shade50 : Colors.orange.shade50,
              child: ListTile(
                leading: Icon(
                  r.adaptadaUtensilio ? Icons.soup_kitchen : Icons.info_outline,
                  color: r.adaptadaUtensilio ? Colors.teal : Colors.orange,
                ),
                title: Text(
                  r.adaptadaUtensilio ? 'Adaptada a tu olla GM' : 'No se puede hacer con la olla GM',
                  style: const TextStyle(color: Colors.black87),
                ),
                subtitle: r.notaUtensilio == null
                    ? null
                    : Text(r.notaUtensilio!, style: const TextStyle(color: Colors.black87)),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                tooltip: 'Menos personas',
                onPressed: _comensales <= 1
                    ? null
                    : () {
                        setState(() => _comensales--);
                        _recalcular();
                      },
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('$_comensales personas', style: const TextStyle(fontWeight: FontWeight.bold)),
              IconButton(
                tooltip: 'Más personas',
                onPressed: _comensales >= 12
                    ? null
                    : () {
                        setState(() => _comensales++);
                        _recalcular();
                      },
                icon: const Icon(Icons.add_circle_outline),
              ),
              const Spacer(),
              if (r.tiempoMinutos != null) Text('${r.tiempoMinutos} min'),
            ],
          ),
          if (r.kcalRacion != null)
            Text(
              '≈ ${r.kcalRacion} kcal por ración · ${TipoCalorico.de(r.kcalRacion)!.singular}'
              ' (estimación orientativa)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 12),
          Text('Ingredientes', style: Theme.of(context).textTheme.titleMedium),
          for (final i in r.ingredientes)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(_linea(i)),
              trailing: _etiqueta(i),
            ),
          const SizedBox(height: 8),
          if (faltan > 0)
            OutlinedButton.icon(
              onPressed: _anadirFaltan,
              icon: const Icon(Icons.add_shopping_cart),
              label: Text('Añadir lo que falta a la lista ($faltan)'),
            ),
          const SizedBox(height: 16),
          Text('Preparación', style: Theme.of(context).textTheme.titleMedium),
          for (var n = 0; n < r.pasos.length; n++)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _pasosHechos.contains(n),
              onChanged: (v) => setState(() {
                if (v == true) {
                  _pasosHechos.add(n);
                } else {
                  _pasosHechos.remove(n);
                }
              }),
              title: Text('${n + 1}. ${r.pasos[n].texto}',
                  style: TextStyle(
                    decoration: _pasosHechos.contains(n) ? TextDecoration.lineThrough : null,
                  )),
              subtitle: r.pasos[n].minutos == null ? null : Text('${r.pasos[n].minutos} min'),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _terminar,
            child: Text(_guardada ? 'Cerrar' : 'Terminar'),
          ),
        ],
      ),
    ),
    );
  }

  String _linea(RecipeIngredient i) {
    final cantidad = formatCantidad(i.cantidad, i.unidad);
    final partes = [
      if (cantidad.isNotEmpty) cantidad,
      i.nombre,
      if (i.nota != null) '(${i.nota})',
    ];
    return partes.join(' ');
  }

  Widget _etiqueta(RecipeIngredient i) {
    if (i.esBasico) return const Text('Básico', style: TextStyle(color: Colors.grey));
    if (i.loTienes) return const Text('Lo tienes', style: TextStyle(color: Colors.green));
    return const Text('Hay que comprarlo', style: TextStyle(color: Colors.orange));
  }
}

/// Cantidad con coma decimal y sin ceros sobrantes: 1,5 cucharadas, 200 g, 2 ud, al gusto.
String formatCantidad(double? cantidad, String unidad) {
  if (unidad == 'al_gusto' || cantidad == null) {
    return unidad == 'al_gusto' ? 'al gusto' : '';
  }
  final texto = cantidad == cantidad.roundToDouble()
      ? cantidad.round().toString()
      : cantidad.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  final unidadTexto = switch (unidad) {
    'cucharada' => cantidad == 1 ? 'cucharada' : 'cucharadas',
    'cucharadita' => cantidad == 1 ? 'cucharadita' : 'cucharaditas',
    'diente' => cantidad == 1 ? 'diente' : 'dientes',
    'pizca' => cantidad == 1 ? 'pizca' : 'pizcas',
    _ => unidad,
  };
  return '${texto.replaceAll('.', ',')} $unidadTexto';
}
