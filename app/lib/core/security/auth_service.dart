import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../storage/local_store.dart';
import '../storage/repository.dart';
import 'app_user.dart';
import 'rbac.dart';

/// Signs users in.
///
/// * Standalone mode: users are kept on the device with a PBKDF2-hashed PIN.
/// * Server mode: Supabase Auth (email + password); the role and branch come
///   from the `profiles` table so they cannot be changed from the client.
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

  AppUser _toUser(Map<String, dynamic> r) =>
      AppUser(id: r['id'] as String, name: r['name'] as String, role: AppRole.parse(r['role'] as String?), branch: r['branch'] as String?);

  @override
  Future<AppUser?> restore() async => null; // always ask for the PIN on start

  @override
  Future<AppUser> signIn(String login, String secret) async {
    final r = _store.get(table, login);
    if (r == null) throw AccessDenied('المستخدم غير موجود');
    final h = await _hash(secret, base64Decode(r['salt'] as String));
    if (h != r['hash']) throw AccessDenied('الرمز السري غير صحيح');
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
    final p = await _client.from('profiles').select().eq('user_id', u.id).maybeSingle();
    if (p == null) throw AccessDenied('لا يوجد ملف صلاحيات لهذا الحساب. اطلب من مدير تقنية المعلومات تفعيله.');
    return AppUser(
      id: u.id,
      name: p['full_name'] as String,
      role: AppRole.parse(p['role'] as String?),
      branch: p['branch'] as String?,
      email: u.email,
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
