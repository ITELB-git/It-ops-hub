import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../org/org_data.dart';
import '../storage/local_store.dart';
import '../storage/repository.dart';
import 'app_user.dart';
import 'permission_catalog.dart';
import 'rbac.dart';

/// Signs users in.
///
/// * Standalone mode: users are kept on the device with a PBKDF2-hashed PIN.
/// * Server mode: Supabase Auth with the company e-mail (accounts are created
///   by invitation only). Role, branches and the per-person permissions come
///   from `my_profile()` so they cannot be changed from the client.
abstract class AuthService {
  bool get isRemote;
  Future<AppUser?> restore();
  Future<AppUser> signIn(String login, String secret);
  Future<void> signOut();
}

class LocalAuthService implements AuthService {
  LocalAuthService(this._store);
  static const table = '_users';
  final LocalStore _store;
  final _kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 60000, bits: 256);

  @override
  bool get isRemote => false;

  List<Map<String, dynamic>> get users => _store.all(table)..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
  bool get hasUsers => users.isNotEmpty;

  Future<String> _hash(String pin, List<int> salt) async {
    final k = await _kdf.deriveKey(secretKey: SecretKey(utf8.encode(pin)), nonce: salt);
    return base64Encode(await k.extractBytes());
  }

  Future<void> createUser({required String name, required AppRole role, String? branch, required String pin}) async {
    if (pin.length < 4) throw ArgumentError('PIN must be at least 4 digits');
    final rnd = Random.secure();
    final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
    _store.put(
      table,
      {
        'id': newId(),
        'name': name,
        'role': role.db,
        'branch': branch,
        'salt': base64Encode(salt),
        'hash': await _hash(pin, salt),
      },
      dirty: false,
    );
  }

  void deleteUser(String id) => _store.hardDelete(table, id);

  /// Branch codes a local user may work in (null = all).
  static List<String>? sitesOf(Map<String, dynamic> r) {
    final s = r['sites'];
    if (s is List) return s.isEmpty ? null : s.cast<String>();
    return r['branch'] == null ? null : [r['branch'] as String];
  }

  static Map<String, bool> overridesOf(Map<String, dynamic> r) =>
      Map<String, bool>.from((r['overrides'] as Map?) ?? const {});

  /// Role, branches and active flag (personal permissions: [setOverride]).
  void updateUser(String id, {AppRole? role, List<String>? sites, bool setSites = false, bool? active}) {
    final r = Map<String, dynamic>.from(_store.get(table, id)!);
    if (role != null) r['role'] = role.db;
    if (setSites) {
      r['sites'] = sites ?? const <String>[];
      r['branch'] = sites != null && sites.length == 1 ? sites.single : null;
    }
    if (active != null) r['active'] = active;
    _store.put(table, r, dirty: false);
  }

  /// Personal grant (true) / revoke (false) over the role default; null removes it.
  void setOverride(String id, String code, bool? granted) {
    final r = Map<String, dynamic>.from(_store.get(table, id)!);
    final o = overridesOf(r);
    granted == null ? o.remove(code) : o[code] = granted;
    r['overrides'] = o;
    _store.put(table, r, dirty: false);
  }

  AppUser _toUser(Map<String, dynamic> r) {
    final role = AppRole.parse(r['role'] as String?);
    final sites = sitesOf(r);
    return AppUser(
      id: r['id'] as String,
      name: r['name'] as String,
      role: role,
      branch: sites != null && sites.length == 1 ? sites.single : null,
      codes: PermissionCatalog.effective(role, overridesOf(r)),
    );
  }

  @override
  Future<AppUser?> restore() async => null; // always ask for the PIN on start

  @override
  Future<AppUser> signIn(String login, String secret) async {
    final r = _store.get(table, login);
    if (r == null) throw AccessDenied('المستخدم غير موجود');
    final h = await _hash(secret, base64Decode(r['salt'] as String));
    if (h != r['hash']) throw AccessDenied('الرمز السري غير صحيح');
    if (r['active'] == false) throw AccessDenied('هذا الحساب موقوف. راجع مدير تقنية المعلومات.');
    return _toUser(r);
  }

  @override
  Future<void> signOut() async {}
}

class RemoteAuthService implements AuthService {
  RemoteAuthService(this._client);
  final SupabaseClient _client;

  @override
  bool get isRemote => true;

  Future<AppUser> _profile(User u) async {
    final p = await _client.rpc('my_profile') as Map<String, dynamic>?;
    if (p == null || p['kind'] != 'it_user') {
      throw AccessDenied('هذا الحساب غير مسجل كمستخدم في قسم تقنية المعلومات. اطلب من المدير إرسال دعوة لبريدك.');
    }
    final sites = (p['allowed_site_ids'] as List?)?.cast<String>();
    return AppUser(
      id: p['id'] as String,
      name: p['full_name'] as String,
      role: AppRole.parse(p['role'] as String?),
      branch: sites != null && sites.length == 1 ? OrgData.siteCodeOf(sites.single) : null,
      email: u.email,
      codes: Set<String>.from((p['permissions'] ?? const []) as List),
    );
  }

  @override
  Future<AppUser?> restore() async {
    final u = _client.auth.currentUser;
    if (u == null) return null;
    try {
      return await _profile(u);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AppUser> signIn(String login, String secret) async {
    final res = await _client.auth.signInWithPassword(email: login.trim(), password: secret);
    return _profile(res.user!);
  }

  @override
  Future<void> signOut() => _client.auth.signOut();
}
