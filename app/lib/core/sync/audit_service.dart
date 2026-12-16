import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/audit/domain.dart';
import '../security/app_user.dart';
import '../storage/local_store.dart';
import '../storage/repository.dart';

/// Writes the audit trail. Every sensitive action (revealing a password,
/// deleting an asset, printing a custody form...) goes through here.
/// Connected: sent to the server's append-only `audit_logs` through
/// `audit_write()` (the server also audits row changes by itself).
/// Offline or standalone: kept on this device and sent later.
class AuditService {
  AuditService(this._store, this._client);
  static const table = '_audit';
  final LocalStore _store;
  final SupabaseClient? _client;

  Future<void> log(AppUser? user, String action, [String details = '']) async {
    final e = AuditEntry(
      id: newId(),
      at: DateTime.now(),
      userName: user?.name ?? '-',
      role: user?.role.arabicTitle ?? '-',
      action: action,
      details: details,
    );
    _store.put(table, e.toJson(), dirty: _client != null);
    if (_client != null) {
      try {
        await send(_client, e);
        _store.markClean(table, [e.id]);
      } catch (_) {
        // stays dirty; SyncService retries later
      }
    }
  }

  static Future<void> send(SupabaseClient c, AuditEntry e) => c.rpc('audit_write', params: {
        'p_action': e.action,
        'p_target_table': null,
        'p_target_id': null,
        'p_details': {'text': e.details, 'client_time': e.at.toUtc().toIso8601String()},
      });

  List<AuditEntry> local() =>
      _store.all(table).map(AuditEntry.fromJson).toList()..sort((a, b) => b.at.compareTo(a.at));
}
