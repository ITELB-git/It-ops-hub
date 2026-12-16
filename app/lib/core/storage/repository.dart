import 'dart:async';

import 'package:uuid/uuid.dart';

import 'local_store.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

/// Every synced record. Field names in [toJson] match the database columns
/// (snake_case) so the same map can be sent to the server unchanged.
abstract class Entity {
  String get id;
  Map<String, dynamic> toJson();
}

/// Generic offline-first repository over one table of the [LocalStore].
class Repository<T extends Entity> {
  Repository(this.store, this.table, this.fromJson);

  final LocalStore store;
  final String table;
  final T Function(Map<String, dynamic>) fromJson;

  List<T> list() => store
      .all(table)
      .where((r) => r['deleted'] != true)
      .map(fromJson)
      .toList();

  T? byId(String id) {
    final r = store.get(table, id);
    return r == null || r['deleted'] == true ? null : fromJson(r);
  }

  Stream<List<T>> watch() async* {
    yield list();
    yield* store.changes.where((t) => t == table).map((_) => list());
  }

  void save(T entity) {
    final json = entity.toJson()
      ..['updated_at'] = DateTime.now().toUtc().toIso8601String()
      ..['deleted'] = false;
    store.put(table, json);
  }

  /// Soft delete so the deletion is synced to the other devices.
  void delete(String id) {
    final r = store.get(table, id);
    if (r == null) return;
    store.put(table, {
      ...r,
      'deleted': true,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }
}
