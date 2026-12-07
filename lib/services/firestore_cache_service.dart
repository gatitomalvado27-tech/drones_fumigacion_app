import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';

/// Servicio centralizado de optimización de streams de Firestore.
///
/// Evita dos problemas críticos de rendimiento en Flutter:
/// 1. Recrear `.snapshots()` dentro de `build()`, lo que reinicia el `StreamBuilder`
///    a `ConnectionState.waiting`, destruye `TextField`s activos y provoca parpadeos.
/// 2. Abrir múltiples listeners duplicados sobre la misma colección (`servicios`,
///    `clientes`, `transacciones`, etc.) al mantener varias pestañas en memoria.
class FirestoreCacheService {
  FirestoreCacheService._();
  static final FirestoreCacheService instance = FirestoreCacheService._();

  final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>> _streams = {};
  final Map<String, QuerySnapshot<Map<String, dynamic>>> _ultimosSnapshots = {};
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>> _subs = {};

  /// Retorna siempre la MISMA instancia de `Stream` para [coleccion], manteniendo
  /// en caché el último `QuerySnapshot` recibido para carga instantánea sin parpadeo.
  Stream<QuerySnapshot<Map<String, dynamic>>> collectionStream(String coleccion) {
    return _streams.putIfAbsent(coleccion, () {
      final controller = StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast(
        onListen: () {},
      );

      _subs[coleccion] = FirebaseFirestore.instance
          .collection(coleccion)
          .snapshots()
          .listen(
        (snap) {
          _ultimosSnapshots[coleccion] = snap;
          if (!controller.isClosed) {
            controller.add(snap);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!controller.isClosed) {
            controller.addError(error, stack);
          }
        },
      );

      return controller.stream;
    });
  }

  /// Último snapshot en memoria para usar como `initialData` en `StreamBuilder`.
  QuerySnapshot<Map<String, dynamic>>? lastSnapshot(String coleccion) {
    return _ultimosSnapshots[coleccion];
  }

  /// Normaliza texto quitando tildes/diacríticos y pasándolo a minúsculas para
  /// búsquedas rápidas e intuitivas (ej. "julian" encuentra "Julián").
  static String normalizarBusqueda(String input) {
    if (input.isEmpty) return '';
    return input
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .trim();
  }
}
