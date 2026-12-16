import 'dart:convert';

import 'package:flutter/services.dart';

import '../config/org_settings.dart';
import '../sync/sync_service.dart';
import 'local_store.dart';

/// Optional demo data (fictitious names, no passwords) so a new team can try
/// the product before entering its own inventory.
class Seeder {
  static Future<void> loadDemo(LocalStore store) async {
    final raw = await rootBundle.loadString('assets/seed/demo.json');
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final branches = Map<String, String>.from(data.remove('branches') as Map);
    OrgSettings.branches = {...OrgSettings.branches..removeWhere((k, _) => k == 'MAIN'), ...branches};
    OrgSettings.save(store);
    data.forEach((table, rows) {
      store.putMany(table, List<Map<String, dynamic>>.from(rows as List), dirty: false);
    });
  }

  /// Removes all inventory, tickets and logs from this device (users and settings stay).
  static void clearData(LocalStore store) {
    for (final t in [...SyncService.tables, 'audit_logs', '_secrets']) {
      for (final r in store.all(t)) {
        store.hardDelete(t, r['id'].toString());
      }
    }
  }
}
