import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/hogar.dart';
import '../services/hogar_service.dart';
import 'personas_screen.dart';

/// Quién ha hecho qué con cada producto. El último cambio de cada uno se puede deshacer.
class HistorialScreen extends StatefulWidget {
  const HistorialScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<HistorialScreen> createState() => _HistorialScreenState();
}

class _HistorialScreenState extends State<HistorialScreen> {
  List<Movement>? _movimientos;
  Map<String, HomeUser> _personas = {};
  String? _persona;

  @override
  void initState() {
    super.initState();
    widget.services.casa?.cambios.addListener(_cargar);
    _cargar();
  }

  @override
  void dispose() {
    widget.services.casa?.cambios.removeListener(_cargar);
    super.dispose();
  }

  Future<void> _cargar() async {
    final hogar = widget.services.hogar;
    final m = await hogar.historial();
    final p = await hogar.personas(todas: true);
    if (!mounted) return;
    setState(() {
      _movimientos = m;
      _personas = {for (final u in p) u.id: u};
    });
  }

  Future<void> _deshacer(Movement m) async {
    final ok = await widget.services.hogar.deshacer(m, now: DateTime.now());
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(ok ? '${m.productName}: deshecho' : 'Ya no se puede deshacer.')));
    await _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final todos = _movimientos;
    if (todos == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Historial de la casa')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    // Se calcula con todos: el filtro no cambia cuál es el último de cada producto.
    final deshacibles = HogarService.deshacibles(todos);
    final grupos = _agrupar([for (final m in todos) if (_persona == null || m.userId == _persona) m]);
    final conMovimientos = {for (final m in todos) ?m.userId};
    return Scaffold(
      appBar: AppBar(title: const Text('Historial de la casa')),
      body: Column(
        children: [
          if (conMovimientos.length > 1)
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                children: [
                  for (final id in <String?>[null, ...conMovimientos])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(id == null ? 'Todos' : _personas[id]?.name ?? '—'),
                        selected: _persona == id,
                        onSelected: (_) => setState(() => _persona = id),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: grupos.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Aquí saldrá quién gasta, compra o corrige cada producto.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: grupos.length,
                    itemBuilder: (_, i) {
                      final g = grupos[i];
                      final dia = _dia(g.first.createdAt);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (i == 0 || _dia(grupos[i - 1].first.createdAt) != dia)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                              child: Text(dia, style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          if (g.length == 1) _fila(g.first, deshacibles) else _grupo(g, deshacibles),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  /// Junta lo que sale de un mismo ticket, compra o escaneo.
  static List<List<Movement>> _agrupar(List<Movement> lista) {
    final grupos = <List<Movement>>[];
    for (final m in lista) {
      final u = grupos.isEmpty ? null : grupos.last.last;
      if (u != null && m.refId != null && u.refId == m.refId && u.userId == m.userId) {
        grupos.last.add(m);
      } else {
        grupos.add([m]);
      }
    }
    return grupos;
  }

  Widget _grupo(List<Movement> g, Set<String> deshacibles) => ExpansionTile(
        key: PageStorageKey(g.first.id),
        leading: _avatar(g.first),
        title: Text('${switch (g.first.origin) {
          MovementOrigin.ticket => 'Ticket',
          MovementOrigin.fotos => 'Compra sin ticket',
          MovementOrigin.escaneo => 'Escaneo',
          _ => 'Cambios',
        }}: ${g.length} productos'),
        subtitle: Text(_quien(g.first)),
        children: [for (final m in g) _fila(m, deshacibles)],
      );

  Widget _fila(Movement m, Set<String> deshacibles) => ListTile(
        leading: _avatar(m),
        title: Text('${m.productName}: ${HogarService.describir(m)}'),
        subtitle: Text(_quien(m)),
        trailing: deshacibles.contains(m.id)
            ? TextButton(onPressed: () => _deshacer(m), child: const Text('Deshacer'))
            : null,
      );

  Widget _avatar(Movement m) {
    final u = _personas[m.userId];
    return u == null ? const CircleAvatar(radius: 18, child: Icon(Icons.person_outline)) : PersonaAvatar(u);
  }

  String _quien(Movement m) {
    final d = DateTime.parse(m.createdAt).toLocal();
    return [?_personas[m.userId]?.name, '${_dos(d.hour)}:${_dos(d.minute)}'].join(' · ');
  }

  static String _dia(String iso) {
    final d = DateTime.parse(iso).toLocal();
    final hoy = DateTime.now();
    final dias = DateTime.utc(hoy.year, hoy.month, hoy.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
    return switch (dias) { 0 => 'Hoy', 1 => 'Ayer', _ => '${_dos(d.day)}/${_dos(d.month)}/${d.year}' };
  }

  static String _dos(int n) => '$n'.padLeft(2, '0');
}
