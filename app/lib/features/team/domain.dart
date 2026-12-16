import '../../core/config/branches.dart';
import '../../core/security/permission_catalog.dart';
import '../../core/security/rbac.dart';

/// A member of the IT team as the manager sees them.
class TeamMember {
  const TeamMember({
    required this.id,
    required this.name,
    required this.role,
    this.email,
    this.siteCodes,
    this.active = true,
    this.accepted = true,
    this.overrides = const {},
    this.rowVersion,
  });

  final String id;
  final String name;
  final String? email;
  final AppRole role;

  /// Branch codes this person may work in. Null: all branches.
  final List<String>? siteCodes;
  final bool active;

  /// False while the e-mail invitation has not been accepted (server mode).
  final bool accepted;

  /// Personal changes over the role defaults: code -> true (granted) / false (revoked).
  final Map<String, bool> overrides;
  final int? rowVersion;

  Set<String> get effective => PermissionCatalog.effective(role, overrides);
  bool fromRole(String code) => PermissionCatalog.roleDefaults(role).contains(code);

  String get sitesLabel =>
      siteCodes == null || siteCodes!.isEmpty ? Branches.label(Branches.all) : siteCodes!.map(Branches.label).join('، ');

  String get statusLabel => !active ? 'موقوف' : (!accepted ? 'بانتظار قبول الدعوة' : 'مفعّل');
}

/// Rules the app checks before a change (the server enforces the same ones).
abstract final class TeamRules {
  static int tier(AppRole r) => switch (r) {
    AppRole.itManager => 3,
    AppRole.itSpecialist => 2,
    AppRole.helpDesk => 1,
  };

  static void checkEdit({
    required String myId,
    required AppRole myRole,
    required TeamMember target,
    AppRole? newRole,
    bool? newActive,
    bool changesSites = false,
  }) {
    final self = target.id == myId;
    if (self && ((newRole != null && newRole != target.role) || (newActive != null && newActive != target.active) || changesSites)) {
      throw AccessDenied('لا يمكنك تغيير دورك أو فروعك أو حالة حسابك بنفسك');
    }
    if (tier(target.role) > tier(myRole)) throw AccessDenied('لا يمكنك تعديل مستخدم أعلى منك في الدور');
    if (newRole != null && tier(newRole) > tier(myRole)) throw AccessDenied('لا يمكنك منح دور أعلى من دورك');
  }

  static void checkOverride({
    required String myId,
    required AppRole myRole,
    required Set<String> myCodes,
    required TeamMember target,
    required String code,
    required bool? granted,
  }) {
    if (target.id == myId) throw AccessDenied('لا يمكنك تعديل صلاحياتك بنفسك');
    if (tier(target.role) > tier(myRole)) throw AccessDenied('لا يمكنك تعديل صلاحيات مستخدم أعلى منك في الدور');
    final grants = granted ?? target.fromRole(code);
    if (grants && !myCodes.contains(code)) {
      throw AccessDenied('لا يمكنك منح صلاحية لا تملكها: ${PermissionCatalog.of(code)?.label ?? code}');
    }
  }

  static void checkKeepsManager(List<TeamMember> team, TeamMember target, {AppRole? newRole, bool? newActive}) {
    bool isMgr(TeamMember m) => m.active && m.role == AppRole.itManager;
    final after = team.map(
      (m) => m.id == target.id ? TeamMember(id: m.id, name: m.name, role: newRole ?? m.role, active: newActive ?? m.active) : m,
    );
    if (team.any(isMgr) && !after.any(isMgr)) throw AccessDenied('يجب أن يبقى مدير تقنية معلومات واحد مفعّل على الأقل');
  }
}
