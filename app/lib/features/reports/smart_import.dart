import 'dart:convert';
import 'dart:typed_data';

import '../../core/io/xlsx.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import '../sims/domain.dart';
import 'data_io.dart';

/// Smart import: reads any spreadsheet or ERP export (Excel, CSV, JSON from
/// Odoo, SAP and similar), recognises which columns hold what the app
/// needs, keeps only the rows that fit the app and hands them to the normal
/// import as rows of the app's own template.
///
/// Nothing here writes data: [DataIo] checks and saves the rows.

/// One field of the app's import template and the names other systems use.
class SmartField {
  const SmartField(this.header, this.names, {this.key = false, this.multi = false});

  /// The app's column (see [DataSet.headers]).
  final String header;

  /// Column names in other files, any language, compared loosely.
  final List<String> names;

  /// The sheet is not of this kind without one of its key fields.
  final bool key;

  /// Several source columns may fill it (joined with " / ").
  final bool multi;
}

// i18n-skip-start: names to match, not shown.
const _branch = SmartField('الفرع', ['الفرع', 'فرع', 'المدينة', 'branch', 'site', 'plant', 'office', 'work location', 'company branch']);
const _notes = SmartField('ملاحظات', ['ملاحظات', 'ملاحظه', 'notes', 'note', 'remarks', 'remark', 'comment', 'comments'], multi: true);
const _holder = SmartField('الرقم الوظيفي للموظف', [
  'الرقم الوظيفي للموظف',
  'الموظف',
  'المستلم',
  'بعهده',
  'صاحب العهده',
  'المستخدم',
  'اسم الموظف',
  'assigned to',
  'employee',
  'employee name',
  'owner',
  'user',
  'custodian',
  'holder',
  'used by',
  'assigned employee',
  'employee id',
  'personnel number',
]);

/// The fields each data set can take, best names first.
const smartFields = <DataSet, List<SmartField>>{
  DataSet.devices: [
    SmartField('الرمز', [
      'الرمز',
      'رمز الجهاز',
      'رقم الاصل',
      'كود',
      'الكود',
      'كود الاصل',
      'asset tag',
      'asset code',
      'asset no',
      'asset number',
      'asset id',
      'tag',
      'inventory number',
      'inventory no',
      'equipment number',
      'asset',
      'code',
      'internal reference',
    ], key: true),
    SmartField('التصنيف', [
      'التصنيف',
      'النوع',
      'الفئه',
      'نوع الجهاز',
      'فئه الاصل',
      'category',
      'type',
      'asset class',
      'asset category',
      'asset type',
      'device type',
      'equipment category',
      'product category',
      'class',
    ]),
    SmartField('الماركة', ['الماركه', 'الشركه المصنعه', 'المصنع', 'العلامه التجاريه', 'brand', 'manufacturer', 'make', 'maker']),
    SmartField('الموديل', [
      'الموديل',
      'الطراز',
      'اسم الجهاز',
      'اسم الاصل',
      'وصف الاصل',
      'الصنف',
      'الوصف',
      'model',
      'model name',
      'model number',
      'equipment name',
      'equipment',
      'asset name',
      'asset description',
      'device name',
      'product',
      'product name',
      'item',
      'item name',
      'description',
      'name',
    ], key: true),
    SmartField('السيريال', [
      'السيريال',
      'الرقم التسلسلي',
      'سيريال',
      'serial',
      'serial number',
      'serial no',
      'sn',
      's n',
      'imei',
      'service tag',
    ], key: true),
    _branch,
    SmartField('الموقع', ['الموقع', 'المكان', 'المكتب', 'location', 'room', 'floor', 'place', 'building']),
    SmartField('النظام', ['النظام', 'نظام التشغيل', 'os', 'operating system']),
    SmartField('المواصفات', [
      'المواصفات',
      'المعالج',
      'الرام',
      'الذاكره',
      'التخزين',
      'القرص',
      'specs',
      'specifications',
      'specification',
      'configuration',
      'cpu',
      'processor',
      'ram',
      'memory',
      'storage',
      'hdd',
      'ssd',
      'disk',
    ], multi: true),
    SmartField('الحالة', ['الحاله', 'حاله الجهاز', 'status', 'state', 'stage']),
    _holder,
    _notes,
  ],
  DataSet.employees: [
    SmartField('الرقم الوظيفي', [
      'الرقم الوظيفي',
      'رقم الموظف',
      'كود الموظف',
      'employee id',
      'employee number',
      'employee no',
      'emp no',
      'emp id',
      'staff id',
      'badge id',
      'personnel number',
      'pernr',
      'identification no',
      'registration number',
      'barcode',
      'code',
    ], key: true),
    SmartField('الاسم', [
      'الاسم',
      'اسم الموظف',
      'الاسم الكامل',
      'name',
      'employee name',
      'full name',
      'employee',
      'display name',
    ], key: true),
    SmartField('القسم', ['القسم', 'الاداره', 'department', 'dept', 'org unit', 'organizational unit', 'division']),
    SmartField('الوظيفة', ['الوظيفه', 'المسمي الوظيفي', 'المنصب', 'job', 'job title', 'job position', 'position', 'designation', 'title']),
    _branch,
    SmartField('الهاتف', [
      'الهاتف',
      'رقم الهاتف',
      'الجوال',
      'الموبايل',
      'phone',
      'mobile',
      'work mobile',
      'work phone',
      'mobile phone',
      'telephone',
      'tel',
      'contact number',
      'phone number',
    ]),
    SmartField('واتساب', ['واتساب', 'whatsapp']),
    SmartField('البريد', ['البريد', 'البريد الالكتروني', 'الايميل', 'email', 'e mail', 'work email', 'mail', 'email address']),
    SmartField('الحالة', ['الحاله', 'status', 'employment status', 'state', 'active']),
    _notes,
  ],
  DataSet.sims: [
    SmartField('رقم الهاتف', [
      'رقم الشريحه',
      'رقم الهاتف',
      'الرقم',
      'الخط',
      'msisdn',
      'mobile number',
      'phone number',
      'sim number',
      'line number',
      'number',
      'line',
      'mobile',
    ], key: true),
    SmartField('المشغل', ['المشغل', 'الشبكه', 'شركه الاتصالات', 'operator', 'carrier', 'provider', 'network', 'telco']),
    SmartField('الباقة', ['الباقه', 'plan', 'package', 'tariff', 'bundle', 'rate plan']),
    SmartField('ICCID', ['iccid', 'sim serial', 'sim card number', 'رقم السيم'], key: true),
    _branch,
    SmartField('الحالة', ['الحاله', 'status', 'state']),
    _holder,
    SmartField('ملاحظات', ['ملاحظات', 'المالك', 'owner', 'notes', 'remarks'], multi: true),
  ],
  DataSet.licenses: [
    SmartField('العنوان', [
      'العنوان',
      'اسم الترخيص',
      'الترخيص',
      'الاشتراك',
      'العقد',
      'اسم العقد',
      'license',
      'license name',
      'subscription',
      'contract',
      'contract name',
      'product',
      'service',
      'title',
      'name',
      'description',
    ], key: true),
    SmartField('المورد', ['المورد', 'الجهه', 'vendor', 'supplier', 'provider', 'partner', 'publisher']),
    SmartField('التصنيف', ['التصنيف', 'النوع', 'category', 'type']),
    SmartField('تاريخ البداية', [
      'تاريخ البدايه',
      'البدايه',
      'من',
      'start',
      'start date',
      'valid from',
      'date start',
      'purchase date',
      'activation date',
    ]),
    SmartField('تاريخ الانتهاء', [
      'تاريخ الانتهاء',
      'الانتهاء',
      'ينتهي',
      'صالح حتي',
      'end',
      'end date',
      'expiry',
      'expiry date',
      'expiration',
      'expiration date',
      'valid to',
      'valid until',
      'renewal date',
      'date end',
    ], key: true),
    SmartField('المرجع', ['المرجع', 'رقم العقد', 'reference', 'ref', 'contract number', 'contract no', 'po number', 'order number']),
  ],
};

/// Words in a sheet's name that say what it holds.
const _sheetHints = <DataSet, List<String>>{
  DataSet.devices: [
    'اجهزه',
    'الاجهزه',
    'اصول',
    'الاصول',
    'عهد',
    'asset',
    'assets',
    'equipment',
    'device',
    'devices',
    'inventory',
    'hardware',
    'maintenance',
  ],
  DataSet.employees: ['موظفين', 'الموظفون', 'الموظفين', 'employee', 'employees', 'staff', 'hr', 'personnel'],
  DataSet.sims: ['شرائح', 'الشرائح', 'sim', 'sims', 'lines', 'mobile lines', 'telecom'],
  DataSet.licenses: ['تراخيص', 'التراخيص', 'عقود', 'license', 'licenses', 'contracts', 'subscriptions', 'renewals'],
};
// i18n-skip-end

// i18n-skip-start: words to match, not shown.
/// Compares names loosely: case, Arabic letter forms, diacritics, symbols.
String smartNorm(String s) {
  var t = s.toLowerCase().trim();
  t = t.replaceAll(RegExp('[\u064B-\u0652\u0640]'), '');
  t = t.replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ة', 'ه').replaceAll('ى', 'ي');
  // Odoo exports "department_id/name", "employee_id/display_name".
  t = t.replaceAll(RegExp(r'/(display_)?name$'), '').replaceAll(RegExp(r'_id$'), '');
  t = t.replaceAll(RegExp(r'[_\-./\\:()#*\[\]]+'), ' ');
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}

// i18n-skip-end
double _nameScore(String header, String name) {
  final h = smartNorm(header), n = smartNorm(name);
  if (h.isEmpty || n.isEmpty) return 0;
  if (h == n) return 1;
  if (h.replaceAll(' ', '') == n.replaceAll(' ', '')) return 0.95;
  if (n.length >= 3 && RegExp('(^| )${RegExp.escape(n)}( |\$)').hasMatch(h)) return 0.75;
  if (h.length >= 4 && RegExp('(^| )${RegExp.escape(h)}( |\$)').hasMatch(n)) return 0.6;
  return 0;
}

double fieldScore(String header, SmartField f) {
  var best = 0.0;
  for (var i = 0; i < f.names.length; i++) {
    final s = _nameScore(header, f.names[i]);
    // Earlier names are the field's usual names.
    final w = s - i * 0.002;
    if (w > best) best = w;
  }
  return best;
}

/// What the smart import made of one sheet. The person can change [set]
/// and [mapping] before importing.
class SmartSheet {
  SmartSheet({
    required this.name,
    required this.headerRow,
    required this.headers,
    required this.rows,
    required this.set,
    required this.mapping,
    required this.confidence,
  });

  final String name;

  /// Index of the header row in the sheet (rows above it are titles).
  final int headerRow;
  final List<String> headers;

  /// Data rows (below the header).
  final List<List<String>> rows;
  DataSet? set;

  /// Source column -> app field (null: ignored).
  final Map<int, String?> mapping;
  double confidence;

  List<String> samples(int col, {int n = 3}) => [
    for (final r in rows)
      if (col < r.length && r[col].trim().isNotEmpty) r[col].trim(),
  ].take(n).toList();

  /// Remembers the choice for files with the same columns.
  String get signature => headers.map(smartNorm).join('|');
}

/// A row that the smart import left out, and why.
class SkippedRow {
  const SkippedRow(this.line, this.reason);
  final int line;
  final String reason;
}

/// Rows in the app's template ready for [DataIo.check], plus what was left out.
class SmartRows {
  SmartRows(this.rows, this.skipped, this.notes);
  final List<(int, Map<String, String>)> rows;
  final List<SkippedRow> skipped;

  /// Line -> changes made to fit the app (default branch, unknown holder...).
  final Map<int, List<String>> notes;
}

abstract final class SmartImport {
  // ------------------------------------------------------------- reading
  /// Sheets of an Excel, CSV/TSV or JSON file.
  static Map<String, List<List<String>>> readAny(String fileName, Uint8List bytes) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.xlsx') || lower.endsWith('.xlsm')) return Xlsx.read(bytes);
    final text = _text(bytes);
    if (lower.endsWith('.json') || RegExp(r'^\s*[\[{]').hasMatch(text)) {
      final rows = _jsonRows(jsonDecode(text));
      return {fileName: rows};
    }
    if (lower.endsWith('.tsv') || (text.split('\n').first.contains('\t') && !text.split('\n').first.contains(','))) {
      return {
        fileName: [
          for (final l in const LineSplitter().convert(text))
            if (l.trim().isNotEmpty) l.split('\t').map((c) => c.trim()).toList(),
        ],
      };
    }
    return {fileName: Xlsx.readCsv(text)};
  }

  static String _text(Uint8List b) {
    try {
      return const Utf8Decoder().convert(b).replaceFirst('\uFEFF', '');
    } catch (_) {
      return latin1.decode(b);
    }
  }

  /// A list of records (or {"records"/"data"/"items": [...]}) as a table.
  static List<List<String>> _jsonRows(Object? data) {
    if (data is Map) {
      final m = data;
      final list = ['records', 'data', 'items', 'result', 'rows', 'value'].map((k) => m[k]).whereType<List>().firstOrNull;
      data = list ?? [m];
    }
    if (data is! List) return const [];
    final records = [
      for (final r in data)
        if (r is Map) _flatten(r),
    ];
    final keys = <String>[];
    for (final r in records) {
      for (final k in r.keys) {
        if (!keys.contains(k)) keys.add(k);
      }
    }
    return [
      keys,
      for (final r in records) [for (final k in keys) r[k] ?? ''],
    ];
  }

  static Map<String, String> _flatten(Map m, [String prefix = '']) {
    final out = <String, String>{};
    m.forEach((k, v) {
      final key = prefix.isEmpty ? '$k' : '$prefix/$k';
      if (v is Map) {
        out.addAll(_flatten(v, key));
      } else if (v is List && v.length == 2 && v.first is num && v.last is String) {
        out[key] = v.last as String; // Odoo many2one: [id, "Name"]
      } else if (v is List) {
        out[key] = v.where((x) => x is! Map).join(', ');
      } else if (v == null || v == false) {
        out[key] = '';
      } else {
        out[key] = '$v';
      }
    });
    return out;
  }

  // ------------------------------------------------------------ analysis
  /// Finds the header row, the kind of data and the column of each field in
  /// every sheet. [remembered] maps a [SmartSheet.signature] to a mapping the
  /// person confirmed before ({"set": name, "map": {"col": field}}).
  static List<SmartSheet> analyze(Map<String, List<List<String>>> sheets, {Map<String, Map<String, dynamic>> remembered = const {}}) {
    final out = <SmartSheet>[];
    for (final e in sheets.entries) {
      final rows = e.value;
      if (rows.isEmpty) continue;
      final h = _headerRow(rows);
      final headers = [for (final c in rows[h]) c.trim()];
      final data = rows.sublist(h + 1);
      final sheet = SmartSheet(name: e.key, headerRow: h, headers: headers, rows: data, set: null, mapping: {}, confidence: 0);
      final saved = remembered[sheet.signature];
      if (saved != null) {
        sheet.set = DataSet.values.where((d) => d.name == saved['set']).firstOrNull;
        final m = Map<String, dynamic>.from(saved['map'] as Map? ?? const {});
        for (var i = 0; i < headers.length; i++) {
          sheet.mapping[i] = m['$i'] as String?;
        }
        sheet.confidence = 1;
      } else {
        _guess(sheet);
      }
      out.add(sheet);
    }
    return out;
  }

  static int _headerRow(List<List<String>> rows) {
    final all = [for (final f in smartFields.values) ...f];
    var best = 0, bestScore = -1.0;
    for (var i = 0; i < rows.length && i < 15; i++) {
      final cells = rows[i].where((c) => c.trim().isNotEmpty).toList();
      if (cells.length < 2) continue;
      var s = 0.0;
      for (final c in cells) {
        if (num.tryParse(c) != null) {
          s -= 0.5;
          continue;
        }
        final m = all.map((f) => fieldScore(c, f)).fold<double>(0, (a, b) => a > b ? a : b);
        if (m >= 0.6) s += m;
      }
      if (s > bestScore) {
        bestScore = s;
        best = i;
      }
    }
    return best;
  }

  /// Best mapping of [sheet]'s columns for [set], and how well it fits.
  static (Map<int, String?>, double) mappingFor(SmartSheet sheet, DataSet set) {
    final fields = smartFields[set]!;
    final cands = <(int, SmartField, double)>[];
    for (var c = 0; c < sheet.headers.length; c++) {
      for (final f in fields) {
        final s = fieldScore(sheet.headers[c], f);
        if (s >= 0.6) cands.add((c, f, s));
      }
    }
    cands.sort((a, b) => b.$3.compareTo(a.$3));
    final map = <int, String?>{for (var c = 0; c < sheet.headers.length; c++) c: null};
    final taken = <String>{};
    var score = 0.0;
    for (final (c, f, s) in cands) {
      if (map[c] != null) continue;
      if (taken.contains(f.header) && !f.multi) continue;
      // A column that looks like a person name list is not a device model.
      map[c] = f.header;
      taken.add(f.header);
      score += f.key ? s * 2 : s;
    }
    final keys = fields.where((f) => f.key).map((f) => f.header);
    if (!keys.any(taken.contains)) return (map, 0);
    // Each data set needs its essentials.
    final ok = switch (set) {
      DataSet.employees => taken.contains('الاسم') && taken.length >= 2,
      DataSet.sims => taken.contains('رقم الهاتف'),
      DataSet.licenses => taken.contains('العنوان') && taken.contains('تاريخ الانتهاء'),
      DataSet.devices => taken.contains('الموديل') || taken.contains('السيريال') || taken.contains('الرمز'),
      DataSet.tickets => false,
    };
    if (!ok) return (map, 0);
    final hint = smartNorm(sheet.name);
    if ((_sheetHints[set] ?? const []).any((w) => RegExp('(^| )${RegExp.escape(smartNorm(w))}( |\$)').hasMatch(hint))) score += 2;
    return (map, score);
  }

  static void _guess(SmartSheet sheet) {
    DataSet? best;
    var bestScore = 0.0;
    Map<int, String?> bestMap = {};
    for (final set in DataSet.values.where((d) => d.importable)) {
      final (m, s) = mappingFor(sheet, set);
      if (s > bestScore) {
        best = set;
        bestScore = s;
        bestMap = m;
      }
    }
    sheet.set = best;
    sheet.mapping
      ..clear()
      ..addAll(bestMap);
    if (best == null) {
      for (var c = 0; c < sheet.headers.length; c++) {
        sheet.mapping[c] = null;
      }
    }
    sheet.confidence = bestScore;
  }

  // ------------------------------------------------------------- values
  // i18n-skip-start: words to match, not shown.
  /// IT asset category code for a category or model text; '' when the text
  /// names something that is not IT equipment (furniture, vehicles...);
  /// null when it says nothing either way.
  static String? categoryOf(String text) {
    final t = ' ${smartNorm(text)} ';
    bool has(List<String> words) => words.any((w) => t.contains(' ${smartNorm(w)} ') || (w.length > 5 && t.contains(smartNorm(w))));
    if (has(const [
      'furniture',
      'اثاث',
      'vehicle',
      'vehicles',
      'سياره',
      'سيارات',
      'car',
      'truck',
      'building',
      'مبني',
      'land',
      'ارض',
      'chair',
      'كرسي',
      'desk',
      'مكتب خشبي',
      'table',
      'طاوله',
      'cabinet',
      'خزانه',
      'air conditioner',
      'مكيف',
      'machinery',
      'معدات ثقيله',
      'tools',
      'stationery',
    ])) {
      return '';
    }
    const map = <String, List<String>>{
      'laptop': [
        'laptop',
        'notebook',
        'لابتوب',
        'حاسوب محمول',
        'محمول',
        'macbook',
        'thinkpad',
        'latitude',
        'elitebook',
        'probook',
        'ideapad',
        'vivobook',
        'zenbook',
        'inspiron',
        'xps',
        'chromebook',
      ],
      'desktop': [
        'desktop',
        'pc',
        'workstation',
        'computer',
        'حاسوب',
        'كمبيوتر',
        'حاسوب مكتبي',
        'مكتبي',
        'optiplex',
        'thinkcentre',
        'prodesk',
        'elitedesk',
        'imac',
        'all in one',
        'aio',
      ],
      'phone': ['phone', 'mobile', 'smartphone', 'iphone', 'galaxy', 'هاتف', 'جوال', 'موبايل', 'redmi', 'pixel'],
      'tablet': ['tablet', 'ipad', 'تابلت', 'لوحي'],
      'printer': ['printer', 'طابعه', 'laserjet', 'deskjet', 'officejet', 'mfp', 'scanner', 'ماسح', 'copier', 'ecosys', 'plotter'],
      'router': ['router', 'راوتر', 'موجه', 'gateway', 'mikrotik'],
      'mifi': ['mifi', 'ماي فاي', 'hotspot', 'dongle', 'modem'],
      'switch': ['switch', 'سويتش', 'catalyst'],
      'access_point': ['access point', 'نقطه وصول', 'unifi', 'aironet', 'ap'],
      'firewall': ['firewall', 'جدار حمايه', 'fortigate', 'sophos', 'palo alto', 'sonicwall'],
      'server': ['server', 'سيرفر', 'خادم', 'poweredge', 'proliant'],
      'ups': ['ups', 'مزود طاقه'],
      'storage': ['storage', 'nas', 'san', 'hard disk', 'external drive', 'تخزين'],
      'accessory': [
        'monitor',
        'screen',
        'شاشه',
        'keyboard',
        'mouse',
        'headset',
        'webcam',
        'projector',
        'بروجكتر',
        'docking',
        'dock',
        'charger',
        'ملحق',
      ],
      'other': ['it equipment', 'computer equipment', 'hardware', 'network equipment', 'معدات تقنيه'],
    };
    for (final e in map.entries) {
      if (has(e.value)) return e.key;
    }
    return null;
  }

  // i18n-skip-end
  static const _assetCategoryLabels = {
    'laptop': 'لابتوب',
    'desktop': 'حاسوب مكتبي',
    'phone': 'هاتف',
    'tablet': 'تابلت',
    'printer': 'طابعة',
    'router': 'راوتر',
    'mifi': 'ماي فاي',
    'switch': 'سويتش',
    'access_point': 'نقطة وصول',
    'firewall': 'جدار حماية',
    'server': 'سيرفر',
    'ups': 'UPS',
    'storage': 'تخزين',
    'accessory': 'ملحق',
    'other': 'أخرى',
  };

  // i18n-skip-start: words to match, not shown.
  static String? _status(DataSet set, String text) {
    final t = ' ${smartNorm(text)} ';
    bool has(List<String> w) => w.any((x) => t.contains(' ${smartNorm(x)} '));
    switch (set) {
      case DataSet.devices:
        if (has(['retired', 'scrapped', 'disposed', 'written off', 'obsolete', 'خارج الخدمه', 'مستبعد', 'تالف'])) {
          return AssetStatus.retired.label;
        }
        if (has(['lost', 'stolen', 'missing', 'مفقود', 'مسروق'])) return AssetStatus.lostStolen.label;
        if (has(['maintenance', 'repair', 'under repair', 'broken', 'faulty', 'صيانه', 'معطل', 'عطلان'])) {
          return AssetStatus.maintenance.label;
        }
        if (has(['in stock', 'available', 'spare', 'store', 'warehouse', 'بالمخزن', 'متاح', 'مخزن', 'new'])) {
          return AssetStatus.inStock.label;
        }
        if (has(['assigned', 'in use', 'allocated', 'issued', 'مسلم', 'مستخدم', 'بعهده'])) return AssetStatus.assigned.label;
        if (has(['deployed', 'in service', 'active', 'operational', 'في الخدمه', 'يعمل'])) return AssetStatus.deployed.label;
      case DataSet.employees:
        if (has(['resigned', 'terminated', 'left', 'inactive', 'archived', 'false', '0', 'انتهت خدمته', 'مستقيل', 'منتهي'])) {
          return EmploymentStatus.resigned.label;
        }
        if (has(['suspended', 'موقوف'])) return EmploymentStatus.suspended.label;
        if (has(['leave', 'on leave', 'اجازه'])) return EmploymentStatus.openLeave.label;
        if (has(['onboarding', 'new hire', 'قيد التعيين'])) return EmploymentStatus.onboarding.label;
        if (has(['active', 'employed', 'working', 'true', '1', 'على راس العمل', 'نشط', 'فعال'])) return EmploymentStatus.active.label;
      case DataSet.sims:
        if (has(['lost', 'مفقود'])) return SimStatus.lost.label;
        if (has(['suspended', 'blocked', 'barred', 'موقوف'])) return SimStatus.suspended.label;
        if (has(['spare', 'inactive', 'idle', 'احتياط', 'غير نشط'])) return SimStatus.inactive.label;
        if (has(['active', 'نشط', 'فعال'])) return SimStatus.active.label;
      case DataSet.licenses:
      case DataSet.tickets:
        break;
    }
    return null;
  }

  // i18n-skip-end
  static final _digits = RegExp(r'\d');

  // i18n-skip-start
  static const _totals = ['total', 'grand total', 'الاجمالي', 'المجموع', 'sum'];
  // i18n-skip-end

  /// "2027-01-31", "31/01/2027", "31.01.2027", Excel serial days.
  static String? isoDate(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    final n = num.tryParse(t);
    if (n != null && n > 20000 && n < 80000) {
      final d = DateTime(1899, 12, 30).add(Duration(days: n.toInt()));
      return _iso(d);
    }
    final iso = DateTime.tryParse(t.replaceAll('/', '-').split(' ').first);
    if (iso != null) return _iso(iso);
    final m = RegExp(r'^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4})').firstMatch(t);
    if (m != null) {
      var a = int.parse(m[1]!), b = int.parse(m[2]!);
      // Day first unless that is impossible.
      if (b > 12 && a <= 12) (a, b) = (b, a);
      if (b > 12) return null;
      return _iso(DateTime(int.parse(m[3]!), b, a));
    }
    return null;
  }

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ---------------------------------------------------------------- rows
  /// The sheet's rows as rows of the app's template, keeping only rows that
  /// fit the app. [branchOf] resolves a branch name or code (null: unknown);
  /// [hasEmployee] tells whether a holder code or name is known.
  static SmartRows build(
    SmartSheet sheet, {
    required String defaultBranch,
    required String? Function(String) branchOf,
    required bool Function(String) hasEmployee,
  }) {
    final set = sheet.set;
    final rows = <(int, Map<String, String>)>[];
    final skipped = <SkippedRow>[];
    final notes = <int, List<String>>{};
    if (set == null) return SmartRows(rows, skipped, notes);
    final headerNorm = sheet.headers.map(smartNorm).toList();
    for (var i = 0; i < sheet.rows.length; i++) {
      final cells = sheet.rows[i];
      final line = sheet.headerRow + i + 2;
      if (cells.every((c) => c.trim().isEmpty)) continue;
      // Repeated header rows and totals in ERP reports.
      if ([for (var c = 0; c < cells.length && c < headerNorm.length; c++) smartNorm(cells[c]) == headerNorm[c]].where((x) => x).length >=
          2) {
        continue;
      }
      final first = smartNorm(cells.firstWhere((c) => c.trim().isNotEmpty, orElse: () => ''));
      if (_totals.contains(first)) {
        skipped.add(SkippedRow(line, 'سطر إجمالي'));
        continue;
      }
      final v = <String, String>{for (final h in set.headers) h: ''};
      sheet.mapping.forEach((c, field) {
        if (field == null || c >= cells.length) return;
        final x = cells[c].trim();
        if (x.isEmpty) return;
        final f = smartFields[set]!.firstWhere((f) => f.header == field);
        v[field] = f.multi && v[field]!.isNotEmpty ? '${v[field]} / $x' : (v[field]!.isEmpty ? x : v[field]!);
      });
      final rowNotes = <String>[];
      String? reason;

      // Branch: known name or code, else the chosen default.
      if (set != DataSet.licenses) {
        final b = v['الفرع']!;
        final code = b.isEmpty ? null : branchOf(b);
        if (code == null && b.isNotEmpty) rowNotes.add('فرع غير معروف «$b»: سُجّل في الفرع الافتراضي');
        v['الفرع'] = code ?? defaultBranch;
      }
      // Holder: known employee or left unassigned.
      if (v.containsKey('الرقم الوظيفي للموظف')) {
        final h = v['الرقم الوظيفي للموظف']!;
        if (h.isNotEmpty && !hasEmployee(h)) {
          rowNotes.add('الموظف «$h» غير مسجل: سُجّل بدون موظف');
          v['الرقم الوظيفي للموظف'] = '';
        }
      }
      if (v.containsKey('الحالة') && v['الحالة']!.isNotEmpty) {
        final s = _status(set, v['الحالة']!);
        if (s == null) rowNotes.add('حالة غير معروفة «${v['الحالة']}»: استُخدمت الحالة الافتراضية');
        v['الحالة'] = s ?? '';
      }

      switch (set) {
        case DataSet.devices:
          final catText = v['التصنيف']!;
          var cat = catText.isEmpty ? null : categoryOf(catText);
          if (cat == '') {
            reason = 'ليس جهاز تقنية: $catText';
            break;
          }
          cat ??= categoryOf('${v['الموديل']} ${v['الماركة']}');
          if (cat == '') {
            reason = 'ليس جهاز تقنية: ${v['الموديل']}';
            break;
          }
          if (cat == null && catText.isNotEmpty) {
            reason = 'تصنيف لا يخص التقنية: $catText';
            break;
          }
          v['التصنيف'] = _assetCategoryLabels[cat ?? 'other']!;
          if (v['الموديل']!.isEmpty) {
            v['الموديل'] = [v['الماركة'], v['السيريال'], v['الرمز']].firstWhere((x) => x!.isNotEmpty, orElse: () => '')!;
          }
          if (v['الموديل']!.isEmpty) reason = 'لا يوجد اسم أو موديل أو سيريال';
        case DataSet.employees:
          final name = v['الاسم']!;
          if (name.isEmpty) {
            reason = 'لا يوجد اسم';
          } else if (!RegExp(r'[A-Za-z\u0600-\u06FF]').hasMatch(name)) {
            reason = 'الاسم ليس نصاً: $name';
          }
          final mail = v['البريد']!;
          if (mail.isNotEmpty && !mail.contains('@')) {
            rowNotes.add('بريد غير صحيح «$mail»: تُرك فارغاً');
            v['البريد'] = '';
          }
        case DataSet.sims:
          final raw = v['رقم الهاتف']!;
          final num = raw.replaceAll(RegExp(r'[^\d+]'), '');
          if (_digits.allMatches(num).length < 7) {
            reason = 'ليس رقم هاتف: $raw';
          } else {
            v['رقم الهاتف'] = num;
          }
        case DataSet.licenses:
          final end = isoDate(v['تاريخ الانتهاء']!);
          if (v['العنوان']!.isEmpty) {
            reason = 'لا يوجد اسم للترخيص';
          } else if (end == null) {
            reason = 'لا يوجد تاريخ انتهاء صالح';
          } else {
            v['تاريخ الانتهاء'] = end;
            final start = isoDate(v['تاريخ البداية']!);
            v['تاريخ البداية'] = start ?? '';
          }
        case DataSet.tickets:
          reason = 'البلاغات لا تُستورد';
      }
      if (reason != null) {
        skipped.add(SkippedRow(line, reason));
        continue;
      }
      if (rowNotes.isNotEmpty) notes[line] = rowNotes;
      rows.add((line, v));
    }
    return SmartRows(rows, skipped, notes);
  }
}
