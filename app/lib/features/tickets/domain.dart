import 'package:flutter/material.dart';

import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';

enum TicketStatus {
  received('received', 'تم الاستلام', AppColors.amber),
  inProgress('in_progress', 'قيد المعالجة', AppColors.sky),
  resolved('resolved', 'تم الحل', AppColors.emerald);

  const TicketStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static TicketStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => received);
}

const ticketCategories = [
  'مشاكل Odoo والطباعة',
  'نظام SAP والمالية',
  'أعطال لابتوب / حاسوب',
  'شبكة / إنترنت / شريحة',
  'أخرى',
];

class Ticket implements Entity {
  Ticket({
    required this.id,
    this.code,
    this.employeeId,
    required this.employeeName,
    required this.branch,
    required this.category,
    this.device = '',
    required this.description,
    this.status = TicketStatus.received,
    this.assignedTo,
    required this.createdAt,
    this.resolvedAt,
  });

  @override
  final String id;
  final String? code;
  final String? employeeId;
  final String employeeName;
  final String branch;
  final String category;
  final String device;
  final String description;
  final TicketStatus status;
  final String? assignedTo;
  final DateTime createdAt;
  final DateTime? resolvedAt;

  bool get isOpen => status != TicketStatus.resolved;

  factory Ticket.fromJson(Map<String, dynamic> j) => Ticket(
        id: s(j, 'id'),
        code: sn(j, 'code'),
        employeeId: sn(j, 'employee_id'),
        employeeName: s(j, 'employee_name'),
        branch: s(j, 'branch', 'KRT'),
        category: s(j, 'category'),
        device: s(j, 'device'),
        description: s(j, 'description'),
        status: TicketStatus.parse(sn(j, 'status')),
        assignedTo: sn(j, 'assigned_to'),
        createdAt: dt(j, 'created_at') ?? DateTime.now(),
        resolvedAt: dt(j, 'resolved_at'),
      );

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'employee_id': employeeId,
        'employee_name': employeeName,
        'branch': branch,
        'category': category,
        'device': device,
        'description': description,
        'status': status.db,
        'assigned_to': assignedTo,
        'created_at': createdAt.toUtc().toIso8601String(),
        'resolved_at': resolvedAt?.toUtc().toIso8601String(),
      };

  Ticket withStatus(TicketStatus st) => Ticket.fromJson(toJson()
    ..['status'] = st.db
    ..['resolved_at'] = st == TicketStatus.resolved ? DateTime.now().toUtc().toIso8601String() : null);
}
