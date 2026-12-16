/// Role based access control. The same matrix is enforced on the server by
/// PostgreSQL Row Level Security (see backend/supabase/migrations).
enum AppRole {
  itManager('it_manager', 'IT Manager', 'مدير تقنية المعلومات — صلاحيات كاملة'),
  itSpecialist('it_specialist', 'IT Specialist', 'أخصائي شبكات وأنظمة'),
  helpDesk('help_desk', 'IT Help Desk', 'دعم فني');

  const AppRole(this.db, this.title, this.description);
  final String db;
  final String title;
  final String description;

  /// Short Arabic name, e.g. "مدير تقنية المعلومات".
  String get arabicTitle => description.split(' — ').first;

  static AppRole parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => helpDesk);
}

enum Permission {
  revealSecrets,
  writeSecrets,
  editAssets,
  deleteRecords,
  toggleSimStatus,
  manageLicenses,
  manageUsers,
  viewFullAudit,
  editEmployees,
  workTickets,
}

const Map<AppRole, Set<Permission>> _matrix = {
  AppRole.itManager: {...Permission.values},
  AppRole.itSpecialist: {
    Permission.writeSecrets,
    Permission.editAssets,
    Permission.toggleSimStatus,
    Permission.editEmployees,
    Permission.workTickets,
  },
  AppRole.helpDesk: {
    Permission.workTickets,
  },
};

extension RoleCan on AppRole {
  bool can(Permission p) => _matrix[this]!.contains(p);
}

/// Thrown when the current user lacks a permission.
class AccessDenied implements Exception {
  AccessDenied(this.message);
  final String message;
  @override
  String toString() => message;
}
