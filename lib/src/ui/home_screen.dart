import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/scan_session.dart';
import '../services/compra_foto_store.dart';
import 'capture_screen.dart';
import 'casa_screen.dart';
import 'compra_screen.dart';
import 'compras_screen.dart';
import 'cook_screen.dart';
import 'copia_screen.dart';
import 'gastos_screen.dart';
import 'historial_screen.dart';
import 'pantry_screen.dart';
import 'personas_screen.dart';
import 'saved_recipes_screen.dart';
import 'review_screen.dart';
import 'ticket_screen.dart';

/// Inicio: escanear, ver la nevera y retomar una revisión pendiente.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  ScanSession? _pendiente;
  CompraFotos? _compra;
  int _comprasHechas = 0;
  int _sinAsociar = 0;

  /// Cambia cuando puede haber cambiado la persona, para que se vuelva a leer.
  int _visita = 0;

  @override
  void initState() {
    super.initState();
    _cargarPendiente();
    widget.services.casa?.cambios.addListener(_alRecibir);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pedirPrimeraPersona());
  }

  @override
  void dispose() {
    widget.services.casa?.cambios.removeListener(_alRecibir);
    super.dispose();
  }

  void _alRecibir() {
    if (mounted) setState(() => _visita++);
  }

  /// La primera vez se pregunta quién usa la app. Se puede dejar para luego.
  Future<void> _pedirPrimeraPersona() async {
    final hogar = widget.services.hogar;
    final casa = widget.services.casa;
    if ((await hogar.personas()).isNotEmpty || !mounted) return;
    // Recién entrado en una casa, las personas están llegando.
    if (casa?.sesion != null) return;
    if (casa != null) {
      final conCodigo = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('¿Te han dado un código?'),
          content: const Text('Si alguien de tu casa ya usa la app, puedes entrar en su nevera con un código.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Empezar mi nevera')),
            FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Tengo un código')),
          ],
        ),
      );
      if (conCodigo == null || !mounted) return;
      if (conCodigo) return entrarConCodigo(context, casa);
    }
    if (await editarPersona(context, hogar) && mounted) setState(() => _visita++);
  }

  Future<void> _cargarPendiente() async {
    final p = await widget.services.db.latestPendingScan();
    final compra = await widget.services.compras?.abierta();
    final fotos = widget.services.productPhotos;
    var hechas = 0;
    var sinAsociar = 0;
    if (fotos != null) {
      for (final c in await fotos.compras.listar()) {
        if (c.fin == null) continue;
        hechas++;
        sinAsociar += await fotos.pendientes(c);
      }
    }
    if (!mounted) return;
    setState(() {
      _pendiente = p;
      _compra = compra;
      _comprasHechas = hechas;
      _sinAsociar = sinAsociar;
    });
  }

  Future<void> _ir(Widget pantalla) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => pantalla));
    if (!mounted) return;
    setState(() => _visita++);
    _cargarPendiente();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mi nevera'),
        actions: [PersonaActual(key: ValueKey(_visita), services: widget.services)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.services.casa case final casa? when casa.sesion != null) EstadoCasa(casa: casa),
          if (_pendiente != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.pending_actions),
                title: const Text('Tienes un escaneo sin revisar'),
                subtitle: Text('${_pendiente!.detected.length} productos detectados'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _ir(ReviewScreen(services: widget.services, scan: _pendiente!)),
              ),
            ),
          const SizedBox(height: 8),
          if (widget.services.compras case final compras?) ...[
            FilledButton.icon(
              onPressed: () => _ir(CompraScreen(almacen: compras)),
              icon: const Icon(Icons.shopping_cart),
              label: Text(
                _compra == null ? 'Empezar compra' : 'Seguir con la compra (fotos: ${_compra!.fotos.length})',
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_comprasHechas > 0) ...[
            FilledButton.tonalIcon(
              onPressed: () => _ir(ComprasScreen(services: widget.services)),
              icon: const Icon(Icons.photo_library),
              label: Text(
                _sinAsociar == 0 ? 'Fotos de mis compras' : 'Fotos de mis compras (sin asociar: $_sinAsociar)',
              ),
            ),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            onPressed: () => _ir(CaptureScreen(services: widget.services)),
            icon: const Icon(Icons.photo_camera),
            label: const Text('Escanear la nevera'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _ir(PantryScreen(services: widget.services)),
            icon: const Icon(Icons.kitchen),
            label: const Text('Mi nevera y la lista de la compra'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _ir(HistorialScreen(services: widget.services)),
            icon: const Icon(Icons.history),
            label: const Text('Historial de la casa'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _ir(TicketScreen(services: widget.services)),
            icon: const Icon(Icons.receipt_long),
            label: const Text('Leer un ticket de compra'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _ir(GastosScreen(services: widget.services)),
            icon: const Icon(Icons.bar_chart),
            label: const Text('Gastos y tickets guardados'),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () => _ir(CookScreen(services: widget.services)),
            icon: const Icon(Icons.soup_kitchen),
            label: const Text('Cocinar'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _ir(SavedRecipesScreen(services: widget.services)),
            icon: const Icon(Icons.menu_book),
            label: const Text('Mis recetas'),
          ),
          if (widget.services.casa case final casa?) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _ir(CasaScreen(services: widget.services)),
              icon: const Icon(Icons.devices),
              label: Text(casa.sesion == null ? 'Usar en varios móviles' : 'Móviles de la casa'),
            ),
          ],
          if (widget.services.copia != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _ir(CopiaScreen(services: widget.services)),
              icon: const Icon(Icons.save_alt),
              label: const Text('Copia de seguridad'),
            ),
          ],
        ],
      ),
    );
  }
}
