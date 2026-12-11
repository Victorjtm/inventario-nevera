import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../models/scan_session.dart';
import 'capture_screen.dart';
import 'cook_screen.dart';
import 'gastos_screen.dart';
import 'pantry_screen.dart';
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

  @override
  void initState() {
    super.initState();
    _cargarPendiente();
  }

  Future<void> _cargarPendiente() async {
    final p = await widget.services.db.latestPendingScan();
    if (mounted) setState(() => _pendiente = p);
  }

  Future<void> _ir(Widget pantalla) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => pantalla));
    if (mounted) _cargarPendiente();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mi nevera')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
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
        ],
      ),
    );
  }
}
