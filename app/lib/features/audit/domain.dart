import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

class AuditEntry implements Entity {
  AuditEntry({
    required this.id,
    required this.at,
    required this.userName,
    required this.role,
    required this.action,
    this.details = '',
  });

  @override
  final String id;
  final DateTime at;
  final String userName;
  final String role;
  final String action;
  final String details;

  factory AuditEntry.fromJson(Map<String, dynamic> j) => AuditEntry(
        id: s(j, 'id'),
        at: dt(j, 'at') ?? DateTime.now(),
        userName: s(j, 'user_name'),
        role: s(j, 'user_role'),
        action: s(j, 'action'),
        details: s(j, 'details'),
      );

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'at': at.toUtc().toIso8601String(),
        'user_name': userName,
        'user_role': role,
        'action': action,
        'details': details,
      };
}
