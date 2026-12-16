import 'permission_catalog.dart';
import 'rbac.dart';

class AppUser {
  const AppUser({required this.id, required this.name, required this.role, this.branch, this.email, this.codes});

  final String id;
  final String name;
  final AppRole role;

  /// Null means the user may see all branches.
  final String? branch;
  final String? email;

  /// Effective permission codes (role defaults + the manager's per-person
  /// grants/revocations), e.g. `assets.write`. Null: use the role defaults.
  final Set<String>? codes;

  Set<String> get effectiveCodes => codes ?? PermissionCatalog.roleDefaults(role);

  bool can(Permission p) => effectiveCodes.contains(p.code);
  bool canCode(String code) => effectiveCodes.contains(code);
}
