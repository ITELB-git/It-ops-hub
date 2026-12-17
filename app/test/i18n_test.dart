import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:it_ops_hub/app.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/i18n/i18n.dart';
import 'package:it_ops_hub/core/i18n/language.dart';
import 'package:it_ops_hub/core/routing/app_router.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';

import 'fixtures/sample_data.dart';

Future<void> _loadFonts() async {
  final cairo = FontLoader('Cairo');
  for (final w in ['400', '700', '800']) {
    cairo.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Cairo-$w.ttf').readAsBytesSync())));
  }
  await cairo.load();
}

final _arabic = RegExp(r'[\u0600-\u06FF]');

void main() {
  FlutterSecureStorage.setMockInitialValues({});
  tearDown(() => I18n.lang = 'ar');

  test('translation: exact, with values, composed, and Arabic left alone', () {
    I18n.lang = 'ar';
    expect(tr('الأجهزة'), 'الأجهزة');
    I18n.lang = 'en';
    expect(tr('الأجهزة'), 'Devices');
    expect(tr('متبقٍ 5 يوم'), '5 days left');
    expect(tr('تم استيراد 12 صف'), '12 rows imported');
    // A value that is itself Arabic is translated too.
    expect(tr('الحالة: فعّال'), isNot(contains('فعّال')));
    expect(tr('بالمخزن • 3'), 'In stock • 3');
    // Names and other data stay as written.
    expect(tr('أحمد محمد'), 'أحمد محمد');
    expect(tr('Dell 5440'), 'Dell 5440');
  });

  for (final size in [const Size(1440, 900), const Size(400, 860)]) {
    testWidgets('English: every screen opens without layout errors at ${size.width}px', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = SqliteLocalStore.memory();
      store.setMeta(LanguageNotifier.metaKey, 'en');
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
      expect(find.text('Dashboard'), findsWidgets);
      expect(Directionality.of(tester.element(find.text('Dashboard').first)), TextDirection.ltr);

      final untranslated = <String>{};
      void collect() {
        for (final e in find.byType(RichText).evaluate()) {
          final t = (e.widget as RichText).text.toPlainText();
          if (_arabic.hasMatch(t)) untranslated.add(t);
        }
      }

      final router = container.read(routerProvider);
      final emp = store.all('employees').first['id'];
      for (final path in [
        '/dashboard',
        '/devices',
        '/employees',
        '/employees/$emp',
        '/custody',
        '/sims',
        '/tickets',
        '/procurement',
        '/licenses',
        '/reports',
        '/audit',
        '/team',
        '/strategy',
        '/cards',
        '/staff-app',
        '/settings',
      ]) {
        router.go(path);
        await tester.pumpAndSettle();
        final ex = tester.takeException();
        expect(ex, isNull, reason: '$path: ${ex is FlutterError ? ex.toStringDeep() : ex}');
        collect();
      }

      // Switching back to Arabic restores right-to-left.
      container.read(languageProvider.notifier).set('ar');
      await tester.pumpAndSettle();
      expect(find.text('الإعدادات'), findsWidgets);
      if (Platform.environment['I18N_REPORT'] != null) {
        File('/tmp/i18n_untranslated_${size.width.toInt()}.txt').writeAsStringSync(untranslated.join('\n---\n'));
      }
    });
  }
}
