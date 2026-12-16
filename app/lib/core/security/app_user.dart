import 'rbac.dart';

class AppUser {
  const AppUser({required this.id, required this.name, required this.role, this.branch, this.email});

  final String id;
  final String name;
  final AppRole role;

  /// Null means the user may see all branches.
  final String? branch;
  final String? email;

  bool can(Permission p) => role.can(p);
}
