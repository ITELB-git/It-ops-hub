import 'dart:convert';
import 'dart:io';

import 'package:it_ops_hub/core/config/org_settings.dart';
import 'package:it_ops_hub/core/storage/local_store.dart';

/// Fictitious sample data used only by tests and screenshots (never shipped).
void loadSampleData(LocalStore store) {
  final data = jsonDecode(File('test/fixtures/sample_data.json').readAsStringSync()) as Map<String, dynamic>;
  OrgSettings.branches = Map<String, String>.from(data.remove('branches') as Map);
  data.forEach((table, rows) => store.putMany(table, List<Map<String, dynamic>>.from(rows as List)));
}
