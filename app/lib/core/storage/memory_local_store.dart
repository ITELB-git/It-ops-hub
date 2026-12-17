import 'local_store.dart';

/// A store kept in memory only (the demo build: nothing is saved on the
/// visitor's device and every visit starts from the same sample data).
class MemoryLocalStore extends LocalStore with ChangeNotifierStore {
  final Map<String, Map<String, Map<String, dynamic>>> _docs = {};
  final Map<String, Set<String>> _dirty = {};
  final Map<String, String> _meta = {};

  @override
  List<Map<String, dynamic>> all(String table) =>
      (_docs[table]?.values ?? const <Map<String, dynamic>>[]).map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Map<String, dynamic>? get(String table, String id) => _docs[table]?[id];

  @override
  void put(String table, Map<String, dynamic> row, {bool dirty = true}) {
    final id = row['id'].toString();
    (_docs[table] ??= {})[id] = Map<String, dynamic>.from(row);
    if (dirty) (_dirty[table] ??= {}).add(id);
    notify(table);
  }

  @override
  void putMany(String table, List<Map<String, dynamic>> rows, {bool dirty = false}) {
    for (final r in rows) {
      final id = r['id'].toString();
      (_docs[table] ??= {})[id] = Map<String, dynamic>.from(r);
      if (dirty) (_dirty[table] ??= {}).add(id);
    }
    notify(table);
  }

  @override
  void hardDelete(String table, String id) {
    _docs[table]?.remove(id);
    _dirty[table]?.remove(id);
    notify(table);
  }

  @override
  List<Map<String, dynamic>> dirtyRows(String table) =>
      (_dirty[table] ?? {}).map((id) => _docs[table]?[id]).whereType<Map<String, dynamic>>().toList();

  @override
  void markClean(String table, Iterable<String> ids) => _dirty[table]?.removeAll(ids);

  @override
  String? meta(String key) => _meta[key];

  @override
  void setMeta(String key, String? value) => value == null ? _meta.remove(key) : _meta[key] = value;

  @override
  void clearAll() {
    final tables = _docs.keys.toList();
    _docs.clear();
    _dirty.clear();
    _meta.removeWhere((k, _) => !k.startsWith('cfg.'));
    for (final t in tables) {
      notify(t);
    }
  }
}
