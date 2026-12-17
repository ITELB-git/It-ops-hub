import 'package:flutter/material.dart';

import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';

enum CardType {
  employeeId('employee_id', 'بطاقة موظف'),
  access('access', 'بطاقة دخول'),
  contractor('contractor', 'بطاقة متعاقد'),
  visitor('visitor', 'بطاقة زائر'),
  other('other', 'أخرى');

  const CardType(this.db, this.label);
  final String db;
  final String label;
  static CardType parse(String? v) => values.firstWhere((x) => x.db == v, orElse: () => employeeId);
}

/// What can be printed on the front of a card.
enum CardField {
  photo('photo', 'الصورة'),
  name('name', 'الاسم'),
  jobTitle('job_title', 'الوظيفة'),
  department('department', 'القسم'),
  empCode('emp_code', 'الرقم الوظيفي'),
  branch('branch', 'الفرع'),
  company('company', 'الشركة'),
  phone('phone', 'هاتف العمل'),
  issued('issued', 'تاريخ الإصدار'),
  expiry('expiry', 'تاريخ الانتهاء');

  const CardField(this.db, this.label);
  final String db;
  final String label;
  static CardField? parse(String v) => values.where((x) => x.db == v).firstOrNull;
}

/// Palette offered for templates (hex).
const cardColors = ['#0F2942', '#1E4976', '#0284C7', '#0F766E', '#15803D', '#7C3AED', '#B91C1C', '#C2410C', '#334155', '#000000'];

Color hexColor(String hex) => Color(int.parse('FF${hex.replaceAll('#', '')}', radix: 16));

/// A card design (server `card_templates`).
class CardTemplate implements Entity {
  CardTemplate({
    required this.id,
    required this.name,
    this.type = CardType.employeeId,
    this.landscape = false,
    this.primary = '#0F2942',
    this.accent = '#38BDF8',
    this.company = '',
    this.title = '',
    this.logoKey,
    this.fields = const [
      CardField.photo,
      CardField.name,
      CardField.jobTitle,
      CardField.department,
      CardField.empCode,
      CardField.branch,
      CardField.expiry,
    ],
    this.backText = '',
    this.showQr = true,
    this.validityMonths = 24,
    this.isDefault = false,
    this.active = true,
  });

  @override
  final String id;
  final String name;
  final CardType type;
  final bool landscape;
  final String primary;
  final String accent;
  final String company; // lookup 'company' code
  final String title; // under the company name
  final String? logoKey;
  final List<CardField> fields;
  final String backText;
  final bool showQr;
  final int validityMonths;
  final bool isDefault;
  final bool active;

  bool shows(CardField f) => fields.contains(f);

  factory CardTemplate.fromJson(Map<String, dynamic> j) => CardTemplate(
    id: s(j, 'id'),
    name: s(j, 'name'),
    type: CardType.parse(sn(j, 'card_type')),
    landscape: sn(j, 'orientation') == 'landscape',
    primary: s(j, 'primary_color', '#0F2942'),
    accent: s(j, 'accent_color', '#38BDF8'),
    company: s(j, 'company_code'),
    title: s(j, 'title_text'),
    logoKey: sn(j, 'logo_key'),
    fields: [
      for (final f in (j['fields'] as List?) ?? const ['photo', 'name', 'job_title', 'department', 'emp_code', 'branch', 'expiry'])
        ?CardField.parse('$f'),
    ],
    backText: s(j, 'back_text'),
    showQr: j['show_qr'] != false,
    validityMonths: (j['validity_months'] as num?)?.toInt() ?? 24,
    isDefault: j['is_default'] == true,
    active: j['is_active'] != false,
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name.trim(),
    'card_type': type.db,
    'orientation': landscape ? 'landscape' : 'portrait',
    'primary_color': primary,
    'accent_color': accent,
    'company_code': company.isEmpty ? null : company,
    'title_text': title.trim().isEmpty ? null : title.trim(),
    'logo_key': logoKey,
    'fields': [for (final f in fields) f.db],
    'back_text': backText.trim().isEmpty ? null : backText.trim(),
    'show_qr': showQr,
    'validity_months': validityMonths,
    'is_default': isDefault,
    'is_active': active,
  };

  CardTemplate copyWith({
    String? name,
    CardType? type,
    bool? landscape,
    String? primary,
    String? accent,
    String? company,
    String? title,
    String? logoKey,
    List<CardField>? fields,
    String? backText,
    bool? showQr,
    int? validityMonths,
    bool? isDefault,
    bool? active,
  }) => CardTemplate(
    id: id,
    name: name ?? this.name,
    type: type ?? this.type,
    landscape: landscape ?? this.landscape,
    primary: primary ?? this.primary,
    accent: accent ?? this.accent,
    company: company ?? this.company,
    title: title ?? this.title,
    logoKey: logoKey ?? this.logoKey,
    fields: fields ?? this.fields,
    backText: backText ?? this.backText,
    showQr: showQr ?? this.showQr,
    validityMonths: validityMonths ?? this.validityMonths,
    isDefault: isDefault ?? this.isDefault,
    active: active ?? this.active,
  );
}

enum CardReason {
  newCard('new', 'إصدار جديد'),
  renewal('renewal', 'تجديد'),
  lost('lost', 'بدل فاقد'),
  damaged('damaged', 'بدل تالف'),
  dataChange('data_change', 'تغيير بيانات');

  const CardReason(this.db, this.label);
  final String db;
  final String label;
  static CardReason parse(String? v) => values.firstWhere((x) => x.db == v, orElse: () => newCard);
}

enum CardStatus {
  active('active', 'سارية', AppColors.emerald),
  replaced('replaced', 'استُبدلت', AppColors.muted),
  revoked('revoked', 'ملغاة', AppColors.rose),
  lost('lost', 'مفقودة', AppColors.amber),
  returned('returned', 'مُعادة', AppColors.navy2);

  const CardStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static CardStatus parse(String? v) => values.firstWhere((x) => x.db == v, orElse: () => active);
}

/// A card issued to an employee (server `employee_cards`).
class EmployeeCard implements Entity {
  EmployeeCard({
    required this.id,
    this.number,
    required this.employeeId,
    this.templateId,
    this.reason = CardReason.newCard,
    this.photoKey,
    required this.issuedAt,
    this.expiresAt,
    this.status = CardStatus.active,
    this.statusReason = '',
    this.printedCount = 0,
    this.lastPrintedAt,
    this.replacedBy,
    this.notes = '',
    this.issuedBy,
  });

  @override
  final String id;
  final String? number;
  final String employeeId;
  final String? templateId;
  final CardReason reason;
  final String? photoKey;
  final DateTime issuedAt;
  final DateTime? expiresAt;
  final CardStatus status;
  final String statusReason;
  final int printedCount;
  final DateTime? lastPrintedAt;
  final String? replacedBy;
  final String notes;
  final String? issuedBy;

  bool get isExpired {
    if (expiresAt == null) return false;
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day).isAfter(expiresAt!);
  }

  bool get isValid => status == CardStatus.active && !isExpired;

  /// Days left before it expires (negative once expired).
  int? get daysLeft {
    if (expiresAt == null) return null;
    final n = DateTime.now();
    return expiresAt!.difference(DateTime(n.year, n.month, n.day)).inDays;
  }

  static String? _date(DateTime? d) =>
      d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  factory EmployeeCard.fromJson(Map<String, dynamic> j) {
    final exp = DateTime.tryParse(s(j, 'expires_at'));
    return EmployeeCard(
      id: s(j, 'id'),
      number: sn(j, 'card_number'),
      employeeId: s(j, 'employee_id'),
      templateId: sn(j, 'template_id'),
      reason: CardReason.parse(sn(j, 'reason')),
      photoKey: sn(j, 'photo_key'),
      issuedAt: dt(j, 'issued_at') ?? DateTime.now(),
      expiresAt: exp == null ? null : DateTime(exp.year, exp.month, exp.day),
      status: CardStatus.parse(sn(j, 'status')),
      statusReason: s(j, 'status_reason'),
      printedCount: (j['printed_count'] as num?)?.toInt() ?? 0,
      lastPrintedAt: dt(j, 'last_printed_at'),
      replacedBy: sn(j, 'replaced_by'),
      notes: s(j, 'notes'),
      issuedBy: sn(j, 'issued_by_it_id'),
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'card_number': number,
    'employee_id': employeeId,
    'template_id': templateId,
    'reason': reason.db,
    'photo_key': photoKey,
    'issued_at': issuedAt.toUtc().toIso8601String(),
    'expires_at': _date(expiresAt),
    'status': status.db,
    'status_reason': statusReason.isEmpty ? null : statusReason,
    'printed_count': printedCount,
    'last_printed_at': lastPrintedAt?.toUtc().toIso8601String(),
    'replaced_by': replacedBy,
    'notes': notes.isEmpty ? null : notes,
    'issued_by_it_id': issuedBy,
  };

  EmployeeCard copyWith({
    CardStatus? status,
    String? statusReason,
    int? printedCount,
    DateTime? lastPrintedAt,
    String? replacedBy,
    String? number,
  }) => EmployeeCard(
    id: id,
    number: number ?? this.number,
    employeeId: employeeId,
    templateId: templateId,
    reason: reason,
    photoKey: photoKey,
    issuedAt: issuedAt,
    expiresAt: expiresAt,
    status: status ?? this.status,
    statusReason: statusReason ?? this.statusReason,
    printedCount: printedCount ?? this.printedCount,
    lastPrintedAt: lastPrintedAt ?? this.lastPrintedAt,
    replacedBy: replacedBy ?? this.replacedBy,
    notes: notes,
    issuedBy: issuedBy,
  );
}
