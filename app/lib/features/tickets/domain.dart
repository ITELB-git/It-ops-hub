import 'package:flutter/material.dart';

import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';

enum TicketStatus {
  received('pending', 'تم الاستلام', AppColors.amber),
  inProgress('in_progress', 'قيد المعالجة', AppColors.sky),
  waitingUser('waiting_user', 'بانتظار الموظف', AppColors.muted),
  resolved('resolved', 'تم الحل', AppColors.emerald),
  closed('closed', 'مغلق', AppColors.emerald),
  cancelled('cancelled', 'ملغى', AppColors.muted);

  const TicketStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static TicketStatus parse(String? v) => v == 'received' ? received : values.firstWhere((e) => e.db == v, orElse: () => received);
}

enum TicketPriority {
  low('low', 'منخفضة', 4320, AppColors.muted),
  medium('medium', 'متوسطة', 1440, AppColors.sky),
  high('high', 'عالية', 480, AppColors.amber),
  critical('critical', 'حرجة', 240, AppColors.rose);

  const TicketPriority(this.db, this.label, this.resolutionMinutes, this.color);
  final String db;
  final String label;

  /// Default resolution time (same as the server's sla_policies seed).
  final int resolutionMinutes;
  final Color color;
  static TicketPriority parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => medium);
}

/// A support ticket (server `tickets`). The number is assigned by the server;
/// a ticket created offline shows "جديد" until it is synced.
class Ticket implements Entity {
  Ticket({
    required this.id,
    this.number,
    this.employeeId,
    required this.branch,
    required this.category,
    this.assetId,
    required this.description,
    this.status = TicketStatus.received,
    this.priority = TicketPriority.medium,
    this.source = 'it_app',
    this.assignedTo,
    this.reporterPhone,
    required this.createdAt,
    this.resolvedAt,
    this.resolutionNotes = '',
    this.slaDueAt,
    this.title = '',
    this.photoKey,
    this.rating,
    this.ratingComment = '',
  });

  // Filled by the employees app; read-only here (not written back).
  final String title;
  final String? photoKey;
  final int? rating;
  final String ratingComment;

  /// Set by the server from the SLA policy; computed locally until synced.
  final DateTime? slaDueAt;
  DateTime get dueAt => slaDueAt ?? createdAt.add(Duration(minutes: priority.resolutionMinutes));
  bool get isOverdue => isOpen && DateTime.now().isAfter(dueAt);

  @override
  final String id;
  final int? number;
  final String? employeeId;
  final String branch;
  final String category; // lookup ticket_category
  final String? assetId;
  final String description;
  final TicketStatus status;
  final TicketPriority priority;
  final String source;
  final String? assignedTo; // it_users.id
  final String? reporterPhone;
  final DateTime createdAt;
  final DateTime? resolvedAt;
  final String resolutionNotes;

  String get code => number == null ? 'جديد' : 'TCK-$number';
  String get categoryLabel => OrgData.label('ticket_category', category);
  String get employeeName {
    final e = employeeId == null ? null : OrgData.store.get('employees', employeeId!);
    return (e?['full_name_ar'] as String?) ?? reporterPhone ?? '-';
  }

  String get device {
    final a = assetId == null ? null : OrgData.store.get('assets', assetId!);
    return a == null ? '' : '${a['model'] ?? ''}';
  }

  bool get isOpen => const {TicketStatus.received, TicketStatus.inProgress, TicketStatus.waitingUser}.contains(status);

  factory Ticket.fromJson(Map<String, dynamic> j) => Ticket(
    id: s(j, 'id'),
    number: (j['ticket_number'] as num?)?.toInt(),
    employeeId: sn(j, 'employee_id'),
    branch: OrgData.siteCodeOf(sn(j, 'site_id')),
    category: s(j, 'category', 'other'),
    assetId: sn(j, 'asset_id'),
    description: s(j, 'description'),
    status: TicketStatus.parse(sn(j, 'status')),
    priority: TicketPriority.parse(sn(j, 'priority')),
    source: s(j, 'source_channel', 'it_app'),
    assignedTo: sn(j, 'assigned_it_user_id'),
    reporterPhone: sn(j, 'reporter_phone'),
    createdAt: dt(j, 'created_at') ?? DateTime.now(),
    resolvedAt: dt(j, 'resolved_at'),
    resolutionNotes: s(j, 'resolution_notes'),
    slaDueAt: dt(j, 'sla_due_at'),
    title: s(j, 'title'),
    photoKey: sn(j, 'photo_object_key'),
    rating: (j['rating_stars'] as num?)?.toInt(),
    ratingComment: s(j, 'rating_comment'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    if (number != null) 'ticket_number': number,
    'employee_id': employeeId,
    'site_id': OrgData.siteIdOf(branch),
    'category': category,
    'asset_id': assetId,
    'description': description,
    'status': status.db,
    'priority': priority.db,
    'source_channel': source,
    'assigned_it_user_id': assignedTo,
    if (reporterPhone != null) 'reporter_phone': reporterPhone,
    'created_at': createdAt.toUtc().toIso8601String(),
    'resolved_at': resolvedAt?.toUtc().toIso8601String(),
    'resolution_notes': resolutionNotes.isEmpty ? null : resolutionNotes,
  };

  Ticket withStatus(TicketStatus st) => Ticket.fromJson({
    ...toJson(),
    'status': st.db,
    'resolved_at': st == TicketStatus.resolved || st == TicketStatus.closed
        ? (resolvedAt ?? DateTime.now()).toUtc().toIso8601String()
        : null,
  });
}
