import '../sync/sync_service.dart';
import 'local_store.dart';

/// Data maintenance helpers. The app ships with no data at all.
class Seeder {
  /// Removes all inventory, tickets and logs from this device (users and settings stay).
  static void clearData(LocalStore store) {
    for (final t in [...SyncService.tables, 'audit_logs', '_secrets']) {
      for (final r in store.all(t)) {
        store.hardDelete(t, r['id'].toString());
      }
    }
  }
}
