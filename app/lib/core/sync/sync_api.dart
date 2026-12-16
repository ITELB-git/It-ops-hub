import 'package:supabase_flutter/supabase_flutter.dart';

/// The server calls the sync engine needs (see docs/API.md). Kept behind an
/// interface so the engine can be tested without a server.
abstract class SyncApi {
  /// sync_push: one result per row {id, status: ok|conflict|error, row?, message?}.
  Future<List<Map<String, dynamic>>> push(String table, List<Map<String, dynamic>> rows);

  /// sync_pull: {rows, has_more, next_since, next_after_id}.
  Future<Map<String, dynamic>> pull(String table, String since, String? afterId, int limit);

  Future<List<Map<String, dynamic>>> lookups();
  Future<Map<String, dynamic>?> orgSettings();
  Future<void> audit(String action, Map<String, dynamic> details);
}

class SupabaseSyncApi implements SyncApi {
  SupabaseSyncApi(this._c);
  final SupabaseClient _c;

  @override
  Future<List<Map<String, dynamic>>> push(String table, List<Map<String, dynamic>> rows) async =>
      List<Map<String, dynamic>>.from(await _c.rpc('sync_push', params: {'p_table': table, 'p_rows': rows}) as List);

  @override
  Future<Map<String, dynamic>> pull(String table, String since, String? afterId, int limit) async =>
      Map<String, dynamic>.from(await _c.rpc('sync_pull',
          params: {'p_table': table, 'p_since': since, 'p_after_id': afterId, 'p_limit': limit}) as Map);

  @override
  Future<List<Map<String, dynamic>>> lookups() async =>
      List<Map<String, dynamic>>.from(await _c.from('lookups').select());

  @override
  Future<Map<String, dynamic>?> orgSettings() => _c.from('org_settings').select().maybeSingle();

  @override
  Future<void> audit(String action, Map<String, dynamic> details) =>
      _c.rpc('audit_write', params: {'p_action': action, 'p_target_table': null, 'p_target_id': null, 'p_details': details});
}
