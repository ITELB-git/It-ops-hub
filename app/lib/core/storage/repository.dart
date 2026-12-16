import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'local_store.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

String nowUtc() => DateTime.now().toUtc().toIso8601String();

/// Every synced record. [toJson] uses the server's column names (see
/// backend/supabase/migrations) so a local row is the server row.
abstract class Entity {
  String get id;
  Map<String, dynamic> toJson();
}

/// Bookkeeping keys kept on local rows; never sent to the server.
const changedKey = '_changed';

/// Writes [patch] over the stored row of [table] and records which columns
/// changed, so the sync can re-apply only those columns if the server copy
/// moved on in the meantime (field-level merge instead of overwriting).
void writeRow(LocalStore store, String table, Map<String, dynamic> patch) {
  final id = patch['id'].toString();
  final old = store.get(table, id);
  final changed = <String>{...?(old?[changedKey] as List?)?.cast<String>()};
  for (final e in patch.entries) {
    if (e.key == 'id' || e.key.startsWith('_')) continue;
    if (old == null || jsonEncode(old[e.key]) != jsonEncode(e.value)) changed.add(e.key);
  }
  if (old != null && changed.isEmpty) return; // nothing changed
  store.put(table, {
    ...?old,
    ...patch,
    if (old == null) 'created_at': patch['created_at'] ?? nowUtc(),
    'updated_at': nowUtc(),
    changedKey: changed.toList()..sort(),
  });
}

/// Generic offline-first repository over one table of the [LocalStore].
class Repository<T extends Entity> {
  Repository(this.store, this.table, this.fromJson);

  final LocalStore store;
  final String table;
  final T Function(Map<String, dynamic>) fromJson;

  List<T> list() => store.all(table).where((r) => r['deleted_at'] == null).map(fromJson).toList();

  T? byId(String id) {
    final r = store.get(table, id);
    return r == null || r['deleted_at'] != null ? null : fromJson(r);
  }

  Stream<List<T>> watch() async* {
    yield list();
    yield* store.changes.where((t) => t == table).map((_) => list());
  }

  void save(T entity) => writeRow(store, table, entity.toJson());

  /// Soft delete so the deletion is synced to the other devices.
  void delete(String id) {
    if (store.get(table, id) == null) return;
    writeRow(store, table, {'id': id, 'deleted_at': nowUtc()});
  }
}
