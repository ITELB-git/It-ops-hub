import 'dart:convert';
import 'dart:io';

import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/storage/legacy_migration.dart';
import 'package:it_ops_hub/core/storage/local_store.dart';

/// Fictitious sample data used only by tests and screenshots (never shipped).
/// It is written in the first app version's format and upgraded with
/// [LegacyMigration], which also tests that upgrade path.
void loadSampleData(LocalStore store) {
  final data = jsonDecode(File('test/fixtures/sample_data.json').readAsStringSync()) as Map<String, dynamic>;
  OrgData.attach(store);
  OrgData.saveSites(Map<String, String>.from(data.remove('branches') as Map));
  data.forEach((table, rows) => store.putMany(table, List<Map<String, dynamic>>.from(rows as List)));
  LegacyMigration.run(store);
}
