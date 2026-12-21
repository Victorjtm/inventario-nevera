import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../recipes/cooking_settings.dart';
import '../recipes/recipe_logic.dart';
import '../services/recipe_client.dart';
import '../services/vision_client.dart' show VisionException;
import 'recipe_detail_screen.dart';
import 'recipe_list_screen.dart';

/// Cocinar: elegir qué hacer, para cuántas personas, y pedir recetas.
class CookScreen extends StatefulWidget {
  const CookScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<CookScreen> createState() => _CookScreenState();
}

class _CookScreenState extends State<CookScreen> {
  int _comensales = 2;
  bool _soloLoQueTengo = true;
  bool _usarOlla = false;
  bool _cargando = false;

  /// Qué se está pidiendo («tipos», «proponer» o «plato»): para el indicador de carga.
  String? _modoCargando;
  final _plato = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cargarAjustes();
  }

  @override
  void dispose() {
    _plato.dispose();
    super.dispose();
  }

  Future<void> _cargarAjustes() async {
    final c = await widget.services.cooking.comensales();
    final s = await widget.services.cooking.soloLoQueTengo();
    final o = await widget.services.cooking.usarOlla();
    if (!mounted) return;
    setState(() {
      _comensales = c;
      _soloLoQueTengo = s;
      _usarOlla = o;
    });
  }

  void _mensaje(String texto) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(texto)));
  }

  Future<void> _cambiarComensales(int n) async {
    setState(() => _comensales = n.clamp(1, 12));
    await widget.services.cooking.setComensales(_comensales);
  }

  Future<void> _cambiarSoloTengo(bool v) async {
    setState(() => _soloLoQueTengo = v);
    await widget.services.cooking.setSoloLoQueTengo(v);
  }

  Future<void> _buscar({required bool conPlato, bool porTipo = false}) async {
    final modo = conPlato ? 'plato' : (porTipo ? 'tipos' : 'proponer');
    final plato = _plato.text.trim();
    if (conPlato && plato.length < 3) {
      _mensaje('Escribe el plato que quieres hacer.');
      return;
    }

    final nevera = await widget.services.db.listInventory();
    final inventario = inventarioParaIA(nevera);
    // Las ideas salen siempre de la nevera; un plato concreto, solo si está el tick.
    if ((!conPlato || _soloLoQueTengo) && inventario.isEmpty) {
      _mensaje('Tu nevera está vacía. Escanea primero la nevera'
          '${conPlato ? ' o quita «Solo con lo que tengo»' : ''}.');
      return;
    }

    final basicos = await widget.services.cooking.basicos();
    setState(() {
      _cargando = true;
      _modoCargando = modo;
    });
    try {
      final recetas = await widget.services.recipes.buscar(RecipeRequest(
        modo: modo,
        plato: conPlato ? plato : null,
        comensales: _comensales,
        soloLoQueTengo: _soloLoQueTengo,
        inventario: inventario,
        basicos: basicos,
        utensilio: _usarOlla ? CookingSettings.nombreOlla : null,
      ));
      if (!mounted) return;

      final marcadas = RecipeRanker.aplicar(
        recetas,
        nevera,
        basicos: basicos.toSet(),
        soloLoQueTengo: _soloLoQueTengo,
      );

      setState(() {
        _cargando = false;
        _modoCargando = null;
      });
      if (conPlato && marcadas.isNotEmpty) {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => RecipeDetailScreen(services: widget.services, receta: marcadas.first),
        ));
      } else if (marcadas.isEmpty) {
        _mensaje(switch ((conPlato, _soloLoQueTengo)) {
          (true, true) => 'No se puede hacer «$plato» solo con lo que tienes. '
              'Quita «Solo con lo que tengo» para ver la receta y lo que falta.',
          (true, false) => 'No he encontrado esa receta. Prueba a escribirla de otra forma.',
          (false, true) => 'No hay recetas solo con lo que tienes. Quita «Solo con lo que tengo» '
              'para ver recetas a las que les falte algo.',
          (false, false) => 'No he encontrado recetas. Reintenta.',
        });
      } else {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => RecipeListScreen(
            services: widget.services,
            recetas: marcadas,
            soloLoQueTengo: _soloLoQueTengo,
            porTipo: porTipo,
          ),
        ));
      }
    } on VisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _modoCargando = null;
      });
      _mensaje(_mensajeReceta(e.codigo));
    } catch (e, pila) {
      // Cualquier otro fallo no debe dejar la pantalla cargando para siempre.
      debugPrint('[recetas] error: $e\n$pila');
      if (!mounted) return;
      setState(() {
        _cargando = false;
        _modoCargando = null;
      });
      _mensaje(_mensajeReceta('desconocido'));
    }
  }

  String _mensajeReceta(String codigo) {
    switch (codigo) {
      case 'limite':
        return 'Has alcanzado el límite de recetas de hoy.';
      case 'red':
        return 'Sin conexión. Revisa internet y reintenta.';
      default:
        return 'No se han podido preparar las recetas. Reintenta.';
    }
  }

  Future<void> _editarBasicos() async {
    final actuales = await widget.services.cooking.basicos();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditorBasicos(
        lista: actuales,
        onGuardar: (nuevos) => widget.services.cooking.setBasicos(nuevos),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cocinar')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Expanded(child: Text('Personas')),
              IconButton(
                tooltip: 'Menos',
                onPressed: _comensales <= 1 || _cargando ? null : () => _cambiarComensales(_comensales - 1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('$_comensales', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              IconButton(
                tooltip: 'Más',
                onPressed: _comensales >= 12 || _cargando ? null : () => _cambiarComensales(_comensales + 1),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.kitchen),
            title: const Text('Solo con lo que tengo en la nevera'),
            subtitle: Text(_soloLoQueTengo
                ? 'Sin comprar nada. Vale para todas las búsquedas de abajo.'
                : 'Puede faltar algo: te lo indica y lo puedes añadir a la lista.'),
            value: _soloLoQueTengo,
            onChanged: _cargando ? null : _cambiarSoloTengo,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.soup_kitchen_outlined),
            title: const Text('Hacerla con mi olla GM (modelo H)'),
            subtitle: const Text('Adapta la receta a la olla si se puede; si no, te dice por qué.'),
            value: _usarOlla,
            onChanged: _cargando
                ? null
                : (v) async {
                    setState(() => _usarOlla = v);
                    await widget.services.cooking.setUsarOlla(v);
                  },
          ),
          const SizedBox(height: 16),
          Text('Buscar una receta', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _plato,
                    enabled: !_cargando,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _cargando ? null : _buscar(conPlato: true),
                    decoration: const InputDecoration(
                      labelText: '¿Qué quieres hacer?',
                      hintText: 'por ejemplo, sopa casera o algo con pollo al horno',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _modoCargando == 'plato'
                        ? 'Preparando la receta… puede tardar hasta un minuto.'
                        : _soloLoQueTengo
                            ? 'La adapta a lo que tienes en la nevera.'
                            : 'La receta normal; te dice lo que te falta.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _cargando ? null : () => _buscar(conPlato: true),
                    icon: _modoCargando == 'plato'
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.search),
                    label: const Text('Buscar receta'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Ideas con lo que tengo', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.auto_awesome),
              title: const Text('Recetas variadas'),
              subtitle: Text(_modoCargando == 'proponer'
                  ? 'Preparando… puede tardar hasta un minuto.'
                  : 'De 3 a 5 recetas a partir de tu nevera'),
              trailing: _modoCargando == 'proponer'
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.chevron_right),
              onTap: _cargando ? null : () => _buscar(conPlato: false),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              leading: const Icon(Icons.local_dining),
              title: const Text('Recetas por calorías'),
              subtitle: Text(_modoCargando == 'tipos'
                  ? 'Preparando… puede tardar hasta un minuto.'
                  : '2 ligeras, 2 equilibradas y 2 contundentes'),
              trailing: _modoCargando == 'tipos'
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.chevron_right),
              onTap: _cargando ? null : () => _buscar(conPlato: false, porTipo: true),
            ),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: _editarBasicos,
            icon: const Icon(Icons.kitchen_outlined),
            label: const Text('Básicos de cocina'),
          ),
        ],
      ),
    );
  }
}

/// Editor de la lista de básicos: se pueden quitar y añadir.
class _EditorBasicos extends StatefulWidget {
  const _EditorBasicos({required this.lista, required this.onGuardar});

  final List<String> lista;
  final Future<void> Function(List<String>) onGuardar;

  @override
  State<_EditorBasicos> createState() => _EditorBasicosState();
}

class _EditorBasicosState extends State<_EditorBasicos> {
  late final List<String> _lista = List.of(widget.lista);
  final _nuevo = TextEditingController();

  @override
  void dispose() {
    _nuevo.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    await widget.onGuardar(_lista);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Básicos de cocina', style: Theme.of(context).textTheme.titleMedium),
            const Text('Se dan por supuestos en casa aunque no los hayas escaneado.'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final b in _lista)
                  InputChip(
                    label: Text(b),
                    onDeleted: () => setState(() => _lista.remove(b)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _nuevo,
                    decoration: const InputDecoration(labelText: 'Añadir básico'),
                    onSubmitted: (v) {
                      final t = v.trim();
                      if (t.isNotEmpty && !_lista.contains(t)) setState(() => _lista.add(t));
                      _nuevo.clear();
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: _guardar, child: const Text('Guardar')),
          ],
        ),
      ),
    );
  }
}
