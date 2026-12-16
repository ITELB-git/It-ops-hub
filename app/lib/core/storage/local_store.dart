import 'dart:async';

import 'local_store_native.dart' if (dart.library.js_interop) 'local_store_web.dart' as impl;

/// Offline-first document store.
///
/// Every synced table is kept as JSON documents keyed by `id`. Rows edited on
/// this device are flagged `dirty` until the sync service pushes them to the
/// central server. The UI only ever reads from this store, so the app keeps
/// working with no network (important for remote sites and workshops).
abstract class LocalStore {
  static Future<LocalStore> open() => impl.openStore();

  List<Map<String, dynamic>> all(String table);
  Map<String, dynamic>? get(String table, String id);

  /// Inserts or replaces a document. [dirty] marks it for upload.
  void put(String table, Map<String, dynamic> row, {bool dirty = true});
  void putMany(String table, List<Map<String, dynamic>> rows, {bool dirty = false});
  void hardDelete(String table, String id);

  List<Map<String, dynamic>> dirtyRows(String table);
  void markClean(String table, Iterable<String> ids);

  String? meta(String key);
  void setMeta(String key, String? value);

  /// Emits the table name whenever that table changes.
  Stream<String> get changes;

  /// Wipes everything (used by "reset to demo data").
  void clearAll();
}

/// Shared change-notification plumbing for the implementations.
mixin ChangeNotifierStore {
  final _ctrl = StreamController<String>.broadcast();
  Stream<String> get changes => _ctrl.stream;
  void notify(String table) => _ctrl.add(table);
}
