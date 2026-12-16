import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/security/secret_vault.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/storage/repository.dart';
import 'package:it_ops_hub/features/devices/application.dart';
import 'package:it_ops_hub/features/devices/domain.dart';
import 'package:it_ops_hub/features/licenses/domain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  test('RBAC matrix', () {
    expect(AppRole.itManager.can(Permission.revealSecrets), isTrue);
    expect(AppRole.itSpecialist.can(Permission.revealSecrets), isFalse);
    expect(AppRole.itSpecialist.can(Permission.editAssets), isTrue);
    expect(AppRole.helpDesk.can(Permission.toggleSimStatus), isFalse);
    expect(AppRole.helpDesk.can(Permission.workTickets), isTrue);
  });

  test('repository soft-deletes and tracks changed columns', () {
    final store = SqliteLocalStore.memory();
    OrgData.attach(store);
    final repo = Repository<Device>(store, 'assets', Device.fromJson);
    final d = Device(id: newId(), category: 'printer', model: 'HP M141w', branch: 'MAIN');
    repo.save(d);
    expect(repo.list(), hasLength(1));
    expect(repo.list().single.type, DeviceType.printer);
    expect(store.dirtyRows('assets'), hasLength(1));
    expect(store.get('assets', d.id)!['site_id'], OrgData.siteIdOf('MAIN'));
    store.put('assets', {...store.get('assets', d.id)!, '_changed': <String>[], 'row_version': 1}, dirty: false);
    repo.delete(d.id);
    expect(repo.list(), isEmpty);
    final row = store.dirtyRows('assets').single;
    expect(row['deleted_at'], isNotNull);
    expect(row['_changed'], ['deleted_at']);
  });

  test('local vault encrypts at rest and decrypts', () async {
    final store = SqliteLocalStore.memory();
    final vault = LocalSecretVault(store);
    await vault.put('devices', 'x', 'admin_password', 'S3cret!');
    final raw = jsonEncode(store.all('_secrets'));
    expect(raw.contains('S3cret!'), isFalse);
    expect(await vault.reveal('devices', 'x', 'admin_password'), 'S3cret!');
  });

  test('local PIN login', () async {
    final auth = LocalAuthService(SqliteLocalStore.memory());
    await auth.createUser(name: 'Mohamed', role: AppRole.itManager, pin: '2468');
    final id = auth.users.single['id'] as String;
    expect((await auth.signIn(id, '2468')).role, AppRole.itManager);
    expect(() => auth.signIn(id, '0000'), throwsA(isA<AccessDenied>()));
  });

  test('license countdown and renewal', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final l = License(
      id: '1',
      title: 't',
      startsOn: today.subtract(const Duration(days: 351)),
      expiresOn: today.add(const Duration(days: 14)),
    );
    expect(l.daysLeft, 14);
    expect(l.isUrgent, isTrue);
    expect(l.renewed().daysLeft, 365);
  });

  test('help desk cannot reveal passwords and the attempt is audited', () async {
    final store = SqliteLocalStore.memory();
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'Desk', role: AppRole.helpDesk, pin: '1111');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    await c.read(sessionProvider.notifier).signIn(auth.users.single['id'] as String, '1111');
    OrgData.attach(store);
    final d = Device(id: newId(), category: 'firewall', model: 'FortiGate', branch: 'MAIN');
    store.put('assets', d.toJson());
    await expectLater(c.read(deviceActionsProvider).reveal(d), throwsA(isA<AccessDenied>()));
    expect(store.all('_audit').any((r) => r['action'] == 'محاولة مرفوضة'), isTrue);
  });

  test('sample data has no passwords or real contacts', () {
    final raw = File('test/fixtures/sample_data.json').readAsStringSync();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    expect(data.keys, containsAll(['branches', 'devices', 'employees', 'sims', 'tickets', 'licenses']));
    expect(RegExp('pass', caseSensitive: false).hasMatch(raw), isFalse);
    expect(raw.contains('@'), isFalse);
  });

  test('app ships with no data', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    expect(pub.contains('assets/seed'), isFalse);
    expect(Directory('assets/seed').existsSync(), isFalse);
  });
}
