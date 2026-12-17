import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/permission_catalog.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/features/team/application.dart';
import 'package:it_ops_hub/features/team/domain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  test('permission catalogue matches the database seed', () {
    final fromSql = <String, String>{};
    final files = Directory('../backend/supabase/migrations').listSync().whereType<File>().where((f) => f.path.endsWith('.sql')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final sql = f.readAsStringSync();
      for (var i = sql.indexOf('insert into permissions'); i >= 0; i = sql.indexOf('insert into permissions', i + 1)) {
        final seed = sql.substring(i, sql.indexOf(') v(a, d);', i));
        for (final m in RegExp(r"\('([a-z_]+\.[a-z_]+)','([^']+)'\)").allMatches(seed)) {
          fromSql[m.group(1)!] = m.group(2)!;
        }
      }
      // Later migrations may relabel a permission (update ... when 'code' then 'label').
      for (final m in RegExp(r"when '([a-z_]+\.[a-z_]+)'\s+then '([^']+)'").allMatches(sql)) {
        fromSql[m.group(1)!] = m.group(2)!;
      }
    }
    expect({for (final p in PermissionCatalog.all) p.code: p.label}, fromSql);
    for (final p in PermissionCatalog.all) {
      expect(PermissionCatalog.modules.containsKey(p.module), isTrue, reason: p.code);
    }
    for (final p in Permission.values) {
      expect(PermissionCatalog.of(p.code), isNotNull, reason: p.code);
    }
  });

  test('role defaults follow the database rules', () {
    final spec = PermissionCatalog.roleDefaults(AppRole.itSpecialist);
    expect(spec, containsAll(['assets.write', 'custody.verify', 'vault.read_meta', 'licenses.write']));
    expect(spec.intersection({'vault.reveal', 'users.manage', 'settings.manage', 'org.write', 'strategy.read', 'assets.delete'}), isEmpty);
    final desk = PermissionCatalog.roleDefaults(AppRole.helpDesk);
    expect(desk, hasLength(14));
    expect(spec, containsAll(['requests.write', 'procurement.write']));
    expect(spec.intersection({'requests.approve', 'procurement.approve'}), isEmpty);
    expect(desk.contains('assets.write'), isFalse);
    expect(PermissionCatalog.roleDefaults(AppRole.itManager), hasLength(PermissionCatalog.all.length));
  });

  group('team management (standalone)', () {
    late ProviderContainer c;
    late LocalAuthService auth;

    Future<String> user(String name, AppRole role) async {
      await auth.createUser(name: name, role: role, pin: '1234');
      return auth.users.firstWhere((u) => u['name'] == name)['id'] as String;
    }

    Future<void> signInAs(String id) => c.read(sessionProvider.notifier).signIn(id, '1234');
    Future<TeamMember> member(String id) async => (await c.read(teamStoreProvider).list()).firstWhere((m) => m.id == id);
    Future<List<TeamMember>> team() => c.read(teamStoreProvider).list();

    setUp(() {
      final store = SqliteLocalStore.memory();
      OrgData.attach(store);
      OrgData.ensureDefaults();
      auth = LocalAuthService(store);
      c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    });
    tearDown(() => c.dispose());

    test('manager grants and revokes per person; the person signs in with them', () async {
      final mgr = await user('المدير', AppRole.itManager);
      final desk = await user('الدعم', AppRole.helpDesk);
      await signInAs(mgr);
      final actions = c.read(teamActionsProvider);

      await actions.setOverride(await member(desk), 'assets.write', true);
      await actions.setOverride(await member(desk), 'tickets.write', false);
      expect((await member(desk)).overrides, {'assets.write': true, 'tickets.write': false});

      await signInAs(desk);
      final u = c.read(sessionProvider)!;
      expect(u.can(Permission.editAssets), isTrue);
      expect(u.can(Permission.workTickets), isFalse);

      await signInAs(mgr);
      // Setting a permission back to the role default removes the override.
      await actions.setOverride(await member(desk), 'tickets.write', true);
      expect((await member(desk)).overrides, {'assets.write': true});
      await actions.resetOverrides(await member(desk));
      expect((await member(desk)).overrides, isEmpty);
    });

    test('nobody edits themselves; the last manager stays; suspended cannot sign in', () async {
      final mgr = await user('المدير', AppRole.itManager);
      final spec = await user('الأخصائي', AppRole.itSpecialist);
      await signInAs(mgr);
      final actions = c.read(teamActionsProvider);

      expect(() async => actions.update(await member(mgr), await team(), role: AppRole.helpDesk), throwsA(isA<AccessDenied>()));
      expect(() async => actions.setOverride(await member(mgr), 'assets.delete', false), throwsA(isA<AccessDenied>()));

      await actions.update(await member(spec), await team(), active: false, setSites: true, siteCodes: ['MAIN']);
      expect((await member(spec)).active, isFalse);
      expect((await member(spec)).siteCodes, ['MAIN']);
      await expectLater(signInAs(spec), throwsA(isA<AccessDenied>()));

      await actions.update(await member(spec), await team(), active: true);
      await signInAs(spec);
      expect(c.read(sessionProvider)!.branch, 'MAIN');
    });

    test('a specialist with users.manage cannot promote or grant what they lack', () async {
      final mgr = await user('المدير', AppRole.itManager);
      final spec = await user('الأخصائي', AppRole.itSpecialist);
      final desk = await user('الدعم', AppRole.helpDesk);
      await signInAs(mgr);
      await c.read(teamActionsProvider).setOverride(await member(spec), 'users.manage', true);

      await signInAs(spec);
      final actions = c.read(teamActionsProvider);
      expect(() async => actions.update(await member(desk), await team(), role: AppRole.itManager), throwsA(isA<AccessDenied>()));
      expect(() async => actions.setOverride(await member(desk), 'vault.reveal', true), throwsA(isA<AccessDenied>()));
      expect(() async => actions.update(await member(mgr), await team(), active: false), throwsA(isA<AccessDenied>()));
      await actions.setOverride(await member(desk), 'assets.write', true); // the specialist holds it
      expect((await member(desk)).overrides, {'assets.write': true});

      await signInAs(desk);
      expect(
        () => c.read(teamActionsProvider).setOverride(TeamMember(id: spec, name: 'x', role: AppRole.itSpecialist), 'assets.write', false),
        throwsA(isA<AccessDenied>()),
      );
    });

    test('e-mail domains are read from settings', () {
      expect(OrgDomains.read('["company.com","@Branch.Company.com"]'), ['company.com', 'branch.company.com']);
      expect(OrgDomains.read('company.com\nother.org'), ['company.com', 'other.org']);
      expect(OrgDomains.read(null), isEmpty);
    });
  });
}
