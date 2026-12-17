import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

/// Screen grouping of asset categories.
enum DeviceType {
  network('network', 'شبكات وسيرفرات'),
  computer('computer', 'لابتوب / حاسوب مكتبي'),
  mobile('mobile', 'هاتف جوال / تابلت'),
  printer('printer', 'طابعة'),
  other('other', 'أخرى');

  const DeviceType(this.db, this.label);
  final String db;
  final String label;

  static DeviceType ofCategory(String c) => switch (c) {
    'router' || 'mifi' || 'switch' || 'access_point' || 'firewall' || 'server' || 'storage' || 'ups' => network,
    'laptop' || 'desktop' => computer,
    'phone' || 'tablet' => mobile,
    'printer' => printer,
    _ => other,
  };

  /// Network gear keeps an admin panel password; others keep an OS/login password.
  String get secretKind => this == network || this == printer || this == other ? 'admin_password' : 'os_password';

  /// The credentials kept (encrypted) for this kind of device, with their labels.
  List<(String, String)> get credentials => switch (this) {
    network => const [
      ('admin_username', 'اسم المستخدم لصفحة الإعدادات'),
      ('admin_password', 'كلمة مرور صفحة الإعدادات'),
      ('wifi_password', 'كلمة مرور الواي فاي'),
    ],
    computer || mobile => const [('os_username', 'اسم المستخدم'), ('os_password', 'كلمة المرور / رمز القفل')],
    _ => const [('admin_username', 'اسم المستخدم لصفحة الإعدادات'), ('admin_password', 'كلمة مرور صفحة الإعدادات')],
  };

  /// Usually used by everyone rather than given to one employee.
  bool get usuallyShared => this == network || this == printer;
}

/// Who a device is for: one employee, or all employees (router, printer...).
enum DeviceScope {
  employee('employee', 'لموظف'),
  shared('shared', 'مشترك لجميع الموظفين');

  const DeviceScope(this.db, this.label);
  final String db;
  final String label;
  static DeviceScope parse(String? v) => v == 'shared' ? shared : employee;
}

/// Common hardware values offered in the spec pickers (devices and purchase lines).
abstract final class HwOptions {
  static const cpus = [
    'Core i3',
    'Core i5',
    'Core i7',
    'Core i9',
    'Core Ultra 5',
    'Core Ultra 7',
    'Ryzen 3',
    'Ryzen 5',
    'Ryzen 7',
    'Ryzen 9',
    'Celeron / Pentium',
    'Apple M1',
    'Apple M2',
    'Apple M3',
    'Apple M4',
    'Xeon',
  ];
  static const rams = ['4GB', '8GB', '12GB', '16GB', '24GB', '32GB', '64GB'];
  static const storages = ['128GB SSD', '256GB SSD', '512GB SSD', '1TB SSD', '2TB SSD', '500GB HDD', '1TB HDD', '256GB SSD + 1TB HDD'];
  static const laptopScreens = ['11.6', '13.3', '14', '15.6', '16', '17.3'];
  static const desktopScreens = ['19.5', '21.5', '23.8', '27', '32'];
  static const labels = {
    'cpu': 'المعالج',
    'ram': 'الرام',
    'storage': 'التخزين',
    'gpu': 'كرت الشاشة',
    'gpu_model': 'نوع كرت الشاشة',
    'screen': 'الشاشة',
  };
}

enum AssetStatus {
  inStock('in_stock', 'بالمخزن'),
  deployed('deployed', 'في الخدمة'),
  assigned('assigned', 'مسلَّم لموظف'),
  maintenance('maintenance', 'في الصيانة'),
  lostStolen('lost_stolen', 'مفقود / مسروق'),
  retired('retired', 'خارج الخدمة');

  const AssetStatus(this.db, this.label);
  final String db;
  final String label;
  static AssetStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => deployed);
}

/// An IT asset (server `assets` table). Network details (SSID, admin URL) and
/// free-text specs are kept in `specs_json`.
class Device implements Entity {
  Device({
    required this.id,
    this.code,
    required this.category,
    required this.model,
    this.brand = '',
    this.serial = '',
    required this.branch,
    this.location = '',
    this.specs,
    this.osType,
    this.ssid,
    this.adminUrl,
    this.assignedEmployeeId,
    AssetStatus? status,
    this.notes = '',
    this.hw = const {},
    this.condition = 'good',
    this.scope = DeviceScope.employee,
    this.registeredBy,
    this.createdAt,
  }) : status = assignedEmployeeId != null
           ? AssetStatus.assigned
           : (status == null || status == AssetStatus.assigned ? AssetStatus.deployed : status);

  @override
  final String id;
  final String? code;
  final String category; // lookup asset_category
  final String model;
  final String brand;
  final String serial;
  final String branch;
  final String location;
  final String? specs;
  final String? osType;
  final String? ssid;
  final String? adminUrl;
  final String? assignedEmployeeId;
  final AssetStatus status;
  final String notes;

  /// Structured hardware specs (computers): cpu, ram, storage, gpu, gpu_model, screen.
  final Map<String, String> hw;

  /// Server `condition_grade`: new | good | fair | damaged.
  final String condition;

  /// Personal (may be in an employee's custody) or shared by everyone.
  final DeviceScope scope;

  /// IT member who registered the device: with the manager, the only one who
  /// may reveal its credentials.
  final String? registeredBy;
  final DateTime? createdAt;

  bool get shared => scope == DeviceScope.shared;

  static const conditions = {'new': 'جديد', 'good': 'مستخدم — حالة جيدة', 'fair': 'مستخدم — حالة مقبولة', 'damaged': 'تالف / يحتاج صيانة'};
  String get conditionLabel => conditions[condition] ?? condition;

  /// One line such as "Core i5 · 8GB RAM · 256GB SSD · كرت شاشة · 14 بوصة".
  String get hwSummary => [
    if ((hw['cpu'] ?? '').isNotEmpty) hw['cpu'],
    if ((hw['ram'] ?? '').isNotEmpty) '${hw['ram']} RAM',
    if ((hw['storage'] ?? '').isNotEmpty) hw['storage'],
    if (hw['gpu'] == 'dedicated') (hw['gpu_model'] ?? '').isNotEmpty ? 'كرت شاشة ${hw['gpu_model']}' : 'كرت شاشة منفصل',
    if ((hw['screen'] ?? '').isNotEmpty) 'شاشة ${hw['screen']} بوصة',
  ].join(' · ');

  DeviceType get type => DeviceType.ofCategory(category);
  String get categoryLabel => OrgData.label('asset_category', category);
  bool get inWarehouse => status == AssetStatus.inStock;
  String get label => [categoryLabel, if (brand.isNotEmpty) brand, model, if (serial.isNotEmpty) '($serial)'].join(' ');

  factory Device.fromJson(Map<String, dynamic> j) {
    final spec = Map<String, dynamic>.from((j['specs_json'] ?? const {}) as Map);
    return Device(
      id: s(j, 'id'),
      code: sn(j, 'asset_tag'),
      category: s(j, 'category', 'other'),
      brand: s(j, 'brand'),
      model: s(j, 'model'),
      serial: s(j, 'serial_imei'),
      branch: OrgData.siteCodeOf(sn(j, 'site_id')),
      location: s(j, 'physical_location'),
      specs: spec['text'] as String?,
      osType: sn(j, 'os_type'),
      ssid: spec['ssid'] as String?,
      adminUrl: spec['admin_url'] as String?,
      assignedEmployeeId: sn(j, 'assigned_employee_id'),
      status: AssetStatus.parse(sn(j, 'status')),
      notes: s(j, 'notes'),
      hw: {
        for (final e in ((spec['hw'] ?? const {}) as Map).entries)
          if (e.value != null && '${e.value}'.isNotEmpty) '${e.key}': '${e.value}',
      },
      condition: s(j, 'condition_grade', 'good'),
      scope: DeviceScope.parse(sn(j, 'usage_scope')),
      registeredBy: sn(j, 'created_by_it_id'),
      createdAt: dt(j, 'created_at'),
    );
  }

  String? _blank(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'asset_tag': code,
    'category': category,
    'brand': _blank(brand),
    'model': model,
    'serial_imei': _blank(serial),
    'site_id': OrgData.siteIdOf(branch),
    'physical_location': _blank(location),
    'specs_json': {
      if (_blank(specs) != null) 'text': specs!.trim(),
      if (_blank(ssid) != null) 'ssid': ssid!.trim(),
      if (_blank(adminUrl) != null) 'admin_url': adminUrl!.trim(),
      if (hw.isNotEmpty) 'hw': hw,
    },
    'condition_grade': condition,
    'os_type': _blank(osType),
    'assigned_employee_id': assignedEmployeeId,
    'status': status.db,
    'notes': _blank(notes),
    'usage_scope': scope.db,
    if (registeredBy != null) 'created_by_it_id': registeredBy,
    if (createdAt != null) 'created_at': createdAt!.toUtc().toIso8601String(),
  };

  Device copyWith({String? assignedEmployeeId, bool clearEmployee = false, AssetStatus? status, String? location}) => Device(
    id: id,
    code: code,
    category: category,
    brand: brand,
    model: model,
    serial: serial,
    branch: branch,
    location: location ?? this.location,
    specs: specs,
    osType: osType,
    ssid: ssid,
    adminUrl: adminUrl,
    assignedEmployeeId: clearEmployee ? null : (assignedEmployeeId ?? this.assignedEmployeeId),
    status: status ?? this.status,
    notes: notes,
    hw: hw,
    condition: condition,
    scope: scope,
    registeredBy: registeredBy,
    createdAt: createdAt,
  );

  /// The same device, registered by [by] now (kept if already set).
  Device registered(String by) => Device(
    id: id,
    code: code,
    category: category,
    brand: brand,
    model: model,
    serial: serial,
    branch: branch,
    location: location,
    specs: specs,
    osType: osType,
    ssid: ssid,
    adminUrl: adminUrl,
    assignedEmployeeId: assignedEmployeeId,
    status: status,
    notes: notes,
    hw: hw,
    condition: condition,
    scope: scope,
    registeredBy: registeredBy ?? by,
    createdAt: createdAt ?? DateTime.now(),
  );

  bool matches(String q) {
    final x = q.toLowerCase();
    return model.toLowerCase().contains(x) ||
        brand.toLowerCase().contains(x) ||
        serial.toLowerCase().contains(x) ||
        hwSummary.toLowerCase().contains(x) ||
        location.toLowerCase().contains(x) ||
        (code ?? '').toLowerCase().contains(x);
  }
}

/// An accessory delivered with an asset (charger, bag, cover...).
class AssetAccessory implements Entity {
  AssetAccessory({required this.id, required this.assetId, required this.type, this.isPresent = true, this.notes = ''});

  @override
  final String id;
  final String assetId;
  final String type; // lookup accessory_type
  final bool isPresent;
  final String notes;

  String get label => OrgData.label('accessory_type', type);

  factory AssetAccessory.fromJson(Map<String, dynamic> j) => AssetAccessory(
    id: s(j, 'id'),
    assetId: s(j, 'asset_id'),
    type: s(j, 'accessory_type', 'other'),
    isPresent: j['is_present'] != false,
    notes: s(j, 'condition_notes'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'asset_id': assetId,
    'accessory_type': type,
    'is_present': isPresent,
    'condition_notes': notes.isEmpty ? null : notes,
  };

  /// Accessories normally delivered with each kind of device.
  static List<String> defaultsFor(String category) => switch (category) {
    'laptop' => const ['charger', 'bag'],
    'phone' || 'tablet' => const ['charger', 'cover', 'box'],
    'mifi' => const ['charger'],
    _ => const [],
  };
}

/// One entry of a device's history (server `asset_events`).
enum AssetEventType {
  registered('registered', 'تسجيل الجهاز'),
  moved('moved', 'نقل'),
  handover('handover', 'تسليم لموظف'),
  returned('returned', 'إرجاع للمخزن'),
  transferred('transferred', 'تحويل بين موظفين'),
  upgraded('upgraded', 'ترقية'),
  status('status', 'تغيير الوضع'),
  condition('condition', 'تغيير الحالة'),
  credentials('credentials', 'تحديث بيانات الدخول'),
  note('note', 'ملاحظة');

  const AssetEventType(this.db, this.label);
  final String db;
  final String label;
  static AssetEventType parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => note);

  /// Events after which the device is in a new place or with a new holder.
  bool get placesDevice => this == registered || this == moved || this == handover || this == returned || this == transferred;
}

class AssetEvent implements Entity {
  AssetEvent({
    required this.id,
    required this.assetId,
    required this.type,
    required this.summary,
    this.details = const {},
    this.branch = '',
    this.employeeId,
    this.byItUserId,
    required this.at,
  });

  @override
  final String id;
  final String assetId;
  final AssetEventType type;
  final String summary;
  final Map<String, dynamic> details;
  final String branch;
  final String? employeeId;
  final String? byItUserId;
  final DateTime at;

  factory AssetEvent.fromJson(Map<String, dynamic> j) => AssetEvent(
    id: s(j, 'id'),
    assetId: s(j, 'asset_id'),
    type: AssetEventType.parse(sn(j, 'event_type')),
    summary: s(j, 'summary'),
    details: j['details'] is Map ? Map<String, dynamic>.from(j['details'] as Map) : const {},
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    employeeId: sn(j, 'employee_id'),
    byItUserId: sn(j, 'by_it_id'),
    at: dt(j, 'occurred_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'asset_id': assetId,
    'event_type': type.db,
    'summary': summary,
    'details': details,
    'site_id': OrgData.siteIdOf(branch),
    'employee_id': employeeId,
    'by_it_id': byItUserId,
    'occurred_at': at.toUtc().toIso8601String(),
  };
}
