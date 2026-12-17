import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

enum SimStatus {
  active('active', 'نشط'),
  inactive('spare', 'غير نشط / احتياط بالمخزن'),
  suspended('suspended', 'موقوف'),
  lost('lost', 'مفقود');

  const SimStatus(this.db, this.label);
  final String db;
  final String label;
  static SimStatus parse(String? v) => v == 'inactive' ? inactive : values.firstWhere((e) => e.db == v, orElse: () => active);
}

/// What the line is used for (server sim_cards.sim_type).
enum SimType {
  voice('voice', 'مكالمات', 'phone_in_talk'),
  data('data', 'بيانات / إنترنت', 'wifi'),
  gps('gps', 'GPS / تتبع', 'gps'),
  hybrid('hybrid', 'مكالمات وبيانات', 'both');

  const SimType(this.db, this.label, this.iconKey);
  final String db;
  final String label;
  final String iconKey;
  static SimType parse(String? v) => switch (v) {
    'iot' => gps,
    'b2b' || 'short_number' => voice,
    _ => values.firstWhere((e) => e.db == v, orElse: () => hybrid),
  };
}

/// A SIM card (server `sim_cards` table). [provider] is a lookup code
/// (the telecom company).
class Sim implements Entity {
  Sim({
    required this.id,
    required this.provider,
    required this.number,
    this.iccid = '',
    this.package = '',
    this.owner = '',
    this.employeeId,
    required this.branch,
    this.status = SimStatus.active,
    this.type = SimType.hybrid,
    this.monthlyCost,
    this.currency = '',
  });

  @override
  final String id;
  final String provider;
  final String number;
  final String iccid;
  final String package;
  final String owner; // free text: device or department holding it
  final String? employeeId;
  final String branch;
  final SimStatus status;
  final SimType type;
  final double? monthlyCost; // the package's monthly price
  final String currency;

  String get providerLabel => OrgData.label('sim_provider', provider);

  factory Sim.fromJson(Map<String, dynamic> j) => Sim(
    id: s(j, 'id'),
    provider: s(j, 'provider', 'other'),
    number: s(j, 'phone_number'),
    iccid: s(j, 'iccid_serial'),
    package: s(j, 'package_name'),
    owner: s(j, 'notes'),
    employeeId: sn(j, 'assigned_employee_id'),
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    status: SimStatus.parse(sn(j, 'status')),
    type: SimType.parse(sn(j, 'sim_type')),
    monthlyCost: j['monthly_cost'] == null ? null : double.tryParse('${j['monthly_cost']}'),
    currency: s(j, 'currency'),
  );

  String? _n(String v) => v.trim().isEmpty ? null : v.trim();

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'provider': provider,
    'phone_number': _n(number),
    'iccid_serial': _n(iccid),
    'package_name': _n(package),
    'notes': _n(owner),
    'assigned_employee_id': employeeId,
    'site_id': OrgData.siteIdOf(branch),
    'status': status.db,
    'sim_type': type.db,
    'monthly_cost': monthlyCost,
    'currency': currency.trim().isEmpty ? null : currency.trim().toUpperCase(),
  };

  Sim copyWith({SimStatus? status, String? employeeId, bool clearEmployee = false}) => Sim(
    id: id,
    provider: provider,
    number: number,
    iccid: iccid,
    package: package,
    owner: owner,
    employeeId: clearEmployee ? null : (employeeId ?? this.employeeId),
    branch: branch,
    status: status ?? this.status,
    type: type,
    monthlyCost: monthlyCost,
    currency: currency,
  );

  Sim toggled() => copyWith(status: status == SimStatus.active ? SimStatus.inactive : SimStatus.active);

  bool matches(String q) {
    final x = q.toLowerCase();
    return number.contains(x) || iccid.contains(x) || owner.toLowerCase().contains(x) || package.toLowerCase().contains(x);
  }
}
