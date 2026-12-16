import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'local_store.dart';

Future<LocalStore> openStore() async => WebLocalStore(await SharedPreferences.getInstance());

/// Browser implementation (preview / PWA build). Data is kept in localStorage.
class WebLocalStore extends LocalStore with ChangeNotifierStore {
  WebLocalStore(this._prefs) {
    final raw = _prefs.getString(_key);
    if (raw != null) {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      (m['docs'] as Map<String, dynamic>).forEach((t, rows) {
        _docs[t] = (rows as Map<String, dynamic>).map((k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)));
      });
      (m['dirty'] as Map<String, dynamic>).forEach((t, ids) => _dirty[t] = Set<String>.from(ids as List));
      _meta.addAll(Map<String, String>.from(m['meta'] as Map));
    }
  }

  static const _key = 'it_ops_hub_store_v1';
  final SharedPreferences _prefs;
  final Map<String, Map<String, Map<String, dynamic>>> _docs = {};
  final Map<String, Set<String>> _dirty = {};
  final Map<String, String> _meta = {};

  void _persist() => _prefs.setString(
        _key,
        jsonEncode({
          'docs': _docs,
          'dirty': _dirty.map((k, v) => MapEntry(k, v.toList())),
          'meta': _meta,
        }),
      );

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
    _persist();
    notify(table);
  }

  @override
  void putMany(String table, List<Map<String, dynamic>> rows, {bool dirty = false}) {
    for (final r in rows) {
      final id = r['id'].toString();
      (_docs[table] ??= {})[id] = Map<String, dynamic>.from(r);
      if (dirty) (_dirty[table] ??= {}).add(id);
    }
    _persist();
    notify(table);
  }

  @override
  void hardDelete(String table, String id) {
    _docs[table]?.remove(id);
    _dirty[table]?.remove(id);
    _persist();
    notify(table);
  }

  @override
  List<Map<String, dynamic>> dirtyRows(String table) =>
      (_dirty[table] ?? {}).map((id) => _docs[table]?[id]).whereType<Map<String, dynamic>>().toList();

  @override
  void markClean(String table, Iterable<String> ids) {
    _dirty[table]?.removeAll(ids);
    _persist();
  }

  @override
  String? meta(String key) => _meta[key];

  @override
  void setMeta(String key, String? value) {
    value == null ? _meta.remove(key) : _meta[key] = value;
    _persist();
  }

  @override
  void clearAll() {
    final tables = _docs.keys.toList();
    _docs.clear();
    _dirty.clear();
    _meta.removeWhere((k, _) => !k.startsWith('cfg.'));
    _persist();
    for (final t in tables) {
      notify(t);
    }
  }
}
