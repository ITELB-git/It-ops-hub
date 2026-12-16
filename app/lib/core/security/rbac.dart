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

  /// Accepts app codes and server role codes (it_help_desk).
  static AppRole parse(String? v) =>
      values.firstWhere((e) => e.db == v || 'it_${e.db}' == v || e.db == 'help_desk' && v == 'it_help_desk', orElse: () => helpDesk);
}

/// App permissions and the server permission codes that grant them
/// (backend/supabase/migrations: permissions table). On the server the IT
/// manager can grant or revoke each one per person.
enum Permission {
  revealSecrets('vault.reveal'),
  writeSecrets('vault.write'),
  editAssets('assets.write'),
  deleteRecords('assets.delete'),
  toggleSimStatus('sims.write'),
  manageLicenses('licenses.write'),
  manageUsers('users.manage'),
  viewFullAudit('audit.read_all'),
  editEmployees('employees.write'),
  workTickets('tickets.write');

  const Permission(this.code);
  final String code;

  static Set<Permission> fromCodes(Iterable<String> codes) {
    final c = codes.toSet();
    return {for (final p in values) if (c.contains(p.code)) p};
  }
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
