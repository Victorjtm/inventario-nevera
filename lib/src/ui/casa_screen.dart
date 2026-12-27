import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_services.dart';
import '../models/casa.dart';
import '../models/hogar.dart';
import '../services/casa_client.dart';
import '../services/casa_service.dart';
import 'personas_screen.dart';

/// Código en grupos de 4, más fácil de leer y de dictar: "K7MP-4XRT".
String codigoLegible(String codigo) => [
      for (var i = 0; i < codigo.length; i += 4) codigo.substring(i, i + 4 > codigo.length ? codigo.length : i + 4),
    ].join('-');

const kAccesos = {Acceso.nevera: 'Solo nevera', Acceso.completo: 'Acceso completo', Acceso.dueno: 'Dueño'};

/// Una línea que dice si este móvil está al día con la casa.
class EstadoCasa extends StatelessWidget {
  const EstadoCasa({super.key, required this.casa, this.soloProblemas = false});

  final CasaService casa;

  /// No dice nada cuando todo va bien.
  final bool soloProblemas;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: casa,
        builder: (context, _) {
          final n = casa.pendientes;
          final (icono, texto) = switch (casa.estado) {
            CasaEstado.sinConexion => (
                Icons.cloud_off,
                n == 0 ? 'Sin conexión' : 'Sin conexión. Lo tuyo se enviará al volver.',
              ),
            CasaEstado.error => (Icons.sync_problem, 'No se ha podido enviar. Se reintenta solo.'),
            CasaEstado.enviando => (Icons.sync, 'Enviando…'),
            CasaEstado.alDia when casa.fotos?.lleno ?? false => (
                Icons.photo_library,
                'Al día, pero no caben más fotos en la casa. Las nuevas siguen en este móvil.',
              ),
            CasaEstado.alDia when casa.fotosPendientes > 0 => (
                Icons.photo_library,
                'Al día. Fotos por pasar: ${casa.fotosPendientes}',
              ),
            CasaEstado.alDia => (Icons.cloud_done, 'Al día con la casa'),
          };
          if (soloProblemas && (casa.estado == CasaEstado.alDia || casa.estado == CasaEstado.enviando)) {
            return const SizedBox.shrink();
          }
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Icon(icono, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(texto, style: Theme.of(context).textTheme.bodySmall)),
              ],
            ),
          );
        },
      );
}

/// Pide el código y entra en la casa. Con [recuperar], el largo que se apuntó al crearla.
Future<void> entrarConCodigo(BuildContext context, CasaService casa, {bool recuperar = false}) => showDialog<void>(
      context: context,
      builder: (_) => _EntrarConCodigo(casa: casa, recuperar: recuperar),
    );

class _EntrarConCodigo extends StatefulWidget {
  const _EntrarConCodigo({required this.casa, required this.recuperar});

  final CasaService casa;
  final bool recuperar;

  @override
  State<_EntrarConCodigo> createState() => _EntrarConCodigoState();
}

class _EntrarConCodigoState extends State<_EntrarConCodigo> {
  final _codigo = TextEditingController();
  String? _error;
  bool _entrando = false;

  @override
  void dispose() {
    _codigo.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    if (_entrando) return;
    final codigo = _codigo.text.toUpperCase().replaceAll(RegExp('[^0-9A-Z]'), '');
    if (codigo.length != (widget.recuperar ? 16 : 8)) {
      setState(() => _error = widget.recuperar ? 'Son 16 letras y números.' : 'Son 8 letras y números.');
      return;
    }
    setState(() {
      _entrando = true;
      _error = null;
    });
    try {
      // Al entrar la app se vuelve a abrir con la casa: esta ventana desaparece sola.
      await (widget.recuperar ? widget.casa.recuperar(codigo) : widget.casa.unirse(codigo));
    } on CasaException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.mensaje;
          _entrando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.recuperar ? 'Recuperar mi casa' : 'Entrar en la casa'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.recuperar
                ? 'Escribe el código de recuperación que apuntaste. El móvil anterior del dueño dejará de estar en la casa.'
                : 'Escribe o pega el código que te han dado.'),
            const SizedBox(height: 8),
            TextField(
              controller: _codigo,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
              decoration: InputDecoration(errorText: _error, errorMaxLines: 3),
              onSubmitted: (_) => _entrar(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _entrando ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(onPressed: _entrando ? null : _entrar, child: Text(_entrando ? 'Entrando…' : 'Entrar')),
        ],
      );
}

/// La casa en varios móviles: crearla, entrar, invitar y decidir quién ve qué.
class CasaScreen extends StatefulWidget {
  const CasaScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<CasaScreen> createState() => _CasaScreenState();
}

class _CasaScreenState extends State<CasaScreen> {
  List<MovilCasa>? _moviles;
  Map<String, HomeUser> _personas = {};
  String? _error;
  bool _ocupado = false;

  CasaService get _casa => widget.services.casa!;
  bool get _esDueno => _casa.sesion?.acceso == Acceso.dueno;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final personas = {for (final p in await widget.services.hogar.personas(todas: true)) p.id: p};
    if (!mounted) return;
    setState(() => _personas = personas);
    if (!_esDueno) return;
    try {
      final moviles = await _casa.moviles();
      if (!mounted) return;
      setState(() {
        _moviles = moviles;
        _error = null;
      });
    } on CasaException catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    }
  }

  Future<void> _hacer(Future<void> Function() accion) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await accion();
    } on CasaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.mensaje)));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
    if (mounted) await _cargar();
  }

  Future<bool> _confirmar(String titulo, String texto, String boton) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(titulo),
          content: Text(texto),
          actions: [
            TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(d).pop(true), child: Text(boton)),
          ],
        ),
      ) ??
      false;

  Future<void> _crear() async {
    final hogar = widget.services.hogar;
    var yo = await hogar.actual();
    if (yo == null && mounted && await editarPersona(context, hogar)) yo = await hogar.actual();
    if (yo == null || !mounted) return;
    final si = await _confirmar(
      '¿Crear la casa?',
      'Se subirán a internet los productos, la lista, el historial, los tickets con sus precios y los nombres de '
          'las personas. Las fotos se quedan en este móvil.\n\nTú decides qué ve cada móvil que invites.',
      'Crear',
    );
    if (!si) return;
    await _hacer(() async {
      final codigo = await _casa.crear(persona: yo!.id);
      if (mounted) await _verRecuperacion(codigo);
    });
  }

  Future<void> _verRecuperacion(String codigo) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (d) => AlertDialog(
          title: const Text('Apunta este código'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Sirve para recuperar la casa si pierdes este móvil. Guárdalo fuera de él y no se lo des a nadie.'),
              const SizedBox(height: 16),
              SelectableText(
                codigoLegible(codigo),
                textAlign: TextAlign.center,
                style: Theme.of(d).textTheme.titleLarge,
              ),
            ],
          ),
          actions: [FilledButton(onPressed: () => Navigator.of(d).pop(), child: const Text('Lo he apuntado'))],
        ),
      );

  Future<void> _invitar() async {
    final r = await showModalBottomSheet<(HomeUser, Acceso)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _Invitar(services: widget.services),
    );
    if (r == null) return _cargar();
    final (persona, acceso) = r;
    await _hacer(() async {
      final codigo = codigoLegible(await _casa.invitar(persona: persona.id, acceso: acceso));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Código para ${persona.name}'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(codigo, style: Theme.of(d).textTheme.headlineMedium),
              const SizedBox(height: 16),
              Text('En el otro móvil: abrir la app y tocar «Tengo un código».\n\n'
                  'Vale 24 horas y para un solo móvil. Acceso: ${kAccesos[acceso]!.toLowerCase()}.'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => SharePlus.instance.share(ShareParams(
                text: 'Código para entrar en nuestra nevera: $codigo\nAbre la app y toca «Tengo un código».',
              )),
              child: const Text('Compartir'),
            ),
            FilledButton(onPressed: () => Navigator.of(d).pop(), child: const Text('Hecho')),
          ],
        ),
      );
    });
  }

  Future<void> _quitar(MovilCasa m) async {
    final nombre = _personas[m.persona]?.name ?? m.nombre;
    if (await _confirmar(
      '¿Quitar el móvil de $nombre?',
      'Dejará de ver la casa. Lo que ha hecho sigue en el historial.',
      'Quitar',
    )) {
      await _hacer(() => _casa.quitar(m));
    }
  }

  Future<void> _acceso(MovilCasa m, Acceso a) async {
    final nombre = _personas[m.persona]?.name ?? m.nombre;
    if (a == Acceso.completo &&
        !await _confirmar(
          '¿Dar acceso completo a $nombre?',
          'Podrá ver los precios, los gastos y los tickets.',
          'Dar acceso',
        )) {
      return;
    }
    await _hacer(() => _casa.cambiarAcceso(m, a));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _casa,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: Text(_casa.sesion == null ? 'Usar en varios móviles' : 'Móviles de la casa')),
          body: Column(
            children: [
              if (_ocupado) const LinearProgressIndicator(),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: _casa.sesion == null
                      ? _sinCasa()
                      : _esDueno
                          ? _dueno()
                          : _invitado(),
                ),
              ),
            ],
          ),
        ),
      );

  List<Widget> _sinCasa() => [
        const Text(
          'Los demás verán los productos y sus fotos, y dirán qué han gastado desde su móvil. '
          'Los precios, los gastos, los tickets y las fotos con precio solo los verá quien tú autorices.',
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _ocupado ? null : _crear, child: const Text('Crear la casa')),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _ocupado ? null : () => entrarConCodigo(context, _casa),
          child: const Text('Tengo un código'),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _ocupado ? null : () => entrarConCodigo(context, _casa, recuperar: true),
          child: const Text('Recuperar mi casa'),
        ),
      ];

  List<Widget> _invitado() => [
        EstadoCasa(casa: _casa),
        const SizedBox(height: 16),
        const Text('Tienes acceso completo. Quien creó la casa decide quién entra y qué ve cada móvil.'),
        const SizedBox(height: 24),
        OutlinedButton(
          onPressed: _ocupado
              ? null
              : () async {
                  if (await _confirmar(
                    '¿Salir de la casa?',
                    'Este móvil volverá a lo que tenía antes de entrar. Para volver hará falta un código nuevo.',
                    'Salir',
                  )) {
                    await _hacer(_casa.salir);
                  }
                },
          child: const Text('Salir de la casa'),
        ),
      ];

  List<Widget> _dueno() => [
        EstadoCasa(casa: _casa),
        if (_error case final e?) Padding(padding: const EdgeInsets.all(16), child: Text(e)),
        if (_moviles == null && _error == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        for (final m in _moviles ?? const <MovilCasa>[])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: switch (_personas[m.persona]) {
              final p? => PersonaAvatar(p),
              null => const CircleAvatar(radius: 18, child: Icon(Icons.smartphone)),
            },
            title: Text(_personas[m.persona]?.name ?? m.nombre),
            subtitle: Text(m.este ? 'Este móvil · Dueño' : '${kAccesos[m.acceso]} · ${_hace(m.ultimoUso)}'),
            trailing: m.este
                ? null
                : PopupMenuButton<Object>(
                    tooltip: 'Cambiar acceso o quitar',
                    onSelected: (v) => v is Acceso ? _acceso(m, v) : _quitar(m),
                    itemBuilder: (_) => [
                      for (final a in [Acceso.nevera, Acceso.completo])
                        CheckedPopupMenuItem(value: a, checked: m.acceso == a, child: Text(kAccesos[a]!)),
                      const PopupMenuDivider(),
                      const PopupMenuItem(value: #quitar, child: Text('Quitar de la casa')),
                    ],
                  ),
          ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _ocupado ? null : _invitar,
          icon: const Icon(Icons.add),
          label: const Text('Añadir un móvil'),
        ),
        const SizedBox(height: 24),
        if (_casa.sesion?.recuperacion case final codigo?)
          TextButton(onPressed: () => _verRecuperacion(codigo), child: const Text('Ver el código de recuperación')),
        TextButton(
          onPressed: _ocupado
              ? null
              : () async {
                  if (await _confirmar(
                    '¿Borrar la casa?',
                    'Se borra de internet y los demás móviles dejan de verla. No se puede deshacer.\n\n'
                        '${_casa.sesion!.propia ? 'Este móvil conserva sus datos y sus fotos.' : 'En este móvil también se borran los productos, los tickets y las fotos. Guarda antes una copia de seguridad.'}',
                    'Borrar',
                  )) {
                    await _hacer(_casa.borrar);
                  }
                },
          child: Text('Borrar la casa', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      ];

  static String _hace(DateTime cuando) {
    final d = DateTime.now().toUtc().difference(cuando.toUtc());
    if (d.inMinutes < 2) return 'ahora';
    if (d.inHours < 1) return 'hace ${d.inMinutes} min';
    if (d.inDays < 1) return 'hace ${d.inHours} h';
    return d.inDays == 1 ? 'ayer' : 'hace ${d.inDays} días';
  }
}

/// Para quién es el móvil y qué podrá hacer.
class _Invitar extends StatefulWidget {
  const _Invitar({required this.services});

  final AppServices services;

  @override
  State<_Invitar> createState() => _InvitarState();
}

class _InvitarState extends State<_Invitar> {
  List<HomeUser> _personas = [];
  HomeUser? _persona;
  Acceso _acceso = Acceso.nevera;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar({bool elegirUltima = false}) async {
    final yo = await widget.services.hogar.actual();
    final personas = [for (final p in await widget.services.hogar.personas()) if (p.id != yo?.id) p];
    if (!mounted) return;
    setState(() {
      _personas = personas;
      if (personas.isNotEmpty && (elegirUltima || personas.length == 1)) _persona = personas.last;
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            const ListTile(title: Text('¿Para quién es el móvil?')),
            for (final p in _personas)
              ListTile(
                leading: PersonaAvatar(p),
                title: Text(p.name),
                selected: p.id == _persona?.id,
                trailing: p.id == _persona?.id ? const Icon(Icons.check) : null,
                onTap: () => setState(() => _persona = p),
              ),
            ListTile(
              leading: const Icon(Icons.person_add),
              title: const Text('Otra persona'),
              onTap: () async {
                if (await editarPersona(context, widget.services.hogar)) await _cargar(elegirUltima: true);
              },
            ),
            const Divider(),
            const ListTile(title: Text('¿Qué puede hacer?')),
            for (final (a, texto) in const [
              (Acceso.nevera, 'Ver los productos y decir qué gasta'),
              (Acceso.completo, 'También precios, gastos y tickets'),
            ])
              ListTile(
                title: Text(kAccesos[a]!),
                subtitle: Text(texto),
                selected: _acceso == a,
                trailing: _acceso == a ? const Icon(Icons.check) : null,
                onTap: () => setState(() => _acceso = a),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: FilledButton(
                onPressed: _persona == null ? null : () => Navigator.of(context).pop((_persona!, _acceso)),
                child: const Text('Crear código'),
              ),
            ),
          ],
        ),
      );
}
