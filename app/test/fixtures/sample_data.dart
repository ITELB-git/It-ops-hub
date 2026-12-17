import 'dart:convert';
import 'dart:io';

import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/storage/legacy_migration.dart';
import 'package:it_ops_hub/core/storage/local_store.dart';
import 'package:it_ops_hub/features/cards/domain.dart';
import 'package:it_ops_hub/features/staff_app/domain.dart';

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

/// Fictitious employee requests and purchase orders at each step (screenshots only).
void addSampleProcurement(LocalStore store) {
  final emps = store.all('employees')..sort((a, b) => '${a['emp_code']}'.compareTo('${b['emp_code']}'));
  final now = DateTime.now().toUtc();
  String ago(int d) => now.subtract(Duration(days: d)).toIso8601String();
  String day(int d) => now.add(Duration(days: d)).toIso8601String().substring(0, 10);
  final y = now.year;
  final form = base64Encode(File('test/fixtures/hr_request_form_sample.jpg').readAsBytesSync());
  store.setMeta('file:reference/signers/hr-sample.png', base64Encode(File('test/fixtures/hr_signature_sample.png').readAsBytesSync()));
  store.setMeta(
    'cfg.request_signers',
    jsonEncode([
      {
        'id': 'hr-sample',
        'name': 'مدير الموارد البشرية (تجريبي)',
        'title': 'مدير الموارد البشرية',
        'signature_key': 'reference/signers/hr-sample.png',
      },
    ]),
  );
  store.putMany('vendors', [
    {
      'id': 'vd-1',
      'name': 'شركة الحواسيب التجريبية',
      'vendor_type': 'hardware',
      'contact_name': 'م. سامي',
      'phone': '0100000001',
      'whatsapp': '+249100000001',
      'sla_terms': 'توريد خلال 7 أيام، ضمان سنة',
    },
    {
      'id': 'vd-2',
      'name': 'مورد الملحقات التجريبي',
      'vendor_type': 'hardware',
      'phone': '0100000002',
      'whatsapp': '+249100000002',
      'sla_terms': 'توريد فوري',
    },
    {'id': 'vd-3', 'name': 'مورد الطابعات التجريبي', 'vendor_type': 'maintenance', 'email': 'sales@example.com'},
  ]);
  Map<String, dynamic> req(
    int i,
    String type,
    String? cat,
    String title,
    String status, {
    String prio = 'medium',
    int qty = 1,
    String? po,
    String channel = 'it_app',
    String hr = 'verified',
    String? how,
    String? vendor,
    String? system,
  }) {
    final e = emps[i % emps.length];
    return {
      'id': 'rq-$i',
      'request_number': 'REQ-$y-${(i + 1).toString().padLeft(5, '0')}',
      'employee_id': e['id'],
      'site_id': e['site_id'],
      'request_type': type,
      'item_category': cat,
      'title': title,
      'quantity': qty,
      'priority': prio,
      'status': status,
      'source_channel': channel,
      'purchase_id': po,
      'target_system': system,
      'fulfilment': how,
      'vendor_id': vendor,
      'hr_verification': hr,
      if (hr != 'missing') 'hr_form_key': 'requests/rq-$i/form.jpg',
      if (hr != 'missing') 'hr_form_mime': 'image/jpeg',
      if (hr == 'verified') 'hr_signer': 'مدير الموارد البشرية (تجريبي)',
      if (hr == 'rejected') 'hr_verification_notes': 'التوقيع لا يطابق التوقيع المعتمد',
      if (status == 'rejected') 'decision_notes': 'خارج الميزانية',
      'created_at': ago(12 - i),
      'updated_at': ago(0),
    };
  }

  store.putMany('it_requests', [
    req(
      0,
      'new_device',
      'laptop',
      'لابتوب لموظف المبيعات الجديد',
      'submitted',
      prio: 'high',
      channel: 'email',
      hr: 'pending',
      how: 'purchase',
      vendor: 'vd-1',
    ),
    req(1, 'system_account', null, 'حساب مستخدم في Odoo — قسم المبيعات', 'submitted', system: 'odoo', hr: 'verified', how: 'action'),
    req(2, 'accessory', null, 'شاحن لابتوب بديل (الأصلي تالف)', 'submitted', channel: 'whatsapp', hr: 'missing'),
    req(3, 'upgrade', null, 'ترقية الرام إلى 16GB', 'purchasing', how: 'purchase', vendor: 'vd-2'),
    req(4, 'new_device', 'laptop', 'لابتوب للمحاسبة — برنامج ثقيل', 'ordered', prio: 'high', po: 'po-2', how: 'purchase', vendor: 'vd-1'),
    req(5, 'email_account', null, 'بريد إلكتروني لموظف جديد', 'approved', how: 'action'),
    req(6, 'new_device', 'printer', 'طابعة للفرع', 'ready', po: 'po-3', how: 'purchase', vendor: 'vd-3'),
    req(7, 'phone', 'phone', 'استبدال هاتف العمل (الشاشة مكسورة)', 'fulfilled', how: 'action'),
    req(8, 'software', null, 'رخصة برنامج تصميم', 'rejected', prio: 'low', hr: 'rejected'),
  ]);
  // A WhatsApp conversation with a vendor about rq-3: replied, invoice received.
  store.setMeta('cfg.accounts_email', 'accounts@example.com');
  store.setMeta('file:purchases/inquiries/iq-1/invoice.jpg', base64Encode(File('test/fixtures/invoice_sample.jpg').readAsBytesSync()));
  store.putMany('vendor_inquiries', [
    {
      'id': 'iq-1',
      'request_id': 'rq-3',
      'vendor_id': 'vd-2',
      'site_id': emps.first['site_id'],
      'message_text':
          'السلام عليكم مورد الملحقات التجريبي،\nنود الاستفسار عن توفر: ترقية الرام إلى 16GB\nالكمية: 1\nيرجى الرد بالتوفر والسعر ومدة التوريد، وإرسال الفاتورة إن كان متوفراً.\nالمرجع: REQ-$y-00004',
      'status': 'invoiced',
      'channel': 'whatsapp_api',
      'sent_at': ago(1),
      'replies': [
        {'at': now.subtract(const Duration(hours: 20)).toIso8601String(), 'text': 'متوفر، رام 16GB DDR4 بسعر 45، التسليم غداً'},
        {
          'at': now.subtract(const Duration(hours: 19)).toIso8601String(),
          'text': '',
          'media_key': 'purchases/inquiries/iq-1/invoice.jpg',
          'mime': 'image/jpeg',
        },
      ],
      'invoice_key': 'purchases/inquiries/iq-1/invoice.jpg',
      'invoice_mime': 'image/jpeg',
      'invoice_extracted_json': {
        'vendor_name': 'مورد الملحقات التجريبي',
        'invoice_number': 'INV-2291',
        'invoice_date': day(0),
        'currency': 'USD',
        'lines': [
          {'description': 'RAM 16GB DDR4 3200', 'quantity': 1, 'unit_price': 45, 'line_total': 45},
        ],
        'total': 45,
      },
      'quoted_amount': 45,
      'currency': 'USD',
      'created_at': ago(1),
    },
  ]);
  store.setMeta('file:purchases/po-2/invoice.jpg', base64Encode(File('test/fixtures/invoice_sample.jpg').readAsBytesSync()));
  for (var i = 0; i <= 8; i++) {
    store.setMeta('file:requests/rq-$i/form.jpg', form);
  }
  final site = emps.first['site_id'];
  Map<String, dynamic> po(
    String id,
    int n,
    String title,
    String vendor,
    String status,
    List<Map<String, dynamic>> items, {
    int created = 5,
    String? expected,
    String? received,
  }) => {
    'id': id,
    'po_number': 'PO-$y-${n.toString().padLeft(5, '0')}',
    'title': title,
    'vendor_name': vendor,
    'vendor_id': const {'شركة الحواسيب التجريبية': 'vd-1', 'مورد الملحقات التجريبي': 'vd-2', 'مورد الطابعات التجريبي': 'vd-3'}[vendor],
    'site_id': site,
    'status': status,
    'items': items,
    'currency': 'USD',
    'total_amount': items.fold<num>(0, (a, i) => a + (i['quantity'] as num) * (i['unit_price'] as num)),
    'expected_date': expected,
    'received_date': received,
    'order_date': status == 'ordered' || status == 'received' ? day(-created + 1) : null,
    'created_at': ago(created),
    'updated_at': ago(0),
  };
  store.putMany('purchases', [
    po('po-1', 1, 'ملحقات وشواحن — الربع الأول', 'مورد الملحقات التجريبي', 'pending_approval', [
      {'description': 'شاحن لابتوب 65W', 'quantity': 5, 'unit_price': 18, 'received': false},
      {'description': 'ماوس لاسلكي', 'quantity': 10, 'unit_price': 9.5, 'received': false},
    ], created: 2),
    po(
      'po-2',
      2,
      'لابتوبات المحاسبة',
      'شركة الحواسيب التجريبية',
      'ordered',
      [
        {
          'description': 'Dell Latitude 5440',
          'category': 'laptop',
          'quantity': 2,
          'unit_price': 650,
          'request_id': 'rq-4',
          'received': false,
          'hw': {'cpu': 'Core i5', 'ram': '16GB', 'storage': '512GB SSD', 'screen': '14'},
        },
      ],
      created: 9,
      expected: day(-2),
    ),
    po(
      'po-3',
      3,
      'طابعة الفرع',
      'مورد الطابعات التجريبي',
      'received',
      [
        {'description': 'HP LaserJet Pro', 'category': 'printer', 'quantity': 1, 'unit_price': 240, 'request_id': 'rq-6', 'received': true},
      ],
      created: 20,
      received: day(-3),
    ),
    po('po-4', 4, 'ترقية رامات', 'مورد الملحقات التجريبي', 'draft', [
      {'description': 'RAM DDR4 8GB', 'quantity': 4, 'unit_price': 22, 'received': false},
    ], created: 1),
  ]);
  final po2 = store.get('purchases', 'po-2')!;
  store.put('purchases', {
    ...po2,
    'invoice_key': 'purchases/po-2/invoice.jpg',
    'invoice_mime': 'image/jpeg',
    'invoice_extracted_json': {
      'vendor_name': 'Sample Computers Co.',
      'invoice_number': 'INV-2026-0418',
      'invoice_date': '2026-12-15',
      'currency': 'USD',
      'lines': [
        {
          'description': 'Dell Latitude 5440 i5/16GB/512GB',
          'quantity': 2,
          'unit_price': 650,
          'line_total': 1300,
          'serials': ['5CD4-11A2', '5CD4-11A3'],
        },
        {'description': 'Delivery', 'quantity': 1, 'unit_price': 10, 'line_total': 10, 'serials': []},
      ],
      'subtotal': 1310,
      'tax': 0,
      'total': 1310,
    },
  });
}

/// Shared network gear, who registered each device and a short history
/// (moves, handovers, transfers, upgrades) for the device screens.
void addSampleDeviceHistory(LocalStore store, {String? registeredBy}) {
  final now = DateTime.now().toUtc();
  String ago(int d) => now.subtract(Duration(days: d)).toIso8601String();
  final assets = store.all('assets')..sort((a, b) => '${a['asset_tag']}'.compareTo('${b['asset_tag']}'));
  final emps = store.all('employees')..sort((a, b) => '${a['emp_code']}'.compareTo('${b['emp_code']}'));
  final events = <Map<String, dynamic>>[];
  var n = 0;
  void ev(Map<String, dynamic> a, String type, String summary, int daysAgo, {String? employee, Map<String, dynamic>? details}) =>
      events.add({
        'id': 'ev-${n++}',
        'asset_id': a['id'],
        'event_type': type,
        'summary': summary,
        'details': details ?? const {},
        'site_id': a['site_id'],
        'employee_id': employee,
        'by_it_id': registeredBy,
        'occurred_at': ago(daysAgo),
      });
  for (final (i, a) in assets.indexed) {
    final cat = '${a['category']}';
    final shared = const {'router', 'mifi', 'switch', 'access_point', 'firewall', 'server', 'storage', 'ups', 'printer'}.contains(cat);
    store.put('assets', {
      ...a,
      'usage_scope': shared ? 'shared' : 'employee',
      if (shared) 'assigned_employee_id': null,
      if (shared && a['status'] == 'assigned') 'status': 'deployed',
      'created_by_it_id': registeredBy,
      'created_at': ago(400 - i * 20),
    });
    ev(a, 'registered', 'سُجّل الجهاز (${shared ? 'مشترك لجميع الموظفين' : 'لموظف'})', 400 - i * 20);
    if (cat == 'laptop' && emps.length > 1) {
      ev(a, 'handover', 'سُلّم إلى ${emps[0]['full_name_ar']}', 300 - i * 10, employee: emps[0]['id'] as String?);
      ev(
        a,
        'upgraded',
        'ترقية — الرام من \u20668GB\u2069 إلى \u206616GB\u2069، التخزين من \u2066256GB SSD\u2069 إلى \u2066512GB SSD\u2069',
        120,
        details: {
          'before': {'ram': '8GB', 'storage': '256GB SSD'},
          'after': {'ram': '16GB', 'storage': '512GB SSD'},
        },
      );
      if (a['assigned_employee_id'] != null && a['assigned_employee_id'] != emps[0]['id']) {
        final to = emps.firstWhere((e) => e['id'] == a['assigned_employee_id'], orElse: () => emps[1]);
        ev(a, 'transferred', 'حُوّل من ${emps[0]['full_name_ar']} إلى ${to['full_name_ar']}', 45, employee: to['id'] as String?);
      }
    }
    if (shared) ev(a, 'credentials', 'حُفظت مشفّرة: اسم المستخدم لصفحة الإعدادات، كلمة مرور صفحة الإعدادات', 399 - i * 20);
  }
  store.putMany('asset_events', events);
}

/// Group companies, phones and system accounts for the sample employees.
void addSampleEmployeeFile(LocalStore store, {String? createdBy}) {
  OrgData.saveLookupLabels('company', ['الشركة التجريبية للتجارة', 'الشركة التجريبية للخدمات']);
  final companies = OrgData.options('company').keys.toList();
  final emps = store.all('employees')..sort((a, b) => '${a['emp_code']}'.compareTo('${b['emp_code']}'));
  final now = DateTime.now().toUtc();
  final accounts = <Map<String, dynamic>>[];
  for (final (i, e) in emps.indexed) {
    store.put('employees', {
      ...e,
      'company_code': companies[i % companies.length],
      'work_phone': '09100000${(10 + i).toString()}',
      'personal_phone': '01200000${(10 + i).toString()}',
    });
    final user = 'user${i + 1}';
    accounts.addAll([
      {
        'id': 'acc-m-$i',
        'employee_id': e['id'],
        'system_code': 'email',
        'account_identifier': '$user@example.com',
        'status': 'active',
        'provisioned_at': now.subtract(Duration(days: 500 - i * 30)).toIso8601String(),
        'created_by_it_id': createdBy,
      },
      {
        'id': 'acc-o-$i',
        'employee_id': e['id'],
        'system_code': 'odoo',
        'account_identifier': user,
        'status': 'active',
        'provisioned_at': now.subtract(Duration(days: 300 - i * 20)).toIso8601String(),
        'notes': 'المبيعات والمخزون',
        'created_by_it_id': createdBy,
      },
      if (i.isEven)
        {
          'id': 'acc-s-$i',
          'employee_id': e['id'],
          'system_code': 'sap',
          'account_identifier': user.toUpperCase(),
          'status': i == 2 ? 'suspended' : 'active',
          'provisioned_at': now.subtract(const Duration(days: 90)).toIso8601String(),
          'created_by_it_id': createdBy,
        },
    ]);
  }
  store.putMany('employee_accounts', accounts);
}

/// A department strategy with plans, lessons and some completed training
/// (call after [addSampleDeviceHistory] so the upgrades are linked).
void addSampleStrategy(LocalStore store) {
  final now = DateTime.now();
  String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final start = day(now.subtract(const Duration(days: 200)));
  final end = day(now.add(const Duration(days: 165)));
  final emps = store.all('employees')..sort((a, b) => '${a['emp_code']}'.compareTo('${b['emp_code']}'));
  final levels = ['weak', 'good', 'very_good', 'weak', 'excellent', 'good'];
  for (final (i, e) in emps.indexed) {
    store.put('employees', {...e, 'tech_literacy': levels[i % levels.length]});
  }
  store.put('strategies', {
    'id': 'st-1',
    'title': 'تحديث البنية التقنية ورفع كفاءة الموظفين',
    'description': 'ترقية أجهزة الموظفين القديمة، توحيد الشبكات في الفروع، وتدريب الموظفين على أساسيات الأنظمة والأمان.',
    'scope': 'it_department',
    'period_start': start,
    'period_end': end,
    'status': 'active',
  });
  final goals = [
    ('g-1', 'ترقية أجهزة اللابتوب إلى 16GB', 'device_upgrade', 'plan', {'device_type': 'computer'}, null, -150, 60),
    ('g-2', 'شراء أجهزة جديدة للموظفين الجدد', 'device_purchase', 'plan', <String, dynamic>{}, 6, -200, 120),
    ('g-3', 'تدريب الموظفين على الأساسيات', 'training', 'plan', <String, dynamic>{}, null, -60, 90),
    ('g-4', 'توحيد أجهزة الشبكة في الفروع', 'manual', 'plan', <String, dynamic>{}, 100, -100, 20),
    ('g-5', 'الانتقال إلى البريد السحابي', 'manual', 'future', <String, dynamic>{}, null, 200, 400),
  ];
  for (final (i, g) in goals.indexed) {
    store.put('strategy_goals', {
      'id': g.$1,
      'strategy_id': 'st-1',
      'title': g.$2,
      'kind': g.$3,
      'horizon': g.$4,
      'criteria': g.$5,
      'target_count': g.$6,
      'start_date': day(now.add(Duration(days: g.$7))),
      'due_date': day(now.add(Duration(days: g.$8))),
      'status': g.$4 == 'future' ? 'planned' : 'in_progress',
      'sort_order': i,
    });
  }
  store.put('strategy_progress', {
    'id': 'sp-1',
    'goal_id': 'g-4',
    'source': 'manual',
    'summary': 'استبدال راوتر الفرع الرئيسي',
    'amount': 35,
    'occurred_at': now.subtract(const Duration(days: 30)).toUtc().toIso8601String(),
  });
  final lessons = [
    ('l-1', 'استخدام البريد الإلكتروني والتقويم', 'basic', 30),
    ('l-2', 'كلمات المرور الآمنة ورسائل التصيّد', 'basic', 20),
    ('l-3', 'حفظ الملفات على المساحة المشتركة', 'intermediate', 30),
    ('l-4', 'أساسيات نظام Odoo للمبيعات', 'intermediate', 45),
    ('l-5', 'استكشاف أعطال الشبكة البسيطة', 'advanced', 40),
  ];
  for (final (i, l) in lessons.indexed) {
    store.put('training_lessons', {'id': l.$1, 'title': l.$2, 'level': l.$3, 'duration_minutes': l.$4, 'required': true, 'sort_order': i});
  }
  if (emps.length > 2) {
    for (final (i, r) in [(emps[0]['id'], 'l-1'), (emps[0]['id'], 'l-2'), (emps[1]['id'], 'l-3')].indexed) {
      store.put('employee_training', {
        'id': 'tr-$i',
        'employee_id': r.$1,
        'lesson_id': r.$2,
        'completed_at': now.subtract(Duration(days: 20 - i)).toUtc().toIso8601String(),
      });
    }
  }
}

/// SIM types, packages and monthly prices for the sample SIMs.
void addSampleSimDetails(LocalStore store) {
  const details = [
    ('voice', 'باقة موظفين 500 دقيقة', 3000),
    ('data', 'بيانات 50GB', 4500),
    ('gps', 'تتبع مركبات 1GB', 1200),
    ('hybrid', '300 دقيقة + 10GB', 5000),
  ];
  final sims = store.all('sim_cards')..sort((a, b) => '${a['phone_number']}'.compareTo('${b['phone_number']}'));
  for (final (i, s) in sims.indexed) {
    final d = details[i % details.length];
    store.put('sim_cards', {...s, 'sim_type': d.$1, 'package_name': d.$2, 'monthly_cost': d.$3, 'currency': 'SDG'});
  }
}

/// Monthly internet / SIM bills in every status.
void addSampleBills(LocalStore store) {
  final now = DateTime.now();
  String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  store.put('vendors', {
    'id': 'v-isp',
    'name': 'مزود الإنترنت التجريبي',
    'vendor_type': 'other',
    'email': 'billing@example.com',
    'whatsapp': '+249900000001',
    'bill_service': 'internet',
    'bank_account': '0000111122223333 – البنك التجريبي',
  });
  store.put('vendors', {
    'id': 'v-tel',
    'name': 'شركة الاتصالات التجريبية',
    'vendor_type': 'other',
    'whatsapp': '+249900000002',
    'bill_service': 'sims',
    'bank_account': '4.0000 – السداد عبر تطبيق البنك التجريبي',
  });
  final site = (store.all('sites')..sort((a, b) => '${a['code']}'.compareTo('${b['code']}'))).first['id'];
  final bills = [
    ('b-1', 'internet', 'v-isp', 0, 450000, 'received', 'whatsapp', null, 'ISP-2231'),
    ('b-2', 'sims', 'v-tel', 0, 61200, 'checked', 'email', null, 'CORP-9081'),
    ('b-3', 'internet', 'v-isp', -1, 450000, 'payment_requested', 'whatsapp', 'PR-${now.year}-00007', 'ISP-2231'),
    ('b-4', 'sims', 'v-tel', -1, 58700, 'paid', 'upload', 'PR-${now.year}-00006', 'CORP-9081'),
  ];
  for (final b in bills) {
    final month = DateTime(now.year, now.month + b.$4 - 1);
    store.put('telecom_bills', {
      'id': b.$1,
      'service': b.$2,
      'vendor_id': b.$3,
      'site_id': site,
      'period_month': day(month),
      'amount': b.$6 == 'received' ? null : b.$5,
      'currency': 'SDG',
      'due_date': day(DateTime(month.year, month.month + 1, 20)),
      'status': b.$6,
      'source': b.$7,
      'payment_request_number': b.$8,
      'account_ref': b.$9,
      'bill_number': 'INV-${month.year}${month.month.toString().padLeft(2, '0')}-${b.$1.substring(2)}',
    });
  }
}

/// Backups and configuration text kept with the shared network devices.
void addSampleDeviceFiles(LocalStore store, {String? by}) {
  final now = DateTime.now().toUtc();
  var n = 0;
  for (final a in store.all('assets').where((a) => a['usage_scope'] == 'shared')) {
    store.put('asset_files', {
      'id': 'af-${n++}',
      'asset_id': a['id'],
      'kind': 'backup',
      'title': 'نسخة احتياطية قبل تحديث النظام',
      'file_name': 'backup-2026-12.backup',
      'mime': 'application/octet-stream',
      'size_bytes': 48211,
      'file_key': 'device-files/${a['id']}/af-$n/backup-2026-12.backup',
      'sensitive': true,
      'created_by_it_id': by,
      'created_at': now.subtract(const Duration(days: 9)).toIso8601String(),
    });
    store.put('asset_files', {
      'id': 'af-${n++}',
      'asset_id': a['id'],
      'kind': 'config',
      'title': 'الإعدادات الحالية (export)',
      'text_content': '/system identity set name=EXAMPLE-R1\n/ip address add address=192.0.2.1/24 interface=ether2\n',
      'sensitive': false,
      'created_by_it_id': by,
      'created_at': now.subtract(const Duration(days: 1)).toIso8601String(),
    });
  }
}

/// Two card templates and a few issued cards in different states (fictitious).
void addSampleCards(LocalStore store) {
  final now = DateTime.now();
  final vertical = CardTemplate(id: 'ct-1', name: 'بطاقة الموظف', title: 'بطاقة هوية وظيفية', isDefault: true, validityMonths: 24);
  final visitor = CardTemplate(
    id: 'ct-2',
    name: 'بطاقة متعاقد',
    type: CardType.contractor,
    landscape: true,
    primary: '#7C2D12',
    accent: '#FBBF24',
    title: 'بطاقة متعاقد مؤقت',
    validityMonths: 6,
  );
  store.put('card_templates', vertical.toJson());
  store.put('card_templates', visitor.toJson());
  final emps = store.all('employees').where((e) => e['status'] != 'resigned').take(7).toList();
  final states = [
    (CardStatus.active, 400, 2),
    (CardStatus.active, 710, 1),
    (CardStatus.active, 20, 1),
    (CardStatus.lost, 300, 1),
    (CardStatus.active, 120, 0),
    (CardStatus.revoked, 500, 1),
    (CardStatus.active, 60, 1),
  ];
  for (var i = 0; i < emps.length; i++) {
    final (status, daysAgo, printed) = states[i];
    final t = i == 4 ? visitor : vertical;
    final issued = now.subtract(Duration(days: daysAgo));
    store.put(
      'employee_cards',
      EmployeeCard(
        id: 'ec-$i',
        number: 'CARD-${issued.year}-${(i + 1).toString().padLeft(5, '0')}',
        employeeId: emps[i]['id'] as String,
        templateId: t.id,
        reason: i == 3 ? CardReason.newCard : (i == 6 ? CardReason.renewal : CardReason.newCard),
        issuedAt: issued,
        expiresAt: DateTime(issued.year, issued.month + t.validityMonths, issued.day),
        status: status,
        statusReason: status == CardStatus.lost ? 'أبلغ الموظف بفقدها' : (status == CardStatus.revoked ? 'انتهاء العقد' : ''),
        printedCount: printed,
      ).toJson(),
    );
  }
}

/// A published staff-app design (fictitious company).
void addSampleStaffApp(LocalStore store) {
  store.put(
    'staff_app_profiles',
    StaffAppProfile(
      id: 'sa-1',
      appName: 'دعم الموظفين',
      companyName: 'الشركة التجريبية للتجارة',
      tagline: 'بلاغات الأعطال وطلبات الأجهزة والحسابات',
      primary: '#0F766E',
      accent: '#FBBF24',
      welcome: 'أبلغنا عن أي مشكلة تقنية وسنتابعها معك',
      supportPhone: '+249 100 000 000',
      supportWhatsapp: '+249 100 000 000',
      services: const ['tickets', 'requests', 'my_items', 'my_devices', 'contact'],
      publicUrl: 'https://it.example.com',
      published: true,
      publishedAt: DateTime.now().subtract(const Duration(days: 1)),
      version: 3,
    ).toJson(),
  );
}
