import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

enum DeviceType {
  network('network', 'راوتر / ماي فاي / سيرفر / FortiGate'),
  computer('computer', 'لابتوب / حاسوب مكتبي'),
  mobile('mobile', 'هاتف جوال / تابلت'),
  printer('printer', 'طابعة');

  const DeviceType(this.db, this.label);
  final String db;
  final String label;
  static DeviceType parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => computer);

  /// Network gear keeps an admin panel password; others keep an OS/login password.
  String get secretKind => this == network ? 'admin_password' : 'os_password';
}

class Device implements Entity {
  Device({
    required this.id,
    this.code,
    required this.type,
    required this.model,
    this.serial = '',
    required this.branch,
    this.location = '',
    this.specs,
    this.osType,
    this.ssid,
    this.adminUrl,
    this.assignedEmployeeId,
    this.inWarehouse = false,
  });

  @override
  final String id;
  final String? code;
  final DeviceType type;
  final String model;
  final String serial;
  final String branch;
  final String location;
  final String? specs;
  final String? osType;
  final String? ssid;
  final String? adminUrl;
  final String? assignedEmployeeId;
  final bool inWarehouse;

  factory Device.fromJson(Map<String, dynamic> j) => Device(
        id: s(j, 'id'),
        code: sn(j, 'code'),
        type: DeviceType.parse(sn(j, 'type')),
        model: s(j, 'model'),
        serial: s(j, 'serial'),
        branch: s(j, 'branch', 'MAIN'),
        location: s(j, 'location'),
        specs: sn(j, 'specs'),
        osType: sn(j, 'os_type'),
        ssid: sn(j, 'ssid'),
        adminUrl: sn(j, 'admin_url'),
        assignedEmployeeId: sn(j, 'assigned_employee_id'),
        inWarehouse: b(j, 'in_warehouse'),
      );

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'type': type.db,
        'model': model,
        'serial': serial,
        'branch': branch,
        'location': location,
        'specs': specs,
        'os_type': osType,
        'ssid': ssid,
        'admin_url': adminUrl,
        'assigned_employee_id': assignedEmployeeId,
        'in_warehouse': inWarehouse,
      };

  bool matches(String q) {
    final x = q.toLowerCase();
    return model.toLowerCase().contains(x) ||
        serial.toLowerCase().contains(x) ||
        location.toLowerCase().contains(x) ||
        (code ?? '').toLowerCase().contains(x);
  }
}
