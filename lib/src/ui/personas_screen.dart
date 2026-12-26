import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/hogar.dart';
import '../services/hogar_service.dart';

/// Colores de las personas; [HomeUser.color] es la posición.
const _colores = <Color>[
  Color(0xFF0F766E),
  Color(0xFFB45309),
  Color(0xFF6D28D9),
  Color(0xFFBE185D),
  Color(0xFF1D4ED8),
  Color(0xFF4D7C0F),
];

Color colorPersona(int color) => _colores[color % _colores.length];

/// Círculo con la inicial y el color de una persona.
class PersonaAvatar extends StatelessWidget {
  const PersonaAvatar(this.persona, {super.key, this.radio = 18});

  final HomeUser persona;
  final double radio;

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: radio,
        backgroundColor: colorPersona(persona.color),
        child: Text(
          persona.name.characters.first.toUpperCase(),
          style: TextStyle(color: Colors.white, fontSize: radio * 0.9),
        ),
      );
}

/// Quién usa ahora el móvil. Al tocarlo se cambia de persona.
class PersonaActual extends StatefulWidget {
  const PersonaActual({super.key, required this.services});

  final AppServices services;

  @override
  State<PersonaActual> createState() => _PersonaActualState();
}

class _PersonaActualState extends State<PersonaActual> {
  HomeUser? _actual;
  bool _cargado = false;

  HogarService get _hogar => widget.services.hogar;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final u = await _hogar.actual();
    if (!mounted) return;
    setState(() {
      _actual = u;
      _cargado = true;
    });
  }

  Future<void> _cambiar() async {
    final personas = await _hogar.personas();
    if (!mounted) return;
    if (personas.isEmpty) {
      await editarPersona(context, _hogar);
      return _cargar();
    }
    final elegida = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (hoja) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('¿Quién usa ahora el móvil?')),
            for (final p in personas)
              ListTile(
                leading: PersonaAvatar(p),
                title: Text(p.name),
                trailing: p.id == _actual?.id ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(hoja).pop(p),
              ),
            ListTile(
              leading: const Icon(Icons.manage_accounts),
              title: const Text('Personas de la casa'),
              subtitle: const Text('Añadir, cambiar o quitar'),
              onTap: () => Navigator.of(hoja).pop(#gestionar),
            ),
          ],
        ),
      ),
    );
    if (elegida is HomeUser) await _hogar.elegir(elegida);
    if (elegida == #gestionar && mounted) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PersonasScreen(services: widget.services)),
      );
    }
    await _cargar();
  }

  @override
  Widget build(BuildContext context) {
    if (!_cargado) return const SizedBox.shrink();
    final u = _actual;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: ActionChip(
        avatar: u == null ? const Icon(Icons.person_add) : PersonaAvatar(u, radio: 12),
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 96),
          child: Text(u?.name ?? '¿Quién eres?', overflow: TextOverflow.ellipsis),
        ),
        tooltip: widget.services.cambiaDePersona ? 'Cambiar de persona' : 'Tu persona en la casa',
        onPressed: widget.services.cambiaDePersona ? _cambiar : () {},
      ),
    );
  }
}

/// Crea una persona, o cambia el nombre y el color de [persona]. Devuelve true si se ha guardado.
Future<bool> editarPersona(BuildContext context, HogarService hogar, {HomeUser? persona}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _EditarPersona(hogar: hogar, persona: persona),
    ) ??
    false;

class _EditarPersona extends StatefulWidget {
  const _EditarPersona({required this.hogar, this.persona});

  final HogarService hogar;
  final HomeUser? persona;

  @override
  State<_EditarPersona> createState() => _EditarPersonaState();
}

class _EditarPersonaState extends State<_EditarPersona> {
  late final _nombre = TextEditingController(text: widget.persona?.name);
  late int _color = widget.persona?.color ?? 0;
  String? _error;

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    try {
      final p = widget.persona;
      if (p == null) {
        await widget.hogar.crear(_nombre.text, now: DateTime.now());
      } else {
        await widget.hogar.editar(p, nombre: _nombre.text, color: _color, now: DateTime.now());
      }
      if (mounted) Navigator.of(context).pop(true);
    } on PersonaException catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.persona == null ? 'Nueva persona' : 'Cambiar persona'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.persona == null) ...[
              const Text('Su nombre saldrá en lo que haga con los productos.'),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _nombre,
              autofocus: true,
              maxLength: HogarService.maxNombre,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: 'Nombre', errorText: _error),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _guardar(),
            ),
            if (widget.persona != null)
              Wrap(
                children: [
                  for (var i = 0; i < _colores.length; i++)
                    IconButton(
                      tooltip: 'Color ${i + 1}',
                      isSelected: _color % _colores.length == i,
                      icon: Icon(Icons.circle, color: _colores[i]),
                      selectedIcon: Icon(Icons.check_circle, color: _colores[i]),
                      onPressed: () => setState(() => _color = i),
                    ),
                ],
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: _guardar, child: const Text('Guardar')),
        ],
      );
}

/// Personas de la casa: añadir, cambiar, quitar y recuperar.
class PersonasScreen extends StatefulWidget {
  const PersonasScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<PersonasScreen> createState() => _PersonasScreenState();
}

class _PersonasScreenState extends State<PersonasScreen> {
  List<HomeUser>? _todas;
  String? _actual;

  HogarService get _hogar => widget.services.hogar;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final todas = await _hogar.personas(todas: true);
    final actual = await _hogar.actual();
    if (!mounted) return;
    setState(() {
      _todas = todas;
      _actual = actual?.id;
    });
  }

  Future<void> _hacer(Future<void> Function() accion) async {
    try {
      await accion();
    } on PersonaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.mensaje)));
    }
    await _cargar();
  }

  Future<void> _quitar(HomeUser u) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('¿Quitar a ${u.name}?'),
        content: const Text('Ya no se podrá elegir. Lo que ha hecho sigue en el historial y puedes recuperar a la persona.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Quitar')),
        ],
      ),
    );
    if (si == true) await _hacer(() => _hogar.quitar(u, now: DateTime.now()));
  }

  @override
  Widget build(BuildContext context) {
    final todas = _todas;
    final quitadas = [for (final u in todas ?? <HomeUser>[]) if (!u.active) u];
    return Scaffold(
      appBar: AppBar(title: const Text('Personas de la casa')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          if (await editarPersona(context, _hogar)) await _cargar();
        },
        icon: const Icon(Icons.person_add),
        label: const Text('Añadir'),
      ),
      body: todas == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Toca una persona para que sea la que usa ahora este móvil.'),
                ),
                for (final u in todas)
                  if (u.active)
                    ListTile(
                      leading: PersonaAvatar(u),
                      title: Text(u.name),
                      subtitle: u.id == _actual ? const Text('Usa ahora el móvil') : null,
                      onTap: () => _hacer(() => _hogar.elegir(u)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Cambiar a ${u.name}',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () async {
                              if (await editarPersona(context, _hogar, persona: u)) await _cargar();
                            },
                          ),
                          IconButton(
                            tooltip: 'Quitar a ${u.name}',
                            icon: const Icon(Icons.person_remove_outlined),
                            onPressed: () => _quitar(u),
                          ),
                        ],
                      ),
                    ),
                if (quitadas.isNotEmpty) const ListTile(title: Text('Quitadas'), dense: true),
                for (final u in quitadas)
                  ListTile(
                    title: Text(u.name),
                    trailing: TextButton(
                      onPressed: () => _hacer(() => _hogar.recuperar(u, now: DateTime.now())),
                      child: const Text('Recuperar'),
                    ),
                  ),
              ],
            ),
    );
  }
}
