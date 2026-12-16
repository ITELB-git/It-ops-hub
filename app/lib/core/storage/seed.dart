import '../org/org_data.dart';
import '../sync/audit_service.dart';
import '../sync/sync_service.dart';
import 'local_store.dart';

/// Data maintenance helpers. The app ships with no data at all.
class Seeder {
  /// Removes all inventory, tickets and logs from this device (users and the
  /// organization name stay; branches and lists go back to the defaults).
  static void clearData(LocalStore store) {
    for (final t in [...SyncService.tables, ...SyncService.readOnly, 'lookups', AuditService.table, '_secrets']) {
      for (final r in store.all(t)) {
        store.hardDelete(t, r['id'].toString());
      }
    }
    OrgData.ensureDefaults();
  }
}
