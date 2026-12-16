import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

enum SimStatus {
  active('active', 'نشط'),
  inactive('inactive', 'غير نشط / احتياط بالمخزن');

  const SimStatus(this.db, this.label);
  final String db;
  final String label;
  static SimStatus parse(String? v) => v == 'inactive' ? inactive : active;
}

const simProviders = ['Zain', 'Sudani', 'MTN'];

class Sim implements Entity {
  Sim({
    required this.id,
    this.code,
    required this.provider,
    required this.number,
    this.iccid = '',
    this.package = '',
    this.owner = '',
    this.employeeId,
    required this.branch,
    this.status = SimStatus.active,
  });

  @override
  final String id;
  final String? code;
  final String provider;
  final String number;
  final String iccid;
  final String package;
  final String owner;
  final String? employeeId;
  final String branch;
  final SimStatus status;

  factory Sim.fromJson(Map<String, dynamic> j) => Sim(
        id: s(j, 'id'),
        code: sn(j, 'code'),
        provider: s(j, 'provider'),
        number: s(j, 'number'),
        iccid: s(j, 'iccid'),
        package: s(j, 'package'),
        owner: s(j, 'owner'),
        employeeId: sn(j, 'employee_id'),
        branch: s(j, 'branch', 'KRT'),
        status: SimStatus.parse(sn(j, 'status')),
      );

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'provider': provider,
        'number': number,
        'iccid': iccid,
        'package': package,
        'owner': owner,
        'employee_id': employeeId,
        'branch': branch,
        'status': status.db,
      };

  Sim toggled() => Sim.fromJson(toJson()..['status'] = status == SimStatus.active ? 'inactive' : 'active');

  bool matches(String q) {
    final x = q.toLowerCase();
    return number.contains(x) || iccid.contains(x) || owner.toLowerCase().contains(x) || package.toLowerCase().contains(x);
  }
}
