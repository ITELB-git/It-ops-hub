import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/audit/domain.dart';
import '../security/app_user.dart';
import '../storage/local_store.dart';
import '../storage/repository.dart';

/// Writes the audit trail. Every sensitive action (revealing a password,
/// deleting an asset, printing a clearance form...) goes through here.
class AuditService {
  AuditService(this._store, this._client);
  static const table = 'audit_logs';
  final LocalStore _store;
  final SupabaseClient? _client;

  Future<void> log(AppUser? user, String action, [String details = '']) async {
    final e = AuditEntry(
      id: newId(),
      at: DateTime.now(),
      userName: user?.name ?? '-',
      role: user?.role.title ?? '-',
      action: action,
      details: details,
    );
    _store.put(table, e.toJson(), dirty: _client != null);
    if (_client != null) {
      try {
        await _client.rpc('write_audit', params: {'p_action': action, 'p_details': details});
        _store.markClean(table, [e.id]);
      } catch (_) {
        // stays dirty; SyncService retries later
      }
    }
  }

  List<AuditEntry> local() =>
      _store.all(table).map(AuditEntry.fromJson).toList()..sort((a, b) => b.at.compareTo(a.at));
}
