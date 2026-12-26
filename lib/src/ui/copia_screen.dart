import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app_services.dart';
import '../services/copia_service.dart';

/// Guardar una copia de los datos fuera del móvil y recuperarla.
class CopiaScreen extends StatefulWidget {
  const CopiaScreen({super.key, required this.services, this.compartir, this.elegir});

  final AppServices services;

  /// En tests, en lugar del menú de compartir: si se ha llegado a guardar.
  final Future<bool> Function(String ruta)? compartir;

  /// En tests, en lugar del selector: la ruta del archivo elegido.
  final Future<String?> Function()? elegir;

  @override
  State<CopiaScreen> createState() => _CopiaScreenState();
}

class _CopiaScreenState extends State<CopiaScreen> {
  DateTime? _ultima;
  List<CopiaInterna> _internas = const [];

  /// Lo que se está haciendo, o null.
  String? _ocupado;

  CopiaService get _copia => widget.services.copia!;

  /// Con la casa en marcha, una copia antigua pisaría lo que comparten los demás.
  bool get _enCasa => widget.services.casa?.sesion != null;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final ultima = await _copia.ultima();
    final internas = await _copia.internas();
    if (!mounted) return;
    setState(() {
      _ultima = ultima;
      _internas = internas;
    });
  }

  void _mensaje(String texto) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  Future<void> _hacer(String que, Future<void> Function() accion) async {
    if (_ocupado != null) return;
    setState(() => _ocupado = que);
    try {
      await accion();
    } on CopiaException catch (e) {
      _mensaje(e.mensaje);
    } catch (e) {
      debugPrint('[copia] $e');
      _mensaje('No se ha podido terminar. Tus datos siguen como estaban.');
    } finally {
      if (mounted) setState(() => _ocupado = null);
    }
  }

  Future<bool> _compartir(String ruta) async {
    final r = await SharePlus.instance.share(ShareParams(
      files: [XFile(ruta, mimeType: 'application/zip')],
      subject: 'Copia de Mi nevera',
    ));
    return r.status == ShareResultStatus.success;
  }

  Future<void> _guardar() => _hacer('Haciendo la copia…', () async {
        final (archivo, resumen) = await _copia.guardar(widget.services.db, ahora: DateTime.now());
        try {
          if (!await (widget.compartir ?? _compartir)(archivo.path)) return;
          await _copia.apuntarGuardada(DateTime.now());
          await _cargar();
          _mensaje('Copia enviada: ${_contenido(resumen)}.');
        } finally {
          await _copia.descartar(archivo);
        }
      });

  Future<String?> _elegir() async => (await FilePicker.pickFile(dialogTitle: 'Elige la copia de Mi nevera'))?.xFile.path;

  Future<void> _recuperar([CopiaInterna? interna]) => _hacer('Comprobando la copia…', () async {
        final ResumenCopia r;
        if (interna == null) {
          final ruta = await (widget.elegir ?? _elegir)();
          if (ruta == null) return;
          r = await _copia.preparar(ruta);
        } else {
          r = await _copia.prepararInterna(interna);
        }
        if (!mounted) return _copia.cancelar();
        final si = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('¿Recuperar esta copia?'),
            content: Text(
              'Es del ${_cuando(r.fecha)} y tiene ${_contenido(r)}.\n\n'
              'Sustituirá todo lo que hay ahora en la app. Lo de ahora se guarda en este móvil, '
              'por si quieres volver.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Recuperar')),
            ],
          ),
        );
        if (si != true) return _copia.cancelar();
        await _copia.confirmar(ahora: DateTime.now());
        // La app se vuelve a abrir con la copia: esta pantalla desaparece.
        await widget.services.casa!.reiniciar(aviso: 'Copia recuperada: ${_contenido(r)}.');
      });

  static String _n(int n, String uno, String varios) => '$n ${n == 1 ? uno : varios}';

  static String _contenido(ResumenCopia r) => [
        _n(r.productos, 'producto', 'productos'),
        _n(r.tickets, 'ticket', 'tickets'),
        _n(r.recetas, 'receta', 'recetas'),
        _n(r.fotos, 'foto', 'fotos'),
      ].join(', ');

  static String _cuando(DateTime d) =>
      '${d.day}/${d.month}/${d.year} a las ${d.hour}:${'${d.minute}'.padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final libre = _ocupado == null;
    return Scaffold(
      appBar: AppBar(title: const Text('Copia de seguridad')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'La copia lleva todo lo de este móvil: productos, lista, tickets, gastos, recetas y fotos. '
            'Guárdala fuera de él, por ejemplo en Drive. No la compartas: dentro están tus gastos.',
          ),
          const SizedBox(height: 8),
          Text(_ultima == null ? 'Todavía no has guardado ninguna.' : 'La última, el ${_cuando(_ultima!)}.'),
          const SizedBox(height: 16),
          if (_ocupado case final que?) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(que, textAlign: TextAlign.center),
            const SizedBox(height: 8),
          ],
          FilledButton.icon(
            onPressed: libre ? _guardar : null,
            icon: const Icon(Icons.save_alt),
            label: const Text('Guardar una copia'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: libre && !_enCasa ? _recuperar : null,
            icon: const Icon(Icons.settings_backup_restore),
            label: const Text('Recuperar una copia'),
          ),
          if (_enCasa)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Mientras compartes la nevera con otros móviles no se puede recuperar una copia: '
                  'cambiaría también la suya. Antes hay que borrar la casa.'),
            ),
          if (_internas.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('Guardadas solas en este móvil', style: Theme.of(context).textTheme.titleMedium),
            for (final c in _internas)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(c.completa ? 'Antes de recuperar otra copia' : 'Copia de los datos, sin fotos'),
                subtitle: Text(_cuando(c.fecha)),
                trailing: TextButton(
                  onPressed: libre && !_enCasa ? () => _recuperar(c) : null,
                  child: const Text('Volver a esta'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
