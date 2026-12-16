import '../org/org_data.dart';
import 'local_store.dart';
import 'repository.dart';

/// Converts data saved by the first versions of the app (before the unified
/// ITMS schema) into the new tables, once. Free-text custody fields (primary
/// device, phone, MiFi, SIM) become real assets assigned to the employee.
class LegacyMigration {
  static const _done = 'migr.v2';

  static int run(LocalStore store) {
    if (store.meta(_done) != null) return 0;
    var n = 0;
    String site(dynamic code) {
      final c = (code ?? 'MAIN').toString();
      final known = OrgData.siteIdOf(c);
      if (known != null) return known;
      OrgData.saveSites({
        ...{for (final s in OrgData.sites()) s['code'] as String: s['name_ar'] as String},
        c: c,
      });
      return OrgData.siteIdOf(c)!;
    }

    void put(String table, Map<String, dynamic> row) {
      writeRow(store, table, row);
      n++;
    }

    void drop(String table, String id) => store.hardDelete(table, id);

    // Devices first, so free-text custody can be matched to a real device.
    for (final d in store.all('devices')) {
      drop('devices', d['id'] as String);
      if (d['deleted'] == true) continue;
      final type = d['type'] as String?;
      put('assets', {
        'id': d['id'],
        'asset_tag': d['code'],
        'category': switch (type) {
          'network' => 'router',
          'mobile' => 'phone',
          'printer' => 'printer',
          _ => 'laptop',
        },
        'model': d['model'],
        'serial_imei': (d['serial'] as String?)?.isEmpty ?? true ? null : d['serial'],
        'site_id': site(d['branch']),
        'physical_location': d['location'],
        'os_type': d['os_type'],
        'specs_json': {
          if (d['specs'] != null) 'text': d['specs'],
          if (d['ssid'] != null) 'ssid': d['ssid'],
          if (d['admin_url'] != null) 'admin_url': d['admin_url'],
        },
        'assigned_employee_id': d['assigned_employee_id'],
        'status': d['assigned_employee_id'] != null ? 'assigned' : (d['in_warehouse'] == true ? 'in_stock' : 'deployed'),
      });
    }

    // Employees (old rows have `name` instead of `full_name_ar`).
    for (final e in store.all('employees').where((r) => r.containsKey('name') && !r.containsKey('full_name_ar'))) {
      final id = e['id'] as String;
      drop('employees', id);
      if (e['deleted'] == true) continue;
      put('employees', {
        'id': id,
        'emp_code': e['code'],
        'full_name_ar': e['name'],
        'department_id': OrgData.departmentIdOf(e['department'] as String?),
        'job_title': e['grade'],
        'site_id': site(e['branch']),
        'phone': e['phone'],
        'email': (e['email'] as String?)?.isEmpty ?? true ? null : e['email'],
        'tech_literacy': e['literacy'] ?? 'good',
        'employment_status': e['on_leave'] == true ? 'open_leave' : 'active',
        'notes': [
          if ('${e['accounts'] ?? ''}'.isNotEmpty) '${e['accounts']}',
          if ('${e['custody_status'] ?? ''}'.isNotEmpty) 'حالة العهدة سابقاً: ${e['custody_status']}',
        ].join('\n'),
      });
      // Free-text custody -> assets assigned to the employee.
      void asset(String? text, String category, List<(String, bool)> acc) {
        final t = text?.trim() ?? '';
        if (t.isEmpty || _none.contains(t)) return;
        // Reuse a real device already assigned to this employee when the text names it.
        final existing = store.all('assets').where((a) => a['assigned_employee_id'] == id).where((a) {
          final serial = '${a['serial_imei'] ?? ''}';
          final model = '${a['model'] ?? ''}';
          return (serial.isNotEmpty && t.contains(serial)) || (model.isNotEmpty && (t.contains(model) || model.contains(t)));
        }).firstOrNull;
        final aid = existing?['id'] as String? ?? newId();
        if (existing == null) {
          put('assets', {
            'id': aid,
            'category': category,
            'model': t,
            'os_type': category == 'laptop' ? e['os_type'] : null,
            'site_id': site(e['branch']),
            'assigned_employee_id': id,
            'status': 'assigned',
            'specs_json': const {},
          });
        }
        for (final (type, present) in acc) {
          put('asset_accessories', {'id': newId(), 'asset_id': aid, 'accessory_type': type, 'is_present': present});
        }
      }

      asset(e['primary_device'] as String?, 'laptop', [('charger', e['acc_charger'] == true), ('bag', e['acc_bag'] == true)]);
      asset(e['phone_info'] as String?, 'phone', [('cover', e['acc_cover'] == true), ('box', e['acc_box'] == true)]);
      asset(e['mifi_info'] as String?, 'mifi', const []);
    }

    for (final s in store.all('sims')) {
      drop('sims', s['id'] as String);
      if (s['deleted'] == true) continue;
      put('sim_cards', {
        'id': s['id'],
        'provider': _lookupCode('sim_provider', s['provider'] as String?),
        'phone_number': s['number'],
        'iccid_serial': (s['iccid'] as String?)?.isEmpty ?? true ? null : s['iccid'],
        'package_name': s['package'],
        'notes': s['owner'],
        'assigned_employee_id': s['employee_id'],
        'site_id': site(s['branch']),
        'status': s['status'] == 'inactive' ? 'spare' : 'active',
      });
    }

    for (final t in store.all('tickets').where((r) => r.containsKey('employee_name'))) {
      drop('tickets', t['id'] as String);
      if (t['deleted'] == true) continue;
      final num = int.tryParse('${t['code'] ?? ''}'.replaceAll(RegExp(r'\D'), ''));
      put('tickets', {
        'id': t['id'],
        'ticket_number': num,
        'employee_id': t['employee_id'],
        'site_id': site(t['branch']),
        'category': _lookupCode('ticket_category', t['category'] as String?),
        'description': [t['description'], if ('${t['device'] ?? ''}'.isNotEmpty) '(${t['device']})'].join(' '),
        'status': switch (t['status']) {
          'received' => 'pending',
          final String s => s,
          _ => 'pending',
        },
        'source_channel': 'it_app',
        'created_at': t['created_at'],
        'resolved_at': t['resolved_at'],
      });
    }

    for (final l in store.all('licenses')) {
      drop('licenses', l['id'] as String);
      if (l['deleted'] == true) continue;
      put('licenses_contracts', {
        'id': l['id'],
        'title': l['title'],
        'vendor_id': OrgData.vendorIdOf(l['organization'] as String?),
        'category': 'other',
        'start_date': l['starts_on'],
        'expiry_date': l['expires_on'],
      });
    }

    for (final c in store.all('clearance_reports')) {
      drop('clearance_reports', c['id'] as String);
      put('clearance_docs', {
        'id': c['id'],
        'employee_id': c['employee_id'],
        'doc_type': c['kind'] == 'clearance' ? 'final_clearance' : 'handover',
        'status': 'printed',
        'expected_json': c['snapshot'] ?? const {},
        'created_at': c['created_at'],
      });
    }

    for (final a in store.all('audit_logs')) {
      store.hardDelete('audit_logs', a['id'] as String);
      store.put('_audit', a, dirty: false);
    }
    store.setMeta(_done, DateTime.now().toUtc().toIso8601String());
    return n;
  }

  static const _none = {'-', 'لا يوجد', 'لايوجد', 'لا', 'none', 'N/A', 'n/a'};

  /// Old rows stored labels; find (or create) the lookup code for a label.
  static String _lookupCode(String list, String? label) {
    final l = (label ?? '').trim();
    if (l.isEmpty) return 'other';
    for (final r in OrgData.lookups(list, activeOnly: false)) {
      if (r['label_ar'] == l || r['code'] == l) return r['code'] as String;
    }
    OrgData.saveLookupLabels(list, [...OrgData.options(list).values, l]);
    return OrgData.lookups(list).firstWhere((r) => r['label_ar'] == l)['code'] as String;
  }
}
