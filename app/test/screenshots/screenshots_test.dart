// Renders real screenshots of the main screens (desktop + phone).
// Run with:  flutter test test/screenshots --update-goldens --tags screenshots
@Tags(['screenshots'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:it_ops_hub/app.dart';
import 'package:it_ops_hub/core/config/org_settings.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/routing/app_router.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import '../fixtures/sample_data.dart';

Future<void> _loadFonts() async {
  final cairo = FontLoader('Cairo');
  for (final w in ['400', '700', '800']) {
    cairo.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Cairo-$w.ttf').readAsBytesSync())));
  }
  await cairo.load();
  final icons = FontLoader('MaterialIcons');
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  icons.addFont(Future.value(ByteData.sublistView(
      File('$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync())));
  await icons.load();
}

void main() {
  FlutterSecureStorage.setMockInitialValues({});

  final cases = {
    'desktop': const Size(1440, 900),
    'phone': const Size(412, 892),
  };
  for (final entry in cases.entries) {
    testWidgets('screenshots ${entry.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting('ar');
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = SqliteLocalStore.memory();
      await tester.runAsync(() async {
        loadSampleData(store);
        await LocalAuthService(store).createUser(name: 'مدير تقنية المعلومات', role: AppRole.itManager, pin: '1234');
      });
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.runAsync(() => c.read(sessionProvider.notifier)
          .signIn(LocalAuthService(store).users.single['id'] as String, '1234'));
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
      await tester.pumpAndSettle();

      final emp = store.all('employees').firstWhere((e) => e['code'] == 'EMP-03')['id'];
      for (final p in ['/dashboard', '/devices', '/employees', '/employees/$emp', '/tickets', '/licenses']) {
        c.read(routerProvider).go(p);
        await tester.pumpAndSettle();
        final name = p == '/employees/$emp' ? 'profile' : p.substring(1);
        await expectLater(find.byType(ItmsApp), matchesGoldenFile('out/${entry.key}_$name.png'));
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

      // First run: no users, no data, default settings.
      OrgSettings.reset();
      final store = SqliteLocalStore.memory();
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const ItmsApp()));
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
}
