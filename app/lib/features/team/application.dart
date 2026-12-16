import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/security/app_user.dart';
import '../../core/security/auth_service.dart';
import '../../core/security/permission_catalog.dart';
import '../../core/security/rbac.dart';
import 'domain.dart';

/// Where the team lives: on this device (standalone) or on the server.
abstract class TeamStore {
  bool get isRemote;
  Future<List<TeamMember>> list();
  Future<void> invite({required String name, required String email, required AppRole role, List<String>? siteCodes});
  Future<void> resendInvite(TeamMember m);
  Future<void> update(TeamMember m, {AppRole? role, List<String>? siteCodes, bool setSites = false, bool? active});
  Future<void> setOverride(TeamMember m, String code, bool? granted);
}

class LocalTeamStore implements TeamStore {
  LocalTeamStore(this._auth);
  final LocalAuthService _auth;

  @override
  bool get isRemote => false;

  @override
  Future<List<TeamMember>> list() async => [
    for (final r in _auth.users)
      TeamMember(
        id: r['id'] as String,
        name: r['name'] as String,
        role: AppRole.parse(r['role'] as String?),
        siteCodes: LocalAuthService.sitesOf(r),
        active: r['active'] != false,
        overrides: LocalAuthService.overridesOf(r),
      ),
  ]..sort((a, b) => TeamRules.tier(b.role).compareTo(TeamRules.tier(a.role)));

  @override
  Future<void> invite({required String name, required String email, required AppRole role, List<String>? siteCodes}) =>
      throw UnsupportedError('Local users are created with a PIN');

  @override
  Future<void> resendInvite(TeamMember m) async {}

  @override
  Future<void> update(TeamMember m, {AppRole? role, List<String>? siteCodes, bool setSites = false, bool? active}) async =>
      _auth.updateUser(m.id, role: role, sites: siteCodes, setSites: setSites, active: active);

  @override
  Future<void> setOverride(TeamMember m, String code, bool? granted) async => _auth.setOverride(m.id, code, granted);
}

class RemoteTeamStore implements TeamStore {
  RemoteTeamStore(this._client);
  final SupabaseClient _client;
  Map<String, String>? _permIds;

  @override
  bool get isRemote => true;

  static String serverRole(AppRole r) => r == AppRole.helpDesk ? 'it_help_desk' : r.db;

  List<String>? _ids(List<String>? codes) => codes == null || codes.isEmpty ? null : [for (final c in codes) ?OrgData.siteIdOf(c)];

  @override
  Future<List<TeamMember>> list() async {
    final rows = (await _client.rpc('team_list') as List).cast<Map<String, dynamic>>();
    return [
      for (final r in rows)
        TeamMember(
          id: r['id'] as String,
          name: r['full_name'] as String,
          email: r['email'] as String?,
          role: AppRole.parse(r['role'] as String?),
          siteCodes: (r['allowed_site_ids'] as List?)?.map((id) => OrgData.siteCodeOf(id as String)).toList(),
          active: r['is_active'] != false,
          accepted: r['accepted'] == true,
          overrides: Map<String, bool>.from((r['overrides'] as Map?) ?? const {}),
          rowVersion: r['row_version'] as int?,
        ),
    ];
  }

  Future<void> _invoke(Map<String, dynamic> body) async {
    try {
      await _client.functions.invoke('invite-user', body: body);
    } on FunctionException catch (e) {
      final msg = '${e.details is Map ? (e.details as Map)['error'] : e.details}';
      if (msg.contains('domain')) throw AccessDenied('البريد ليس من نطاقات بريد الجهة المسموح بها (الإعدادات ← إعدادات الجهة)');
      if (msg.contains('duplicate') || msg.contains('already')) throw AccessDenied('هذا البريد مسجل مسبقاً');
      throw AccessDenied('تعذر إرسال الدعوة: $msg');
    }
  }

  @override
  Future<void> invite({required String name, required String email, required AppRole role, List<String>? siteCodes}) =>
      _invoke({'kind': 'it_user', 'email': email, 'full_name': name, 'role_code': serverRole(role), 'allowed_site_ids': _ids(siteCodes)});

  @override
  Future<void> resendInvite(TeamMember m) => _invoke({'kind': 'resend', 'it_user_id': m.id});

  @override
  Future<void> update(TeamMember m, {AppRole? role, List<String>? siteCodes, bool setSites = false, bool? active}) async {
    final patch = <String, dynamic>{
      'row_version': ?m.rowVersion,
      if (role != null) 'role_id': (await _client.from('roles').select('id').eq('code', serverRole(role)).single())['id'],
      if (setSites) 'allowed_site_ids': _ids(siteCodes),
      'is_active': ?active,
    };
    await _client.from('it_users').update(patch).eq('id', m.id);
  }

  @override
  Future<void> setOverride(TeamMember m, String code, bool? granted) async {
    _permIds ??= {
      for (final r in (await _client.from('permissions').select('id, action_code') as List).cast<Map<String, dynamic>>())
        r['action_code'] as String: r['id'] as String,
    };
    final pid = _permIds![code]!;
    if (granted == null) {
      await _client.from('it_user_permissions').delete().eq('it_user_id', m.id).eq('permission_id', pid);
    } else {
      await _client.from('it_user_permissions').upsert({
        'it_user_id': m.id,
        'permission_id': pid,
        'effect': granted ? 'grant' : 'revoke',
        'scope': 'site',
      });
    }
  }
}

final teamStoreProvider = Provider<TeamStore>((ref) {
  final c = ref.watch(supabaseProvider);
  return c == null ? LocalTeamStore(ref.watch(authServiceProvider) as LocalAuthService) : RemoteTeamStore(c);
});

/// The team list; call `ref.invalidate(teamProvider)` after a change.
final teamProvider = FutureProvider<List<TeamMember>>((ref) => ref.watch(teamStoreProvider).list());

/// Use cases with the same checks the server applies, plus the audit log.
class TeamActions {
  TeamActions(this._ref);
  final Ref _ref;
  TeamStore get _store => _ref.read(teamStoreProvider);

  Future<AppUser> _me(String what) => requirePermission(_ref, Permission.manageUsers, what);

  Future<void> _done(AppUser me, String action, String details) async {
    await _ref.read(auditServiceProvider).log(me, action, details);
    _ref.invalidate(teamProvider);
  }

  Future<void> invite({required String name, required String email, required AppRole role, List<String>? siteCodes}) async {
    final me = await _me('دعوة مستخدم');
    if (TeamRules.tier(role) > TeamRules.tier(me.role)) throw AccessDenied('لا يمكنك منح دور أعلى من دورك');
    final e = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) throw AccessDenied('البريد الإلكتروني غير صحيح');
    final domains = OrgDomains.allowed(_ref);
    if (domains.isNotEmpty && !domains.any((d) => e.endsWith('@$d'))) {
      throw AccessDenied('يُسمح فقط ببريد الجهة: ${domains.map((d) => '@$d').join('، ')}');
    }
    await _store.invite(name: name.trim(), email: e, role: role, siteCodes: siteCodes);
    await _done(me, 'دعوة مستخدم', '$e (${role.title})');
  }

  Future<void> resendInvite(TeamMember m) async {
    final me = await _me('إعادة إرسال دعوة');
    await _store.resendInvite(m);
    await _done(me, 'إعادة إرسال دعوة', m.email ?? m.name);
  }

  Future<void> update(
    TeamMember m,
    List<TeamMember> team, {
    AppRole? role,
    List<String>? siteCodes,
    bool setSites = false,
    bool? active,
  }) async {
    final me = await _me('تعديل مستخدم');
    TeamRules.checkEdit(myId: me.id, myRole: me.role, target: m, newRole: role, newActive: active, changesSites: setSites);
    TeamRules.checkKeepsManager(team, m, newRole: role, newActive: active);
    await _store.update(m, role: role, siteCodes: siteCodes, setSites: setSites, active: active);
    final what = [
      if (role != null) 'الدور: ${role.title}',
      if (setSites) 'الفروع: ${siteCodes == null || siteCodes.isEmpty ? 'الكل' : siteCodes.join('، ')}',
      if (active != null) active ? 'تفعيل' : 'إيقاف',
    ].join(' • ');
    await _done(me, 'تعديل مستخدم', '${m.name}: $what');
  }

  /// granted: true = give, false = take away, null = back to the role default.
  Future<void> setOverride(TeamMember m, String code, bool? granted) async {
    final me = await _me('تعديل صلاحيات مستخدم');
    TeamRules.checkOverride(myId: me.id, myRole: me.role, myCodes: me.effectiveCodes, target: m, code: code, granted: granted);
    // Back to the role default when the choice equals it.
    final value = granted == null || granted == m.fromRole(code) ? null : granted;
    await _store.setOverride(m, code, value);
    final label = PermissionCatalog.of(code)?.label ?? code;
    await _done(me, 'تعديل صلاحيات مستخدم', '${m.name}: ${value == null ? 'إعادة للافتراضي' : (value ? 'منح' : 'سحب')} — $label');
  }

  Future<void> resetOverrides(TeamMember m) async {
    final me = await _me('تعديل صلاحيات مستخدم');
    TeamRules.checkEdit(myId: me.id, myRole: me.role, target: m);
    if (m.id == me.id) throw AccessDenied('لا يمكنك تعديل صلاحياتك بنفسك');
    for (final code in m.overrides.keys.toList()) {
      await _store.setOverride(m, code, null);
    }
    await _done(me, 'تعديل صلاحيات مستخدم', '${m.name}: إعادة كل الصلاحيات لافتراضي الدور');
  }
}

final teamActionsProvider = Provider<TeamActions>(TeamActions.new);

/// Company e-mail domains (Settings → organization). Synced from org_settings.
abstract final class OrgDomains {
  static const metaKey = 'cfg.allowed_email_domains';

  static List<String> allowed(Ref ref) => read(ref.read(storeProvider).meta(metaKey));

  static List<String> read(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    return raw
        .replaceAll(RegExp(r'[\[\]"]'), '')
        .split(RegExp(r'[,\s]+'))
        .map((d) => d.trim().toLowerCase().replaceFirst('@', ''))
        .where((d) => d.isNotEmpty)
        .toList();
  }
}
