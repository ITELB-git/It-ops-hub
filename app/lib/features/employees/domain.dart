import 'package:flutter/material.dart';

import '../../core/org/org_data.dart';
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

enum EmploymentStatus {
  onboarding('onboarding', 'قيد التعيين'),
  active('active', 'على رأس العمل'),
  openLeave('open_leave', 'إجازة مفتوحة'),
  suspended('suspended', 'موقوف'),
  resigned('resigned', 'انتهت خدمته');

  const EmploymentStatus(this.db, this.label);
  final String db;
  final String label;
  static EmploymentStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => active);
}

/// An employee (server `employees`). Devices, SIMs and accessories in their
/// custody are not stored here: they come from the assets / SIMs assigned to
/// them (see custody.dart).
class Employee implements Entity {
  Employee({
    required this.id,
    this.code,
    required this.name,
    this.department = '',
    this.grade = '',
    required this.branch,
    this.phone = '',
    this.whatsapp = '',
    this.email = '',
    this.literacy = Literacy.good,
    this.status = EmploymentStatus.active,
    this.notes = '',
    this.company = '',
    this.workPhone = '',
    this.personalPhone = '',
  });

  @override
  final String id;
  final String? code;
  final String name;
  final String department;
  final String grade; // job title
  final String branch;
  final String phone;
  final String whatsapp; // E.164, e.g. +2499...
  final String email;
  final Literacy literacy;
  final EmploymentStatus status;
  final String notes; // remarks

  /// Company of the group (lookup `company`), if the organization is a group.
  final String company;

  /// Line the company gave the employee (besides SIMs recorded in the SIMs screen).
  final String workPhone;
  final String personalPhone;

  String get companyLabel => company.isEmpty ? '' : OrgData.label('company', company);

  bool get onLeave => status == EmploymentStatus.openLeave;

  /// Digits only, for wa.me / tel: links.
  String get dialDigits => (whatsapp.isNotEmpty ? whatsapp : phone).replaceAll(RegExp(r'\D'), '');

  factory Employee.fromJson(Map<String, dynamic> j) => Employee(
    id: s(j, 'id'),
    code: sn(j, 'emp_code'),
    name: s(j, 'full_name_ar'),
    department: OrgData.departmentName(sn(j, 'department_id')),
    grade: s(j, 'job_title'),
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    phone: s(j, 'phone'),
    whatsapp: s(j, 'whatsapp_e164'),
    email: s(j, 'email'),
    literacy: Literacy.parse(sn(j, 'tech_literacy')),
    status: EmploymentStatus.parse(sn(j, 'employment_status')),
    notes: s(j, 'notes'),
    company: s(j, 'company_code'),
    workPhone: s(j, 'work_phone'),
    personalPhone: s(j, 'personal_phone'),
  );

  static String? _n(String v) => v.trim().isEmpty ? null : v.trim();

  /// Normalizes a phone to E.164 (+digits) or null.
  static String? e164(String v) {
    final d = v.replaceAll(RegExp(r'[^\d+]'), '');
    if (d.isEmpty) return null;
    final digits = d.replaceAll('+', '').replaceFirst(RegExp(r'^00'), '');
    return digits.length >= 7 && digits.length <= 15 && !digits.startsWith('0') ? '+$digits' : null;
  }

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'emp_code': _n(code ?? ''),
    'full_name_ar': name.trim(),
    'department_id': OrgData.departmentIdOf(department),
    'job_title': _n(grade),
    'site_id': OrgData.siteIdOf(branch),
    'phone': _n(phone),
    'whatsapp_e164': e164(whatsapp.isNotEmpty ? whatsapp : phone),
    'email': _n(email)?.toLowerCase(),
    'tech_literacy': literacy.db,
    'employment_status': status.db,
    'notes': _n(notes),
    'company_code': _n(company),
    'work_phone': _n(workPhone),
    'personal_phone': _n(personalPhone),
  };

  Employee copyWith({Literacy? literacy, EmploymentStatus? status}) => Employee(
    id: id,
    code: code,
    name: name,
    department: department,
    grade: grade,
    branch: branch,
    phone: phone,
    whatsapp: whatsapp,
    email: email,
    literacy: literacy ?? this.literacy,
    status: status ?? this.status,
    notes: notes,
    company: company,
    workPhone: workPhone,
    personalPhone: personalPhone,
  );

  bool matches(String q) {
    final x = q.toLowerCase();
    return name.toLowerCase().contains(x) ||
        department.toLowerCase().contains(x) ||
        phone.contains(x) ||
        (code ?? '').toLowerCase().contains(x) ||
        email.toLowerCase().contains(x);
  }
}

enum ClearanceKind {
  handover('handover', 'استلام عهدة'),
  returned('return', 'إرجاع عهدة'),
  leaveReturn('leave_return', 'عودة من إجازة'),
  clearance('final_clearance', 'إخلاء طرف');

  const ClearanceKind(this.db, this.label);
  final String db;
  final String label;
  static ClearanceKind parse(String? v) => v == 'clearance' ? clearance : values.firstWhere((e) => e.db == v, orElse: () => handover);
}

enum ClearanceStatus {
  draft('draft', 'مسودة', AppColors.muted),
  printed('printed', 'مطبوع بانتظار التوقيع', AppColors.amber),
  uploaded('uploaded', 'موقّع ومرفوع', AppColors.sky),
  extracted('extracted', 'تمت قراءة بياناته', AppColors.sky),
  verified('verified', 'تم التحقق', AppColors.sky),
  approved('approved', 'معتمد', AppColors.emerald),
  rejected('rejected', 'مرفوض', AppColors.rose);

  const ClearanceStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static ClearanceStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => draft);
}

/// A custody form: handover / return / clearance (server `clearance_docs`).
class ClearanceDoc implements Entity {
  ClearanceDoc({
    required this.id,
    this.number,
    required this.employeeId,
    required this.kind,
    this.status = ClearanceStatus.draft,
    this.expected = const {},
    this.signedFileKey,
    this.signedFileSha256,
    this.signedFileMime,
    this.signatureDetected,
    this.extracted,
    this.confidence,
    this.extractionProvider,
    this.mismatches,
    this.missingNotes,
    this.rejectionReason,
    this.uploadedAt,
    this.verifiedAt,
    this.approvedAt,
    this.rowVersion,
    required this.createdAt,
  });

  @override
  final String id;
  final String? number; // CUS-YYYY-NNNNNN, assigned by the server
  final String employeeId;
  final ClearanceKind kind;
  final ClearanceStatus status;
  final Map<String, dynamic> expected; // what was printed on the form
  final String? signedFileKey;
  final String? signedFileSha256;
  final String? signedFileMime;
  final bool? signatureDetected;
  final Map<String, dynamic>? extracted; // what was read from the signed copy
  final Map<String, dynamic>? confidence; // {overall, low: [paths]}
  final String? extractionProvider; // anthropic:<model> | manual
  final List<dynamic>? mismatches; // differences the technician accepted
  final String? missingNotes;
  final String? rejectionReason;
  final DateTime? uploadedAt;
  final DateTime? verifiedAt;
  final DateTime? approvedAt;
  final int? rowVersion;
  final DateTime createdAt;

  bool get hasSignedFile => signedFileKey != null && signedFileSha256 != null;
  bool get isOpen => status != ClearanceStatus.approved && status != ClearanceStatus.rejected;

  ClearanceDoc copyWith({
    ClearanceStatus? status,
    String? signedFileKey,
    String? signedFileSha256,
    String? signedFileMime,
    bool? signatureDetected,
    Map<String, dynamic>? extracted,
    Map<String, dynamic>? confidence,
    String? extractionProvider,
    List<dynamic>? mismatches,
    String? missingNotes,
    String? rejectionReason,
    DateTime? uploadedAt,
    DateTime? verifiedAt,
    DateTime? approvedAt,
  }) => ClearanceDoc(
    id: id,
    number: number,
    employeeId: employeeId,
    kind: kind,
    status: status ?? this.status,
    expected: expected,
    signedFileKey: signedFileKey ?? this.signedFileKey,
    signedFileSha256: signedFileSha256 ?? this.signedFileSha256,
    signedFileMime: signedFileMime ?? this.signedFileMime,
    signatureDetected: signatureDetected ?? this.signatureDetected,
    extracted: extracted ?? this.extracted,
    confidence: confidence ?? this.confidence,
    extractionProvider: extractionProvider ?? this.extractionProvider,
    mismatches: mismatches ?? this.mismatches,
    missingNotes: missingNotes ?? this.missingNotes,
    rejectionReason: rejectionReason ?? this.rejectionReason,
    uploadedAt: uploadedAt ?? this.uploadedAt,
    verifiedAt: verifiedAt ?? this.verifiedAt,
    approvedAt: approvedAt ?? this.approvedAt,
    rowVersion: rowVersion,
    createdAt: createdAt,
  );

  static Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

  factory ClearanceDoc.fromJson(Map<String, dynamic> j) => ClearanceDoc(
    id: s(j, 'id'),
    number: sn(j, 'doc_number'),
    employeeId: s(j, 'employee_id'),
    kind: ClearanceKind.parse(sn(j, 'doc_type')),
    status: ClearanceStatus.parse(sn(j, 'status')),
    expected: Map<String, dynamic>.from((j['expected_json'] ?? const {}) as Map),
    signedFileKey: sn(j, 'signed_file_key'),
    signedFileSha256: sn(j, 'signed_file_sha256'),
    signedFileMime: sn(j, 'signed_file_mime'),
    signatureDetected: j['signature_detected'] as bool?,
    extracted: _map(j['extracted_json']),
    confidence: _map(j['field_confidence']),
    extractionProvider: sn(j, 'extraction_provider'),
    mismatches: j['mismatches_json'] is List ? List<dynamic>.from(j['mismatches_json'] as List) : null,
    missingNotes: sn(j, 'missing_items_notes'),
    rejectionReason: sn(j, 'rejection_reason'),
    uploadedAt: dt(j, 'uploaded_at'),
    verifiedAt: dt(j, 'verified_at'),
    approvedAt: dt(j, 'approved_at'),
    rowVersion: (j['row_version'] as num?)?.toInt(),
    createdAt: dt(j, 'created_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    if (number != null) 'doc_number': number,
    'employee_id': employeeId,
    'doc_type': kind.db,
    'status': status.db,
    'expected_json': expected,
    'signed_file_key': signedFileKey,
    'signed_file_sha256': signedFileSha256,
    'signed_file_mime': signedFileMime,
    'signature_detected': signatureDetected,
    if (extracted != null) 'extracted_json': extracted,
    if (confidence != null) 'field_confidence': confidence,
    if (extractionProvider != null) 'extraction_provider': extractionProvider,
    if (mismatches != null) 'mismatches_json': mismatches,
    if (missingNotes != null) 'missing_items_notes': missingNotes,
    if (rejectionReason != null) 'rejection_reason': rejectionReason,
    if (uploadedAt != null) 'uploaded_at': uploadedAt!.toUtc().toIso8601String(),
    if (verifiedAt != null) 'verified_at': verifiedAt!.toUtc().toIso8601String(),
    if (approvedAt != null) 'approved_at': approvedAt!.toUtc().toIso8601String(),
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}

/// One handover / return of an asset or SIM (server `custody_movements`).
class CustodyMovement implements Entity {
  CustodyMovement({
    required this.id,
    required this.employeeId,
    this.assetId,
    this.simId,
    this.docId,
    required this.action,
    this.accessories = const {},
    this.missing = '',
    this.byItUserId,
    required this.at,
  });

  @override
  final String id;
  final String employeeId;
  final String? assetId;
  final String? simId;
  final String? docId;
  final String action; // handover | return | transfer | clearance
  final Map<String, dynamic> accessories;
  final String missing;
  final String? byItUserId;
  final DateTime at;

  String get actionLabel => switch (action) {
    'handover' => 'تسليم',
    'return' => 'استلام (إرجاع)',
    'transfer' => 'نقل',
    _ => 'إخلاء طرف',
  };

  factory CustodyMovement.fromJson(Map<String, dynamic> j) => CustodyMovement(
    id: s(j, 'id'),
    employeeId: s(j, 'employee_id'),
    assetId: sn(j, 'asset_id'),
    simId: sn(j, 'sim_id'),
    docId: sn(j, 'clearance_doc_id'),
    action: s(j, 'action_type', 'handover'),
    accessories: Map<String, dynamic>.from((j['accessories_snapshot'] ?? const {}) as Map),
    missing: s(j, 'missing_items_notes'),
    byItUserId: sn(j, 'performed_by_it_id'),
    at: dt(j, 'created_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'employee_id': employeeId,
    'asset_id': assetId,
    'sim_id': simId,
    'clearance_doc_id': docId,
    'action_type': action,
    'accessories_snapshot': accessories,
    'missing_items_notes': missing.isEmpty ? null : missing,
    'performed_by_it_id': byItUserId,
    'created_at': at.toUtc().toIso8601String(),
  };
}

/// An e-mail or a user name in one of the organization's systems (Odoo, SAP...)
/// created for the employee (server `employee_accounts`). The password is kept
/// in the vault, never here.
class EmployeeAccount implements Entity {
  EmployeeAccount({
    required this.id,
    required this.employeeId,
    required this.system,
    required this.identifier,
    this.status = 'active',
    this.since,
    this.revokedAt,
    this.notes = '',
    this.createdBy,
  });

  /// Code of the e-mail "system".
  static const email = 'email';

  @override
  final String id;
  final String employeeId;
  final String system; // 'email' or a lookup business_system code
  final String identifier; // address or user name
  final String status; // pending | active | suspended | revoked
  final DateTime? since; // created on
  final DateTime? revokedAt;
  final String notes;
  final String? createdBy;

  static const statuses = {'pending': 'قيد الإنشاء', 'active': 'فعّال', 'suspended': 'موقوف', 'revoked': 'ملغى'};
  String get statusLabel => statuses[status] ?? status;
  bool get isEmail => system == email;
  String get systemLabel => isEmail ? 'البريد الإلكتروني' : OrgData.label('business_system', system);
  String get vaultKind => 'account:$id';

  factory EmployeeAccount.fromJson(Map<String, dynamic> j) => EmployeeAccount(
    id: s(j, 'id'),
    employeeId: s(j, 'employee_id'),
    system: s(j, 'system_code', 'other'),
    identifier: s(j, 'account_identifier'),
    status: s(j, 'status', 'active'),
    since: dt(j, 'provisioned_at'),
    revokedAt: dt(j, 'revoked_at'),
    notes: s(j, 'notes'),
    createdBy: sn(j, 'created_by_it_id'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'employee_id': employeeId,
    'system_code': system,
    'account_identifier': identifier.trim(),
    'status': status,
    'provisioned_at': since?.toUtc().toIso8601String(),
    'revoked_at': revokedAt?.toUtc().toIso8601String(),
    'notes': notes.trim().isEmpty ? null : notes.trim(),
    if (createdBy != null) 'created_by_it_id': createdBy,
  };
}
