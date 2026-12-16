import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../storage/local_store.dart';

/// Credential vault for device admin / OS passwords.
///
/// Secrets are never stored in the synced tables. Locally they are encrypted
/// with AES-256-GCM using a key kept in the OS key store (Windows DPAPI /
/// Android Keystore / iOS Keychain). On the server they are encrypted by the
/// `vault` Edge Function and only users allowed `vault.reveal` can read them.
abstract class SecretVault {
  Future<void> put(String ownerTable, String ownerId, String kind, String value);
  Future<String?> reveal(String ownerTable, String ownerId, String kind);
  Future<bool> has(String ownerTable, String ownerId, String kind);
}

class LocalSecretVault implements SecretVault {
  LocalSecretVault(this._store, {FlutterSecureStorage? keyStore})
      : _keyStore = keyStore ?? const FlutterSecureStorage();

  static const _table = '_secrets';
  static const _keyName = 'itops_vault_key_v1';
  final LocalStore _store;
  final FlutterSecureStorage _keyStore;
  final _algo = AesGcm.with256bits();
  SecretKey? _key;

  Future<SecretKey> _getKey() async {
    if (_key != null) return _key!;
    var b64 = await _keyStore.read(key: _keyName);
    if (b64 == null) {
      final k = await _algo.newSecretKey();
      b64 = base64Encode(await k.extractBytes());
      await _keyStore.write(key: _keyName, value: b64);
    }
    return _key = SecretKey(base64Decode(b64));
  }

  String _id(String t, String o, String k) => '$t:$o:$k';

  @override
  Future<void> put(String ownerTable, String ownerId, String kind, String value) async {
    final box = await _algo.encrypt(utf8.encode(value), secretKey: await _getKey());
    _store.put(_table, {'id': _id(ownerTable, ownerId, kind), 'box': base64Encode(box.concatenation())}, dirty: false);
  }

  @override
  Future<String?> reveal(String ownerTable, String ownerId, String kind) async {
    final row = _store.get(_table, _id(ownerTable, ownerId, kind));
    if (row == null) return null;
    final box = SecretBox.fromConcatenation(
      base64Decode(row['box'] as String),
      nonceLength: _algo.nonceLength,
      macLength: _algo.macAlgorithm.macLength,
    );
    return utf8.decode(await _algo.decrypt(box, secretKey: await _getKey()));
  }

  @override
  Future<bool> has(String ownerTable, String ownerId, String kind) async =>
      _store.get(_table, _id(ownerTable, ownerId, kind)) != null;
}

/// Server vault: values are encrypted / decrypted by the `vault` Edge
/// Function; the key never leaves the server and every reveal is authorized
/// and audited there.
class RemoteSecretVault implements SecretVault {
  RemoteSecretVault(this._client);
  final SupabaseClient _client;

  static String targetType(String ownerTable) => switch (ownerTable) {
        'devices' || 'assets' => 'asset',
        'employees' => 'employee',
        'network_devices' => 'network_device',
        'servers' => 'server',
        _ => 'general',
      };

  @override
  Future<void> put(String ownerTable, String ownerId, String kind, String value) async {
    final r = await _client.functions.invoke('vault', body: {
      'action': 'put',
      'target_type': targetType(ownerTable),
      'target_id': ownerId,
      'label': kind,
      'value': value,
    });
    if (r.status != 200) throw Exception('vault: ${r.data}');
  }

  @override
  Future<String?> reveal(String ownerTable, String ownerId, String kind) async {
    final r = await _client.functions.invoke('vault',
        body: {'action': 'reveal', 'target_type': targetType(ownerTable), 'target_id': ownerId, 'label': kind});
    if (r.status != 200) throw Exception('vault: ${r.data}');
    return (r.data as Map)['value'] as String?;
  }

  @override
  Future<bool> has(String ownerTable, String ownerId, String kind) async {
    final rows = await _client
        .from('vault_secrets_meta')
        .select('id')
        .eq('target_type', targetType(ownerTable))
        .eq('target_id', ownerId)
        .eq('label', kind)
        .isFilter('deleted_at', null);
    return (rows as List).isNotEmpty;
  }
}
