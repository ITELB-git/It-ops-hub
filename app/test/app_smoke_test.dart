import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:it_ops_hub/app.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/routing/app_router.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/storage/seed.dart';

void main() {
  FlutterSecureStorage.setMockInitialValues({});

  for (final size in [const Size(1440, 900), const Size(400, 860)]) {
    testWidgets('sign in and browse all screens at ${size.width}px', (tester) async {
      await initializeDateFormatting('ar');
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = SqliteLocalStore.memory();
      await tester.runAsync(() async {
        await Seeder.seedIfEmpty(store);
        await LocalAuthService(store).createUser(name: 'مدير', role: AppRole.itManager, pin: '1234');
      });
      final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.runAsync(() async {
        await container.read(sessionProvider.notifier).signIn(LocalAuthService(store).users.single['id'] as String, '1234');
      });

      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ItOpsHubApp()));
      await tester.pumpAndSettle();
      expect(find.text('لوحة القيادة'), findsWidgets);

      final router = container.read(routerProvider);
      for (final path in ['/devices', '/employees', '/sims', '/tickets', '/licenses', '/audit', '/settings']) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: path);
      }
      final emp = store.all('employees').first['id'];
      router.go('/employees/$emp');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('نموذج استلام'), findsOneWidget);
    });
  }
}
