import 'rbac.dart';

class AppUser {
  const AppUser({required this.id, required this.name, required this.role, this.branch, this.email, this.permissions});

  final String id;
  final String name;
  final AppRole role;

  /// Null means the user may see all branches.
  final String? branch;
  final String? email;

  /// Effective permissions from the server (role defaults + the manager's
  /// per-person grants/revocations). Null: use the role defaults.
  final Set<Permission>? permissions;

  bool can(Permission p) => permissions?.contains(p) ?? role.can(p);
}
