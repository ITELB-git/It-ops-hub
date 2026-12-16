import 'package:flutter/material.dart';

import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';

enum Literacy {
  excellent('excellent', 'ممتاز', AppColors.emerald),
  veryGood('very_good', 'جيد جداً', AppColors.sky),
  good('good', 'جيد', AppColors.amber),
  weak('weak', 'ضعيف', AppColors.rose);

  const Literacy(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static Literacy parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => good);
}

class Employee implements Entity {
  Employee({
    required this.id,
    this.code,
    required this.name,
    this.department = '',
    this.grade = '',
    required this.branch,
    this.phone = '',
    this.email = '',
    this.literacy = Literacy.good,
    this.primaryDevice = '',
    this.osType = '',
    this.simInfo = '',
    this.phoneInfo = '',
    this.mifiInfo = '',
    this.accounts = '',
    this.accCharger = false,
    this.accBag = false,
    this.accCover = false,
    this.accBox = false,
    this.custodyStatus = '',
    this.onLeave = false,
  });

  @override
  final String id;
  final String? code;
  final String name;
  final String department;
  final String grade;
  final String branch;
  final String phone;
  final String email;
  final Literacy literacy;
  final String primaryDevice;
  final String osType;
  final String simInfo;
  final String phoneInfo;
  final String mifiInfo;
  final String accounts;
  final bool accCharger;
  final bool accBag;
  final bool accCover;
  final bool accBox;
  final String custodyStatus;
  final bool onLeave;

  /// Accessories that were not handed back / handed over.
  List<String> get missingAccessories => [
        if (!accCharger) 'الشاحن',
        if (!accBag) 'شنطة اللابتوب',
        if (!accCover) 'كفر الهاتف',
        if (!accBox) 'كرتونة الهاتف',
      ];

  bool get custodyComplete => missingAccessories.isEmpty && !custodyStatus.contains('🚨');

  factory Employee.fromJson(Map<String, dynamic> j) => Employee(
        id: s(j, 'id'),
        code: sn(j, 'code'),
        name: s(j, 'name'),
        department: s(j, 'department'),
        grade: s(j, 'grade'),
        branch: s(j, 'branch', 'MAIN'),
        phone: s(j, 'phone'),
        email: s(j, 'email'),
        literacy: Literacy.parse(sn(j, 'literacy')),
        primaryDevice: s(j, 'primary_device'),
        osType: s(j, 'os_type'),
        simInfo: s(j, 'sim_info'),
        phoneInfo: s(j, 'phone_info'),
        mifiInfo: s(j, 'mifi_info'),
        accounts: s(j, 'accounts'),
        accCharger: b(j, 'acc_charger'),
        accBag: b(j, 'acc_bag'),
        accCover: b(j, 'acc_cover'),
        accBox: b(j, 'acc_box'),
        custodyStatus: s(j, 'custody_status'),
        onLeave: b(j, 'on_leave'),
      );

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'department': department,
        'grade': grade,
        'branch': branch,
        'phone': phone,
        'email': email,
        'literacy': literacy.db,
        'primary_device': primaryDevice,
        'os_type': osType,
        'sim_info': simInfo,
        'phone_info': phoneInfo,
        'mifi_info': mifiInfo,
        'accounts': accounts,
        'acc_charger': accCharger,
        'acc_bag': accBag,
        'acc_cover': accCover,
        'acc_box': accBox,
        'custody_status': custodyStatus,
        'on_leave': onLeave,
      };

  Employee copyWith({Literacy? literacy, bool? accCharger, bool? accBag, bool? accCover, bool? accBox, String? custodyStatus}) {
    final j = toJson();
    if (literacy != null) j['literacy'] = literacy.db;
    if (accCharger != null) j['acc_charger'] = accCharger;
    if (accBag != null) j['acc_bag'] = accBag;
    if (accCover != null) j['acc_cover'] = accCover;
    if (accBox != null) j['acc_box'] = accBox;
    if (custodyStatus != null) j['custody_status'] = custodyStatus;
    return Employee.fromJson(j);
  }

  bool matches(String q) {
    final x = q.toLowerCase();
    return name.toLowerCase().contains(x) ||
        department.toLowerCase().contains(x) ||
        phone.contains(x) ||
        primaryDevice.toLowerCase().contains(x);
  }
}

/// A signed handover / clearance form.
class ClearanceReport implements Entity {
  ClearanceReport({
    required this.id,
    required this.employeeId,
    this.kind = 'clearance',
    this.signaturePath,
    required this.snapshot,
    this.signedBy,
    required this.createdAt,
  });

  @override
  final String id;
  final String employeeId;
  final String kind;
  final String? signaturePath;
  final Map<String, dynamic> snapshot;
  final String? signedBy;
  final DateTime createdAt;

  factory ClearanceReport.fromJson(Map<String, dynamic> j) => ClearanceReport(
        id: s(j, 'id'),
        employeeId: s(j, 'employee_id'),
        kind: s(j, 'kind', 'clearance'),
        signaturePath: sn(j, 'signature_path'),
        snapshot: Map<String, dynamic>.from((j['snapshot'] ?? {}) as Map),
        signedBy: sn(j, 'signed_by'),
        createdAt: dt(j, 'created_at') ?? DateTime.now(),
      );

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'employee_id': employeeId,
        'kind': kind,
        'signature_path': signaturePath,
        'snapshot': snapshot,
        'signed_by': signedBy,
        'created_at': createdAt.toUtc().toIso8601String(),
      };
}
