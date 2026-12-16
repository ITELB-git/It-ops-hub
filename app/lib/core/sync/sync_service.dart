import 'package:supabase_flutter/supabase_flutter.dart';

import '../storage/local_store.dart';
import 'audit_service.dart';

/// Two-way sync between the device database and the central server.
///
/// * push: rows edited offline (dirty) are upserted to the server.
/// * pull: rows changed on the server since the last pull are merged in.
/// * conflicts: last write wins on `updated_at`; a local unsynced edit that
///   is newer than the server copy is kept and pushed on the next round.
class SyncService {
  SyncService(this._store, this._client);

  static const tables = ['employees', 'devices', 'sims', 'tickets', 'licenses', 'clearance_reports'];
  final LocalStore _store;
  final SupabaseClient _client;

  Future<SyncResult> run() async {
    var pushed = 0, pulled = 0;
    for (final t in tables) {
      pushed += await _push(t);
    }
    pushed += await _pushAudit();
    for (final t in tables) {
      pulled += await _pull(t);
    }
    _store.setMeta('sync.last', DateTime.now().toUtc().toIso8601String());
    return SyncResult(pushed, pulled);
  }

  Future<int> _push(String table) async {
    final rows = _store.dirtyRows(table);
    if (rows.isEmpty) return 0;
    await _client.from(table).upsert(rows);
    _store.markClean(table, rows.map((r) => r['id'].toString()));
    return rows.length;
  }

  Future<int> _pushAudit() async {
    final rows = _store.dirtyRows(AuditService.table);
    for (final r in rows) {
      await _client.rpc('write_audit', params: {'p_action': r['action'], 'p_details': r['details']});
    }
    _store.markClean(AuditService.table, rows.map((r) => r['id'].toString()));
    return rows.length;
  }

  Future<int> _pull(String table) async {
    final key = 'sync.pull.$table';
    final since = _store.meta(key) ?? '1970-01-01T00:00:00Z';
    final rows = List<Map<String, dynamic>>.from(
      await _client.from(table).select().gt('updated_at', since).order('updated_at').limit(5000),
    );
    if (rows.isEmpty) return 0;
    final dirtyIds = {for (final r in _store.dirtyRows(table)) r['id'].toString(): r};
    final toWrite = <Map<String, dynamic>>[];
    for (final r in rows) {
      final local = dirtyIds[r['id'].toString()];
      if (local != null && '${local['updated_at']}'.compareTo('${r['updated_at']}') > 0) continue;
      toWrite.add(r);
    }
    _store.putMany(table, toWrite, dirty: false);
    _store.setMeta(key, rows.last['updated_at'].toString());
    return toWrite.length;
  }

  /// Marks every local row for upload (first connection of a standalone install).
  void markAllForUpload() {
    for (final t in tables) {
      _store.putMany(t, _store.all(t), dirty: true);
    }
  }
}

class SyncResult {
  SyncResult(this.pushed, this.pulled);
  final int pushed;
  final int pulled;
}
