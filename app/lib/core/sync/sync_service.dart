import 'dart:convert';

import '../config/org_settings.dart';
import '../org/org_data.dart';
import '../storage/local_store.dart';
import '../storage/repository.dart';
import 'audit_service.dart';
import 'sync_api.dart';

/// Two-way sync between the device database and the central server.
///
/// * push: rows edited on this device are sent with `sync_push`. Updates
///   carry only the changed columns plus the `row_version` they were based
///   on. If someone else changed the row meanwhile the server answers
///   "conflict" with its copy; we keep the server copy and re-apply only the
///   columns changed here (field-level merge), then send again.
/// * pull: `sync_pull` per table from a snapshot cursor, so rows committed
///   late by slow transactions are never skipped. A pulled row never
///   overwrites unsent local changes: they are merged the same way.
/// * deletes are soft (`deleted_at`), so they travel like any edit.
class SyncService {
  SyncService(this._store, this._api);

  /// Order matters: parents before children (foreign keys).
  static const tables = [
    'sites',
    'departments',
    'vendors',
    'employees',
    'employee_accounts',
    'assets',
    'asset_accessories',
    'asset_events',
    'sim_cards',
    'tickets',
    'purchases',
    'it_requests',
    'vendor_inquiries',
    'licenses_contracts',
    'clearance_docs',
    'custody_movements',
    'strategies',
    'strategy_goals',
    'strategy_progress',
    'training_lessons',
    'employee_training',
    'telecom_bills',
    'document_signatures',
    'asset_files',
    'card_templates',
    'employee_cards',
    'staff_app_profiles',
  ];

  /// Pulled but never pushed (managed on the server).
  static const readOnly = ['it_users'];

  static const _batch = 100;
  final LocalStore _store;
  final SyncApi _api;

  Future<SyncResult> run() async {
    final r = SyncResult();
    for (var pass = 0; pass < 2; pass++) {
      for (final t in tables) {
        await _push(t, r);
      }
      if (r.conflicts == 0) break; // second pass only re-sends merged conflicts
    }
    await _pushAudit(r);
    for (final t in [...tables.take(3), ...readOnly, ...tables.skip(3)]) {
      await _pull(t, r);
    }
    await _pullConfig();
    _store.setMeta('sync.last', DateTime.now().toUtc().toIso8601String());
    return r;
  }

  // ------------------------------------------------------------------ push
  Map<String, dynamic> _payload(Map<String, dynamic> row) {
    final changed = (row[changedKey] as List?)?.cast<String>() ?? const [];
    final isNew = row['row_version'] == null;
    final out = <String, dynamic>{'id': row['id']};
    for (final e in row.entries) {
      if (e.key.startsWith('_') || e.key == 'updated_at' || e.key == 'sync_xid') continue;
      if (isNew || changed.contains(e.key) || e.key == 'row_version') out[e.key] = e.value;
    }
    // References to IT users that only exist on this device (standalone mode) are dropped.
    final itUsers = _store.all('it_users').map((u) => u['id']).toSet();
    for (final k in out.keys.toList()) {
      if ((k.endsWith('_it_user_id') || k.endsWith('_by_it_id') || k.endsWith('_it_id')) && out[k] != null && !itUsers.contains(out[k])) {
        out[k] = null;
      }
    }
    return out;
  }

  Future<void> _push(String table, SyncResult r) async {
    final dirty = _store.dirtyRows(table);
    for (var i = 0; i < dirty.length; i += _batch) {
      final batch = dirty.sublist(i, i + _batch > dirty.length ? dirty.length : i + _batch);
      final sent = {for (final row in batch) row['id'].toString(): row};
      final results = await _api.push(table, [for (final row in batch) _payload(row)]);
      for (final res in results) {
        final id = res['id'].toString();
        final before = sent[id]!;
        final now = _store.get(table, id) ?? before;
        final editedMeanwhile = now['updated_at'] != before['updated_at'];
        switch (res['status']) {
          case 'ok':
            r.pushed++;
            final server = Map<String, dynamic>.from(res['row'] as Map);
            if (editedMeanwhile) {
              _merge(table, server, now, alsoChanged: const []);
            } else {
              _store.put(table, server, dirty: false);
            }
            _store.setMeta('sync.error.$table.$id', null);
          case 'conflict':
            r.conflicts++;
            final server = Map<String, dynamic>.from((res['row'] ?? const {}) as Map);
            if (server.isEmpty) {
              r.errors.add('$table/$id: ${res['message']}');
            } else {
              _merge(table, server, now, alsoChanged: const []);
            }
          default:
            r.errors.add('$table/$id: ${res['message']}');
            _store.setMeta('sync.error.$table.$id', '${res['message']}');
        }
      }
    }
  }

  /// Server copy + the columns changed on this device; stays dirty to be re-sent.
  void _merge(String table, Map<String, dynamic> server, Map<String, dynamic> local, {required List<String> alsoChanged}) {
    final changed = <String>{...((local[changedKey] as List?)?.cast<String>() ?? const []), ...alsoChanged};
    _store.put(table, {
      ...server,
      for (final k in changed)
        if (local.containsKey(k)) k: local[k],
      'updated_at': local['updated_at'],
      changedKey: changed.toList()..sort(),
    });
  }

  Future<void> _pushAudit(SyncResult r) async {
    for (final e in _store.dirtyRows(AuditService.table)) {
      try {
        await _api.audit('${e['action']}', {'text': e['details'] ?? '', 'client_time': e['at'], 'offline': true});
        _store.markClean(AuditService.table, [e['id'].toString()]);
        r.pushed++;
      } catch (err) {
        r.errors.add('audit: $err');
        break;
      }
    }
  }

  // ------------------------------------------------------------------ pull
  Future<void> _pull(String table, SyncResult r) async {
    var since = _store.meta('sync.cursor.$table') ?? '0';
    String? after = _store.meta('sync.after.$table');
    while (true) {
      final page = await _api.pull(table, since, after, 500);
      final rows = List<Map<String, dynamic>>.from(page['rows'] as List);
      if (rows.isNotEmpty) {
        final dirty = {for (final d in _store.dirtyRows(table)) d['id'].toString(): d};
        final clean = <Map<String, dynamic>>[];
        for (final row in rows) {
          final local = dirty[row['id'].toString()];
          if (local == null) {
            clean.add(row);
          } else if (local['row_version'] == row['row_version']) {
            continue; // our own unsent edit is newer than this copy
          } else {
            _merge(table, row, local, alsoChanged: const []);
          }
        }
        _store.putMany(table, clean, dirty: false);
        r.pulled += rows.length;
      }
      since = '${page['next_since']}';
      after = page['next_after_id'] as String?;
      _store.setMeta('sync.cursor.$table', since);
      _store.setMeta('sync.after.$table', after);
      if (page['has_more'] != true) break;
    }
  }

  Future<void> _pullConfig() async {
    if (_store.dirtyRows('lookups').isEmpty) {
      final rows = await _api.lookups();
      if (rows.isNotEmpty) OrgData.replaceLookups(rows);
    }
    final org = await _api.orgSettings();
    if (org != null) {
      OrgSettings.orgName = (org['org_name'] ?? '') as String;
      OrgSettings.save(_store);
      _store.setMeta('cfg.allowed_email_domains', jsonEncode(org['allowed_email_domains'] ?? const []));
      _store.setMeta('cfg.request_signers', jsonEncode(org['request_signers'] ?? const []));
      _store.setMeta('cfg.accounts_email', (org['accounts_email'] ?? '').toString());
      _store.setMeta('cfg.whatsapp_number', (org['whatsapp_number'] ?? '').toString());
    }
  }

  /// First connection of a standalone install: every local row is uploaded.
  void markAllForUpload() {
    for (final t in tables) {
      final rows = _store.all(t).map((r) => {...r}..remove('row_version')).toList();
      _store.putMany(t, rows, dirty: true);
    }
  }
}

class SyncResult {
  int pushed = 0;
  int pulled = 0;
  int conflicts = 0;
  final errors = <String>[];
}
