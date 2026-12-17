import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

import 'fixtures/sample_data.dart';

/// Real fonts: the default test font draws every glyph as a wide box, which
/// reports overflows that do not happen with the app's Cairo font.
Future<void> _loadFonts() async {
  final cairo = FontLoader('Cairo');
  for (final w in ['400', '700', '800']) {
    cairo.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Cairo-$w.ttf').readAsBytesSync())));
  }
  await cairo.load();
}

void main() {
  FlutterSecureStorage.setMockInitialValues({});

  for (final size in [const Size(1440, 900), const Size(400, 860)]) {
    testWidgets('sign in and browse all screens at ${size.width}px', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting('ar');
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = SqliteLocalStore.memory();
      await tester.runAsync(() async {
        loadSampleData(store);
        await LocalAuthService(store).createUser(name: 'مدير', role: AppRole.itManager, pin: '1234');
      });
      final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      await tester.runAsync(() async {
        await container.read(sessionProvider.notifier).signIn(LocalAuthService(store).users.single['id'] as String, '1234');
      });

      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ItmsApp()));
      await tester.pumpAndSettle();
      expect(find.text('لوحة القيادة'), findsWidgets);

      final router = container.read(routerProvider);
      for (final path in [
        '/devices',
        '/employees',
        '/custody',
        '/sims',
        '/tickets',
        '/procurement',
        '/licenses',
        '/reports',
        '/audit',
        '/team',
        '/settings',
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        final ex = tester.takeException();
        expect(ex, isNull, reason: '$path: ${ex is FlutterError ? ex.toStringDeep() : ex}');
      }
      final emp = store.all('employees').first['id'];
      router.go('/employees/$emp');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('نموذج استلام'), findsOneWidget);
    });
  }
}
