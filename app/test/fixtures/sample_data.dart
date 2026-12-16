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

/// Fictitious signed custody forms at each review step (screenshots only).
void addSampleCustodyDocs(LocalStore store) {
  final emps = store.all('employees')..sort((a, b) => '${a['emp_code']}'.compareTo('${b['emp_code']}'));
  final img = base64Encode(File('test/fixtures/signed_form_sample.jpg').readAsBytesSync());
  Map<String, dynamic> expected(Map<String, dynamic> e) => {
    'employee': {'id': e['id'], 'name': e['full_name_ar'], 'code': e['emp_code'], 'department': e['department']},
    'assets': [
      {
        'id': 'a1-${e['id']}',
        'tag': 'DEMO-LT-0${e['emp_code'].toString().substring(4)}',
        'category': 'laptop',
        'model': 'Laptop Core i5',
        'serial': 'SN-5CD2-1187',
      },
      {'id': 'a2-${e['id']}', 'tag': '', 'category': 'phone', 'model': 'Smart phone', 'serial': 'IMEI 35-221100-778'},
    ],
    'sims': const [],
    'accessories': [
      {'asset_id': 'a1-${e['id']}', 'type': 'charger', 'present': true},
      {'asset_id': 'a1-${e['id']}', 'type': 'bag', 'present': true},
    ],
  };
  Map<String, dynamic> reading(Map<String, dynamic> e, {String serial = 'SN-5CD2-1187'}) => {
    'employee': {'name': e['full_name_ar'], 'code': e['emp_code']},
    'assets': [
      {'tag': '', 'category': 'Laptop', 'model': 'Laptop Core i5', 'serial': serial, 'returned': false},
      {'tag': '', 'category': 'Smart phone', 'model': '', 'serial': 'IMEI 35-221100-778', 'returned': false},
    ],
    'sims': const [],
    'accessories': [
      {'asset_tag': 'SN-5CD2-1187', 'type': 'charger', 'present': true},
      {'asset_tag': 'SN-5CD2-1187', 'type': 'bag', 'present': false},
    ],
    'signature_present': true,
    'signer_name': e['full_name_ar'],
    'signed_date': '16/12/2026',
    'missing_items_notes': 'bag not received',
    'handwritten_notes': '',
  };
  final now = DateTime.now().toUtc();
  var n = 10;
  for (final (i, status) in [
    (0, 'printed'),
    (1, 'uploaded'),
    (2, 'extracted'),
    (3, 'verified'),
    (4, 'approved'),
    (5, 'extracted'),
  ].indexed) {
    final e = emps[status.$1 % emps.length];
    final id = 'cd-sample-$i';
    final key = 'clearance_docs/$id/signed.jpg';
    final signed = status.$2 != 'printed';
    if (signed) store.setMeta('file:$key', img);
    store.put('clearance_docs', {
      'id': id,
      'doc_number': 'CUS-2026-0000${n++}',
      'employee_id': e['id'],
      'doc_type': i == 4 ? 'final_clearance' : 'handover',
      'status': status.$2,
      'expected_json': expected(e),
      if (signed) ...{'signed_file_key': key, 'signed_file_sha256': 'ab12' * 16, 'signed_file_mime': 'image/jpeg'},
      if (status.$2 != 'printed' && status.$2 != 'uploaded') ...{
        'extracted_json': reading(e, serial: i == 5 ? 'SN-5CD2-1181' : 'SN-5CD2-1187'),
        'extraction_provider': 'anthropic:claude-opus-5-5',
        'field_confidence': {
          'overall': i == 5 ? 0.71 : 0.94,
          'low': i == 5 ? ['assets[0].serial'] : [],
        },
        'signature_detected': true,
      },
      'created_at': now.subtract(Duration(days: 6 - i)).toIso8601String(),
      if (status.$2 == 'approved') 'approved_at': now.toIso8601String(),
    });
  }
}
