import 'dart:convert';

import 'detected_item.dart';

/// Un escaneo (fila de la tabla `scans`). Se guarda antes de revisar para no perderlo si se cierra la app.
class ScanSession {
  const ScanSession({
    required this.id,
    required this.createdAt,
    required this.location,
    required this.photoCount,
    required this.status,
    required this.detected,
    this.accepted = const [],
  });

  final String id;
  final String createdAt; // ISO 8601
  final String location; // nevera | congelador | despensa
  final int photoCount;
  final String status; // procesando | revision | guardado | descartado | error
  final List<DetectedItem> detected;
  final List<String> accepted; // claves aceptadas al guardar

  ScanSession withStatus(String nuevoEstado) => ScanSession(
        id: id,
        createdAt: createdAt,
        location: location,
        photoCount: photoCount,
        status: nuevoEstado,
        detected: detected,
        accepted: accepted,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'created_at': createdAt,
        'location': location,
        'photo_count': photoCount,
        'status': status,
        'detected_json': jsonEncode(detected.map((d) => d.toJson()).toList()),
        'accepted_json': jsonEncode(accepted),
        'errors_json': '[]',
      };

  factory ScanSession.fromRow(Map<String, Object?> row) {
    final detectados = (jsonDecode(row['detected_json']! as String) as List)
        .map((e) => DetectedItem.fromJson((e as Map).cast<String, Object?>()))
        .toList();
    final aceptados = (jsonDecode(row['accepted_json']! as String) as List).cast<String>();
    return ScanSession(
      id: row['id']! as String,
      createdAt: row['created_at']! as String,
      location: row['location']! as String,
      photoCount: row['photo_count']! as int,
      status: row['status']! as String,
      detected: detectados,
      accepted: aceptados,
    );
  }
}
