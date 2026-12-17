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
  String get secretKind => this == network ? 'admin_password' : 'os_password';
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
  };

  Device copyWith({String? assignedEmployeeId, bool clearEmployee = false, AssetStatus? status}) => Device(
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
    assignedEmployeeId: clearEmployee ? null : (assignedEmployeeId ?? this.assignedEmployeeId),
    status: status ?? this.status,
    notes: notes,
    hw: hw,
    condition: condition,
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
