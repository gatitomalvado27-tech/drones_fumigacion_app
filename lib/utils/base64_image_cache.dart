import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

/// Caché LRU en memoria para imágenes Base64.
///
/// Evita ejecutar `base64Decode` repetidamente en el hilo principal durante el
/// scroll de listas (Bodega, Daños de Equipos, Progreso de Predios), previniendo
/// tirones de interfaz (jank) y picos de consumo de RAM.
class Base64ImageCache {
  Base64ImageCache._();

  static const int _maxEntries = 60;
  static final LinkedHashMap<int, Uint8List> _cache =
      LinkedHashMap<int, Uint8List>();

  static Uint8List? decode(String? base64String) {
    if (base64String == null || base64String.isEmpty) return null;
    final key = Object.hash(base64String.length, base64String.hashCode);

    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // Mover al final (más reciente)
      return hit;
    }

    try {
      final commaIdx = base64String.indexOf(',');
      final clean =
          commaIdx != -1 ? base64String.substring(commaIdx + 1) : base64String;
      final bytes = base64Decode(clean);
      if (_cache.length >= _maxEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
