import 'dart:math';

import '../storage/local_store.dart';
import '../storage/repository.dart';

/// Reference data shared by all screens: sites (branches), departments,
/// vendors and the editable lookup lists (ticket categories, SIM operators,
/// asset categories...). Same tables as the server; synced like the rest.
class OrgData {
  static LocalStore? _store;
  static LocalStore get store => _store ?? (throw StateError('OrgData.attach() was not called'));

  static void attach(LocalStore s) {
    _store = s;
    ensureDefaults();
  }

  static List<Map<String, dynamic>> _live(String t) => store.all(t).where((r) => r['deleted_at'] == null).toList();

  // ---------------------------------------------------------------- sites
  static List<Map<String, dynamic>> sites() => _live('sites')..sort((a, b) => '${a['code']}'.compareTo('${b['code']}'));

  static String? siteIdOf(String? code) {
    if (code == null) return null;
    for (final s in sites()) {
      if (s['code'] == code) return s['id'] as String;
    }
    return null;
  }

  /// Branch code for a site id ('MAIN' when unknown, e.g. not synced yet).
  static String siteCodeOf(String? id) {
    if (id == null) return sites().isEmpty ? 'MAIN' : sites().first['code'] as String;
    final s = store.get('sites', id);
    return (s?['code'] ?? 'MAIN') as String;
  }

  static void saveSites(Map<String, String> codeToName) {
    final existing = {for (final s in store.all('sites')) s['code'] as String: s};
    for (final e in codeToName.entries) {
      final old = existing[e.key];
      writeRow(store, 'sites', {'id': old?['id'] ?? newId(), 'code': e.key, 'name_ar': e.value, 'is_active': true, 'deleted_at': null});
    }
    for (final s in existing.values) {
      if (!codeToName.containsKey(s['code']) && s['deleted_at'] == null) {
        writeRow(store, 'sites', {'id': s['id'], 'deleted_at': nowUtc()});
      }
    }
  }

  // --------------------------------------------------- departments / vendors
  static String? _idByName(String table, String col, String? name, Map<String, dynamic> extra) {
    final n = (name ?? '').trim();
    if (n.isEmpty) return null;
    for (final r in _live(table)) {
      if ('${r[col]}'.trim() == n) return r['id'] as String;
    }
    final id = newId();
    writeRow(store, table, {'id': id, col: n, ...extra});
    return id;
  }

  static String? departmentIdOf(String? name) => _idByName('departments', 'name_ar', name, const {});
  static String departmentName(String? id) => id == null ? '' : '${store.get('departments', id)?['name_ar'] ?? ''}';

  static String? vendorIdOf(String? name) => _idByName('vendors', 'name', name, const {'vendor_type': 'other'});
  static String vendorName(String? id) => id == null ? '' : '${store.get('vendors', id)?['name'] ?? ''}';

  // -------------------------------------------------------------- lookups
  /// Local id of a lookup row (the server key is list_code + code).
  static String lookupId(String list, String code) => '$list:$code';

  static List<Map<String, dynamic>> lookups(String list, {bool activeOnly = true}) =>
      store.all('lookups').where((r) => r['list_code'] == list && (!activeOnly || r['is_active'] != false)).toList()
        ..sort((a, b) => ((a['sort_order'] ?? 0) as num).compareTo((b['sort_order'] ?? 0) as num));

  /// code -> Arabic label, in display order.
  static Map<String, String> options(String list) => {for (final r in lookups(list)) r['code'] as String: r['label_ar'] as String};

  /// Code for a label or code typed by a person; unknown labels are added to the list.
  static String codeForLabel(String list, String? text) {
    final l = (text ?? '').trim();
    if (l.isEmpty) return 'other';
    for (final r in lookups(list, activeOnly: false)) {
      if (r['label_ar'] == l || r['code'] == l || '${r['label_en'] ?? ''}'.toLowerCase() == l.toLowerCase()) return r['code'] as String;
    }
    saveLookupLabels(list, [...options(list).values, l]);
    return lookups(list).firstWhere((r) => r['label_ar'] == l)['code'] as String;
  }

  /// Branch code for a code or name typed by a person, or null if unknown.
  static String? siteCodeFor(String? text) {
    final t = (text ?? '').trim();
    if (t.isEmpty) return null;
    for (final s in sites()) {
      if ('${s['code']}'.toLowerCase() == t.toLowerCase() || s['name_ar'] == t) return s['code'] as String;
    }
    return null;
  }

  static String label(String list, String? code) {
    if (code == null || code.isEmpty) return '';
    final r = store.get('lookups', lookupId(list, code));
    return (r?['label_ar'] ?? code) as String;
  }

  /// Replaces the active entries of [list] by [labels] (in order). Existing
  /// labels keep their code; removed ones are deactivated, never deleted,
  /// because old records still point to them.
  static void saveLookupLabels(String list, List<String> labels) {
    final all = lookups(list, activeOnly: false);
    final byLabel = {for (final r in all) r['label_ar'] as String: r};
    final keep = <String>{};
    for (var i = 0; i < labels.length; i++) {
      final existing = byLabel[labels[i]];
      final code = existing?['code'] as String? ?? _newCode(list);
      keep.add(code);
      _putLookup(list, code, labels[i], i + 1, true, existing?['label_en'] as String?);
    }
    for (final r in all) {
      if (!keep.contains(r['code'])) {
        _putLookup(list, r['code'] as String, r['label_ar'] as String, (r['sort_order'] ?? 99) as int, false, r['label_en'] as String?);
      }
    }
  }

  static String _newCode(String list) {
    final rnd = Random.secure();
    String c;
    do {
      c = 'c${List.generate(6, (_) => 'abcdefghijkmnpqrstuvwxyz23456789'[rnd.nextInt(32)]).join()}';
    } while (store.get('lookups', lookupId(list, c)) != null);
    return c;
  }

  static void _putLookup(String list, String code, String label, int order, bool active, String? en) => store.put('lookups', {
    'id': lookupId(list, code),
    'list_code': list,
    'code': code,
    'label_ar': label,
    'label_en': en,
    'sort_order': order,
    'is_active': active,
  });

  /// Server rows replace the local list (lookups are edited online by managers).
  static void replaceLookups(List<Map<String, dynamic>> rows) {
    for (final r in store.all('lookups')) {
      store.hardDelete('lookups', r['id'] as String);
    }
    store.putMany('lookups', [
      for (final r in rows) {...r, 'id': lookupId(r['list_code'] as String, r['code'] as String)},
    ]);
  }

  // ------------------------------------------------------------ defaults
  /// First run on this device: one site and the same generic lists the server seeds.
  static void ensureDefaults() {
    if (store.all('sites').isEmpty) {
      writeRow(store, 'sites', {'id': newId(), 'code': 'MAIN', 'name_ar': 'الفرع الرئيسي', 'site_type': 'hq', 'is_active': true});
    }
    final have = {for (final r in store.all('lookups')) r['list_code']};
    if (_defaults.keys.any((l) => !have.contains(l))) {
      final rows = <Map<String, dynamic>>[];
      _defaults.forEach((list, items) {
        if (have.contains(list)) return; // lists added in later versions get their defaults too
        for (var i = 0; i < items.length; i++) {
          final (code, ar) = items[i];
          rows.add({
            'id': lookupId(list, code),
            'list_code': list,
            'code': code,
            'label_ar': ar,
            'sort_order': code == 'other' ? 99 : i + 1,
            'is_active': true,
          });
        }
      });
      store.putMany('lookups', rows);
    }
  }

  static const _defaults = <String, List<(String, String)>>{
    'asset_category': [
      ('laptop', 'لابتوب'),
      ('desktop', 'حاسوب مكتبي'),
      ('phone', 'هاتف'),
      ('tablet', 'تابلت'),
      ('printer', 'طابعة'),
      ('router', 'راوتر'),
      ('mifi', 'ماي فاي'),
      ('switch', 'سويتش'),
      ('access_point', 'نقطة وصول'),
      ('firewall', 'جدار حماية'),
      ('server', 'سيرفر'),
      ('ups', 'UPS'),
      ('storage', 'تخزين'),
      ('accessory', 'ملحق'),
      ('other', 'أخرى'),
    ],
    'accessory_type': [
      ('charger', 'شاحن'),
      ('bag', 'شنطة'),
      ('cover', 'كفر'),
      ('box', 'كرتونة'),
      ('mouse', 'ماوس'),
      ('keyboard', 'لوحة مفاتيح'),
      ('cable', 'كابل'),
      ('other', 'أخرى'),
    ],
    'ticket_category': [
      ('hardware', 'أعطال الأجهزة'),
      ('printer', 'الطابعات'),
      ('network', 'الشبكة والإنترنت'),
      ('email_account', 'البريد والحسابات'),
      ('business_app', 'الأنظمة والتطبيقات'),
      ('phone_sim', 'الهواتف والشرائح'),
      ('security', 'أمن المعلومات'),
      ('other', 'أخرى'),
    ],
    'license_category': [
      ('software', 'ترخيص برمجيات'),
      ('domain_ssl', 'نطاق وشهادة SSL'),
      ('isp', 'عقد إنترنت'),
      ('telecom', 'ترخيص اتصالات'),
      ('security', 'اشتراك أمني'),
      ('support', 'عقد دعم وصيانة'),
      ('other', 'أخرى'),
    ],
    'vendor_type': [
      ('hardware', 'أجهزة'),
      ('telecom', 'اتصالات'),
      ('software', 'برمجيات'),
      ('maintenance', 'صيانة'),
      ('isp', 'مزود إنترنت'),
      ('cloud', 'خدمات سحابية'),
      ('other', 'أخرى'),
    ],
    'sim_provider': [('other', 'أخرى')],
    'business_system': [('odoo', 'Odoo'), ('sap', 'SAP'), ('other', 'نظام آخر')],
  };
}
