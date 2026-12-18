// Renders real screenshots of the main screens (desktop + phone).
// Run with:  flutter test test/screenshots --update-goldens --tags screenshots
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:it_ops_hub/app.dart';
import 'package:it_ops_hub/features/strategy/application.dart';
import 'package:it_ops_hub/core/config/org_settings.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/i18n/i18n.dart';
import 'package:it_ops_hub/core/i18n/language.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/features/auth/login_backdrop.dart';
import 'package:it_ops_hub/features/custody/custody_docs_page.dart';
import 'package:it_ops_hub/features/devices/device_details.dart';
import 'package:it_ops_hub/features/devices/devices_page.dart';
import 'package:it_ops_hub/features/devices/domain.dart';
import 'package:it_ops_hub/features/procurement/inquiries_panel.dart';
import 'package:it_ops_hub/features/procurement/procurement_page.dart';
import 'package:it_ops_hub/core/routing/app_router.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/io/xlsx.dart';
import 'package:it_ops_hub/core/widgets/common.dart';
import 'package:it_ops_hub/features/reports/data_io.dart';
import 'package:it_ops_hub/features/reports/reports_page.dart';
import 'package:it_ops_hub/features/reports/smart_import_view.dart';

import '../fixtures/sample_data.dart';

Future<void> _loadFonts() async {
  final cairo = FontLoader('Cairo');
  for (final w in ['400', '700', '800']) {
    cairo.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Cairo-$w.ttf').readAsBytesSync())));
  }
  await cairo.load();
  final icons = FontLoader('MaterialIcons');
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  icons.addFont(
    Future.value(ByteData.sublistView(File('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync())),
  );
  await icons.load();
}

/// The full fictitious data set used by the screenshots.
Future<void> _seed(SqliteLocalStore store) async {
  loadSampleData(store);
  addSampleCustodyDocs(store);
  addSampleProcurement(store);
  final auth = LocalAuthService(store);
  await auth.createUser(name: 'مدير تقنية المعلومات', role: AppRole.itManager, pin: '1234');
  await auth.createUser(name: 'أخصائي شبكات تجريبي', role: AppRole.itSpecialist, branch: 'HQ', pin: '1234');
  await auth.createUser(name: 'دعم فني تجريبي', role: AppRole.helpDesk, pin: '1234');
  await auth.createUser(name: 'دعم فني موقوف', role: AppRole.helpDesk, pin: '1234');
  String id(String n) => auth.users.firstWhere((u) => u['name'] == n)['id'] as String;
  auth.setOverride(id('دعم فني تجريبي'), 'assets.write', true);
  auth.setOverride(id('دعم فني تجريبي'), 'custody.write', true);
  auth.setOverride(id('دعم فني تجريبي'), 'export.run', false);
  auth.updateUser(id('دعم فني موقوف'), active: false);
  addSampleDeviceHistory(store, registeredBy: id('أخصائي شبكات تجريبي'));
  addSampleEmployeeFile(store, createdBy: id('أخصائي شبكات تجريبي'));
  addSampleStrategy(store);
  addSampleSimDetails(store);
  addSampleBills(store);
  addSampleDeviceFiles(store, by: id('أخصائي شبكات تجريبي'));
  addSampleCards(store);
  addSampleStaffApp(store);
}

void main() {
  FlutterSecureStorage.setMockInitialValues({});

  final cases = {'desktop': const Size(1440, 900), 'phone': const Size(412, 892)};
  for (final entry in cases.entries) {
    testWidgets('screenshots ${entry.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting('ar');
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = SqliteLocalStore.memory();
      await tester.runAsync(() => _seed(store));
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.runAsync(
        () => c
            .read(sessionProvider.notifier)
            .signIn(LocalAuthService(store).users.firstWhere((u) => u['role'] == 'it_manager')['id'] as String, '1234'),
      );
      await tester.runAsync(() => c.read(strategyActionsProvider).syncAutoProgress());
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
      await tester.pumpAndSettle();

      final emp = store.all('employees').firstWhere((e) => e['emp_code'] == 'EMP-03')['id'];
      for (final p in [
        '/dashboard',
        '/devices',
        '/employees',
        '/employees/$emp',
        '/custody',
        '/cards',
        '/tickets',
        '/procurement',
        '/licenses',
        '/strategy',
        '/staff-app',
        '/sims',
        '/reports',
        '/audit',
        '/team',
        '/settings',
      ]) {
        c.read(routerProvider).go(p);
        await tester.pumpAndSettle();
        if (p == '/team' && entry.key == 'desktop') {
          await tester.tap(find.text('دعم فني تجريبي').first);
          await tester.pumpAndSettle();
        }
        final name = p == '/employees/$emp' ? 'profile' : p.substring(1);
        await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_$name.png'));
      }
      // Card templates tab and the issue form.
      c.read(routerProvider).go('/cards');
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(SegmentedButton<int>), matching: find.textContaining('القوالب والإعدادات')));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_cards_templates.png'));
      await tester.tap(find.text('بطاقة الموظف').first);
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_card_template_form.png'));
      Navigator.of(tester.element(find.text('حفظ القالب'))).pop();
      await tester.pumpAndSettle();

      // Staff app designer: the sign-in screen preview and the distribution box.
      c.read(routerProvider).go('/staff-app');
      await tester.pumpAndSettle();
      if (entry.key == 'desktop') {
        await tester.tap(find.text('شاشة الدخول'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView).first, const Offset(0, -1700));
        await tester.pumpAndSettle();
        await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_staff_app_publish.png'));
      }

      // Monthly bills inside the SIMs page.
      c.read(routerProvider).go('/sims');
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(SegmentedButton<int>), matching: find.text('الفواتير الشهرية')));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_bills.png'));
      // The company form for a checked bill.
      final pay = find.text('طلب صرف للحسابات');
      await tester.ensureVisible(pay.first);
      await tester.pumpAndSettle();
      await tester.tap(pay.first);
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_bill_payment.png'));
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Strategy: a plan opened with its progress log, then the training tab.
      c.read(routerProvider).go('/strategy');
      await tester.pumpAndSettle();
      final plan = find.text('ترقية أجهزة اللابتوب إلى 16GB');
      if (plan.evaluate().isNotEmpty) {
        await tester.ensureVisible(plan.first);
        await tester.pumpAndSettle();
        await tester.tap(plan.first);
        await tester.pumpAndSettle();
      }
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_strategy_plan.png'));
      c.read(routerProvider).go('/dashboard');
      await tester.pumpAndSettle();
      c.read(routerProvider).go('/strategy');
      await tester.pumpAndSettle();
      final trainingTab = find.descendant(of: find.byType(SegmentedButton<int>), matching: find.text('تدريب الموظفين'));
      await tester.ensureVisible(trainingTab);
      await tester.pumpAndSettle();
      await tester.tap(trainingTab);
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_strategy_training.png'));

      c.read(routerProvider).go('/employees/$emp');
      await tester.pumpAndSettle();
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      await tester.dragFrom(Offset(size.width * 0.35, size.height * 0.7), const Offset(0, -700));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_profile_2.png'));

      // Device form with the laptop specs and holder choice.
      c.read(routerProvider).go('/devices');
      await tester.pumpAndSettle();
      final laptop = c.read(devicesRepo).list().firstWhere((d) => d.category == 'laptop' && d.assignedEmployeeId != null);
      c
          .read(devicesRepo)
          .save(
            Device(
              id: laptop.id,
              code: laptop.code,
              category: laptop.category,
              brand: 'Lenovo',
              model: laptop.model,
              serial: 'PF-3K29XQ',
              branch: laptop.branch,
              assignedEmployeeId: laptop.assignedEmployeeId,
              osType: laptop.osType,
              condition: 'good',
              hw: const {
                'cpu': 'Core i5',
                'ram': '16GB',
                'storage': '512GB SSD',
                'gpu': 'dedicated',
                'gpu_model': 'MX550 2GB',
                'screen': '14',
              },
            ),
          );
      openDeviceForm(tester.element(find.byType(DevicesPage)), existing: c.read(devicesRepo).byId(laptop.id));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_device_form.png'));
      Navigator.of(tester.element(find.byType(TextFormField).first)).pop();
      await tester.pumpAndSettle();

      // Device details: a shared router (settings, credentials hidden) and a laptop with its history.
      final router = c.read(devicesRepo).list().firstWhere((d) => d.type == DeviceType.network && d.shared);
      showDeviceDetails(tester.element(find.byType(DevicesPage)), router.id);
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_device_details_router.png'));
      await tester.ensureVisible(find.text('لصق نص الإعدادات'));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_device_files.png'));
      Navigator.of(tester.element(find.text('سجل الجهاز'))).pop();
      await tester.pumpAndSettle();
      showDeviceDetails(tester.element(find.byType(DevicesPage)), laptop.id);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -500));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_device_details_history.png'));
      Navigator.of(tester.element(find.text('سجل الجهاز'))).pop();
      await tester.pumpAndSettle();
      openDeviceForm(tester.element(find.byType(DevicesPage)), existing: router);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -700));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_device_form_router.png'));
      Navigator.of(tester.element(find.byType(TextFormField).first)).pop();
      await tester.pumpAndSettle();

      // Purchase orders tab, an order's details and the order form.
      c.read(routerProvider).go('/procurement');
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(RegExp(r'^(أوامر )?الشراء \(')));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_purchases.png'));
      showPurchaseDetails(tester.element(find.byType(ProcurementPage)), c.read(purchasesRepo).byId('po-2')!);
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_purchase_details.png'));
      Navigator.of(tester.element(find.text('مطابقة الفاتورة والاستلام'))).pop();
      await tester.pumpAndSettle();
      showReceiveReview(tester.element(find.byType(ProcurementPage)), 'po-2');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final el in find.byType(Image).evaluate()) {
          await precacheImage((el.widget as Image).image, el);
        }
      });
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_invoice_check.png'));
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -2000));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_invoice_check_2.png'));
      Navigator.of(tester.element(find.text('تأكيد الاستلام وإضافة الأصناف إلى الأصول'))).pop();
      await tester.pumpAndSettle();
      openPurchaseFromRequests(tester.element(find.byType(ProcurementPage)), [c.read(requestsRepo).byId('rq-3')!]);
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_purchase_form.png'));
      Navigator.of(tester.element(find.text('حفظ كمسودة'))).pop();
      await tester.pumpAndSettle();

      // A request with its signed HR form next to the reference signature, then the vendors tab.
      await tester.tap(find.textContaining(RegExp(r'^(طلبات الموظفين|الطلبات) \(')));
      await tester.pumpAndSettle();
      showRequestDetails(tester.element(find.byType(ProcurementPage)), c.read(requestsRepo).byId('rq-0')!);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final el in find.byType(Image).evaluate()) {
          await precacheImage((el.widget as Image).image, el);
        }
      });
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_request_details.png'));
      Navigator.of(tester.element(find.text('التوقيع المعتمد'))).pop();
      await tester.pumpAndSettle();
      showRequestDetails(tester.element(find.byType(ProcurementPage)), c.read(requestsRepo).byId('rq-3')!);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final el in find.byType(Image).evaluate()) {
          await precacheImage((el.widget as Image).image, el);
        }
      });
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -1000));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_request_whatsapp.png'));
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -2000));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_request_purchase.png'));
      Navigator.of(tester.element(find.text('طريقة التنفيذ'))).pop();
      await tester.pumpAndSettle();
      showPaymentRequest(tester.element(find.byType(ProcurementPage)), 'iq-1');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final el in find.byType(Image).evaluate()) {
          await precacheImage((el.widget as Image).image, el);
        }
      });
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_payment_request.png'));
      Navigator.of(tester.element(find.text('تجهيز البريد للحسابات').first)).pop();
      await tester.pumpAndSettle();
      openVendorForm(tester.element(find.byType(ProcurementPage)), existing: c.read(vendorsRepo).byId('vd-1'));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_vendor_form.png'));
      Navigator.of(tester.element(find.text('الاسم التجاري للمورد'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('الموردون ('));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_vendors.png'));

      // Review of signed custody forms: one with a difference, one matching.
      c.read(routerProvider).go('/custody');
      await tester.pumpAndSettle();
      for (final (doc, name) in [('cd-sample-5', 'custody_review_diff'), ('cd-sample-3', 'custody_review_ok')]) {
        showCustodyReview(tester.element(find.byType(CustodyDocsPage)), doc);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          for (final el in find.byType(Image).evaluate()) {
            await precacheImage((el.widget as Image).image, el);
          }
        });
        await tester.pumpAndSettle();
        await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_$name.png'));
        Navigator.of(tester.element(find.byType(CustodyDocsPage)), rootNavigator: true).pop();
        await tester.pumpAndSettle();
      }
    });
  }

  for (final entry in cases.entries) {
    testWidgets('screenshots empty ${entry.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting('ar');
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // First run: no users, no data, default settings. Freeze the sign-in animations so the frame can settle.
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      OrgSettings.reset();
      final store = SqliteLocalStore.memory();
      OrgData.attach(store);
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ComputerButton));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_empty_setup.png'));

      await tester.runAsync(() async {
        await LocalAuthService(store).createUser(name: 'مدير تقنية المعلومات', role: AppRole.itManager, pin: '1234');
        await c.read(sessionProvider.notifier).signIn(LocalAuthService(store).users.single['id'] as String, '1234');
      });
      await tester.pumpAndSettle();
      for (final p in ['/dashboard', '/devices', '/settings']) {
        c.read(routerProvider).go(p);
        await tester.pumpAndSettle();
        await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_empty_${p.substring(1)}.png'));
      }
    });
  }

  for (final entry in cases.entries) {
    testWidgets('screenshots login ${entry.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting('ar');
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      OrgSettings.reset();
      final store = SqliteLocalStore.memory();
      OrgData.attach(store);
      store.putMany('sites', [
        {'id': 'site-main', 'code': 'MAIN', 'name_ar': 'المقر الرئيسي', 'is_active': true},
        {'id': 'site-b2', 'code': 'B2', 'name_ar': 'الفرع الثاني', 'is_active': true},
      ]);
      await tester.runAsync(() async {
        final auth = LocalAuthService(store);
        await auth.createUser(name: 'سارة أحمد', role: AppRole.itManager, pin: '1234');
        await auth.createUser(name: 'خالد عمر', role: AppRole.itSpecialist, pin: '5678');
        await auth.createUser(name: 'منى علي', role: AppRole.helpDesk, pin: '2468');
      });
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // Pointer over the background: nearby nodes reach toward it.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(entry.value.width * 0.3, entry.value.height * 0.78));
      await mouse.moveTo(Offset(entry.value.width * 0.32, entry.value.height * 0.8));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byType(TextField), findsNothing, reason: 'sign-in box is hidden until the computer is pressed');
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_login_computer.png'));

      // Press the computer: it boots and the sign-in box grows out of it.
      await tester.tap(find.byType(ComputerButton));
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(TextField), findsWidgets);
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_login.png'));

      // Wrong PIN: card shakes and shows the error.
      await tester.enterText(find.byType(TextField).last, '0000');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('الرمز'), findsWidgets);
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_login_error.png'));
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final entry in cases.entries) {
    testWidgets('screenshots english ${entry.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting();
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(() => I18n.lang = 'ar');

      final store = SqliteLocalStore.memory();
      store.setMeta(LanguageNotifier.metaKey, 'en');
      await tester.runAsync(() => _seed(store));
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.runAsync(
        () => c
            .read(sessionProvider.notifier)
            .signIn(LocalAuthService(store).users.firstWhere((u) => u['role'] == 'it_manager')['id'] as String, '1234'),
      );
      await tester.runAsync(() => c.read(strategyActionsProvider).syncAutoProgress());
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
      await tester.pumpAndSettle();
      final emp = store.all('employees').firstWhere((e) => e['emp_code'] == 'EMP-03')['id'];
      for (final p in ['/dashboard', '/devices', '/employees/$emp', '/tickets', '/procurement', '/sims', '/cards', '/settings']) {
        c.read(routerProvider).go(p);
        await tester.pumpAndSettle();
        final name = p == '/employees/$emp' ? 'profile' : p.substring(1);
        await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/en_${entry.key}_$name.png'));
      }
      await tester.runAsync(() => c.read(sessionProvider.notifier).signOut());
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.byType(ComputerButton));
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/en_${entry.key}_login.png'));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final entry in cases.entries) {
    testWidgets('screenshots smart import ${entry.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting();
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = SqliteLocalStore.memory();
      await tester.runAsync(() => _seed(store));
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.runAsync(
        () => c
            .read(sessionProvider.notifier)
            .signIn(LocalAuthService(store).users.firstWhere((u) => u['role'] == 'it_manager')['id'] as String, '1234'),
      );
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
      await tester.pumpAndSettle();
      c.read(routerProvider).go('/reports');
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_reports_smart.png'));
      // An ERP export with English columns, a title row, furniture and a total line.
      final bytes = Xlsx.write({
        'Assets': [
          ['Fixed assets report'],
          ['Asset Code', 'Asset Name', 'Category', 'Serial Number', 'Assigned To', 'State', 'Branch', 'Purchase Value'],
          ['FA-201', 'Dell Latitude 5440', 'Computer / Laptop', 'SN-201', 'EMP-01', 'In Use', 'HQ', '1200'],
          ['FA-202', 'Office chair', 'Furniture', 'CH-9', '', 'In Use', 'HQ', '90'],
          ['FA-203', 'HP LaserJet M404', 'Printers', 'PR-7', '', 'Available', 'Atlantis', '300'],
          ['FA-204', 'Toyota Hilux', 'Vehicles', 'VIN-1', '', 'Active', 'HQ', '30000'],
          ['Total', '', '', '', '', '', '', '31590'],
        ],
      });
      final sheets = c.read(dataIoProvider).analyzeAny('assets_export.xlsx', bytes);
      final ctx = tester.element(find.byType(ReportsPage));
      showAdaptiveForm(
        ctx,
        title: 'الاستيراد الذكي — assets_export.xlsx',
        builder: (_) => SmartImportView(file: 'assets_export.xlsx', sheets: sheets),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('ربط الأعمدة'));
      await tester.pumpAndSettle();
      await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_smart_import.png'));
    });
  }
}
