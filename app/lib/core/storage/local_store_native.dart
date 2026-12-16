import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'local_store.dart';

Future<LocalStore> openStore() async {
  final dir = await getApplicationSupportDirectory();
  await Directory(dir.path).create(recursive: true);
  return SqliteLocalStore(sqlite3.open(p.join(dir.path, 'it_ops_hub.db')));
}

/// SQLite implementation used on Windows, Android, iOS, macOS and Linux.
class SqliteLocalStore extends LocalStore with ChangeNotifierStore {
  SqliteLocalStore(this._db) {
    _db.execute('PRAGMA journal_mode=WAL;');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS docs (
        tbl TEXT NOT NULL,
        id TEXT NOT NULL,
        data TEXT NOT NULL,
        dirty INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (tbl, id)
      );
    ''');
    _db.execute('CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);');
  }

  /// In-memory database, used by tests.
  factory SqliteLocalStore.memory() => SqliteLocalStore(sqlite3.openInMemory());

  final Database _db;

  Map<String, dynamic> _decode(Row r) => jsonDecode(r['data'] as String) as Map<String, dynamic>;

  @override
  List<Map<String, dynamic>> all(String table) => _db.select('SELECT data FROM docs WHERE tbl = ?', [table]).map(_decode).toList();

  @override
  Map<String, dynamic>? get(String table, String id) {
    final rs = _db.select('SELECT data FROM docs WHERE tbl = ? AND id = ?', [table, id]);
    return rs.isEmpty ? null : _decode(rs.first);
  }

  @override
  void put(String table, Map<String, dynamic> row, {bool dirty = true}) {
    _db.execute('INSERT OR REPLACE INTO docs (tbl, id, data, dirty) VALUES (?, ?, ?, ?)', [
      table,
      row['id'].toString(),
      jsonEncode(row),
      dirty ? 1 : 0,
    ]);
    notify(table);
  }

  @override
  void putMany(String table, List<Map<String, dynamic>> rows, {bool dirty = false}) {
    if (rows.isEmpty) return;
    final stmt = _db.prepare('INSERT OR REPLACE INTO docs (tbl, id, data, dirty) VALUES (?, ?, ?, ?)');
    _db.execute('BEGIN');
    try {
      for (final r in rows) {
        stmt.execute([table, r['id'].toString(), jsonEncode(r), dirty ? 1 : 0]);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }
    notify(table);
  }

  @override
  void hardDelete(String table, String id) {
    _db.execute('DELETE FROM docs WHERE tbl = ? AND id = ?', [table, id]);
    notify(table);
  }

  @override
  List<Map<String, dynamic>> dirtyRows(String table) =>
      _db.select('SELECT data FROM docs WHERE tbl = ? AND dirty = 1', [table]).map(_decode).toList();

  @override
  void markClean(String table, Iterable<String> ids) {
    final stmt = _db.prepare('UPDATE docs SET dirty = 0 WHERE tbl = ? AND id = ?');
    for (final id in ids) {
      stmt.execute([table, id]);
    }
    stmt.close();
  }

  @override
  String? meta(String key) {
    final rs = _db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return rs.isEmpty ? null : rs.first['value'] as String?;
  }

  @override
  void setMeta(String key, String? value) {
    if (value == null) {
      _db.execute('DELETE FROM meta WHERE key = ?', [key]);
    } else {
      _db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [key, value]);
    }
  }

  @override
  void clearAll() {
    final tables = _db.select('SELECT DISTINCT tbl FROM docs').map((r) => r['tbl'] as String).toList();
    _db.execute('DELETE FROM docs');
    _db.execute("DELETE FROM meta WHERE key NOT LIKE 'cfg.%'");
    for (final t in tables) {
      notify(t);
    }
  }
}
