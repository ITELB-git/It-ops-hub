import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/features/staff_app/application.dart';
import 'package:it_ops_hub/features/staff_app/domain.dart';
import 'package:it_ops_hub/features/staff_app/staff_ui.dart';

import 'fixtures/sample_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  test('staff app: only the manager designs and publishes it', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    OrgData.attach(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 's', role: AppRole.itSpecialist, pin: '1234');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    Future<void> as(String n) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == n)['id'] as String, '1234');
    final a = c.read(staffAppActionsProvider);

    await as('s');
    await expectLater(a.publish(a.current()), throwsA(isA<AccessDenied>()));

    await as('m');
    var p = a.current();
    expect(p.published, isFalse);
    await expectLater(a.save(p.copyWith(services: [])), throwsStateError);
    await expectLater(a.save(p.copyWith(services: ['contact'])), throwsStateError); // no support contact
    await expectLater(a.save(p.copyWith(publicUrl: 'http://x')), throwsStateError);

    final cats = OrgData.options('ticket_category').keys.take(2).toList();
    p = await a.publish(
      p.copyWith(appName: 'دعم الموظفين', companyName: 'شركة مثال', dark: true, ticketCategories: cats, requestTypes: ['accessory']),
    );
    expect(p.published, isTrue);
    expect(p.version, 1);
    p = await a.publish(p);
    expect(p.version, 2);
    expect(c.read(staffAppRepo).list(), hasLength(1));

    final cfg = StaffConfig(a.previewConfig(p));
    expect(cfg.appName, 'دعم الموظفين');
    expect(cfg.company, 'شركة مثال');
    expect(cfg.dark, isTrue);
    expect(cfg.categories.map((x) => x.$1), cats);
    expect(cfg.requestTypes, ['accessory']);

    p = await a.unpublish(p);
    expect(p.published, isFalse);
  });

  testWidgets('staff app screens: report a problem and see it in my items', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cfg = StaffConfig(
      StaffAppProfile(
        id: 'x',
        appName: 'دعم الموظفين',
        companyName: 'شركة مثال',
      ).publicConfig(orgName: '', categories: [('printer', 'الطابعات'), ('network', 'الشبكة')]),
    );
    final backend = PreviewStaffBackend(name: 'سارة');
    await tester.pumpWidget(StaffAppView(config: cfg, backend: backend));
    await tester.pumpAndSettle();
    expect(find.text('دعم الموظفين'), findsOneWidget);
    expect(find.textContaining('سارة'), findsOneWidget);

    await tester.tap(find.text(StaffService.tickets.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الطابعات'));
    await tester.enterText(find.widgetWithText(TextField, 'صف المشكلة'), 'الطابعة في الطابق الثاني لا تعمل');
    await tester.tap(find.text('إرسال البلاغ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('#1043'), findsWidgets);

    await tester.tap(find.text(StaffService.myItems.label));
    await tester.pumpAndSettle();
    expect(find.text('الطابعة في الطابق الثاني لا تعمل'), findsOneWidget);
    expect(find.text('قيّم الخدمة'), findsOneWidget);
  });
}
