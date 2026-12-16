// Records frames of the interactive sign-in screen (for a demo GIF).
// Run: flutter test test/screenshots/record_login_frames_test.dart --tags screenshots
@Tags(['screenshots'])
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:it_ops_hub/app.dart';
import 'package:it_ops_hub/core/config/org_settings.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/features/auth/login_backdrop.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';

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

void main() {
  FlutterSecureStorage.setMockInitialValues({});
  final sizes = {'desktop': const Size(1200, 750), 'phone': const Size(390, 780)};
  for (final e in sizes.entries) {
    testWidgets('record login ${e.key}', (tester) async {
      await tester.runAsync(_loadFonts);
      await initializeDateFormatting('ar');
      tester.view.physicalSize = e.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      OrgSettings.reset();
      final store = SqliteLocalStore.memory();
      OrgData.attach(store);
      await tester.runAsync(() async {
        final auth = LocalAuthService(store);
        await auth.createUser(name: 'سارة أحمد', role: AppRole.itManager, pin: '1234');
        await auth.createUser(name: 'خالد عمر', role: AppRole.itSpecialist, pin: '5678');
      });
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: UncontrolledProviderScope(container: c, child: const ItmsApp()),
        ),
      );

      final dir = Directory('build/login_frames/${e.key}')..createSync(recursive: true);
      var n = 0;
      Future<void> frame() async {
        await tester.pump(const Duration(milliseconds: 70));
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final img = await boundary.toImage(pixelRatio: e.key == 'desktop' ? 0.6 : 0.8);
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          File('${dir.path}/f${(n++).toString().padLeft(4, '0')}.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      }

      final w = e.value.width, h = e.value.height;
      // 1. Entrance.
      for (var i = 0; i < 18; i++) {
        await frame();
      }
      // 2. Pointer sweeps across: nodes reach for it, card tilts, hero shifts.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(w * 0.9, h * 0.15));
      for (var i = 0; i <= 26; i++) {
        final a = i / 26 * math.pi;
        await mouse.moveTo(Offset(w * (0.5 + 0.42 * math.cos(a)), h * (0.5 - 0.38 * math.sin(a) + 0.3 * i / 26)));
        await frame();
      }
      // 3. Click on the background: ripple pushes nodes away.
      final p = Offset(w * 0.12, h * 0.85);
      await mouse.moveTo(p);
      await tester.sendEventToBinding(PointerDownEvent(position: p, kind: PointerDeviceKind.mouse));
      await tester.sendEventToBinding(PointerUpEvent(position: p, kind: PointerDeviceKind.mouse));
      for (var i = 0; i < 14; i++) {
        await frame();
      }
      // 3b. Hover the computer, then press it: it boots and the sign-in box appears.
      final pc = tester.getCenter(find.byType(ComputerButton));
      for (var i = 1; i <= 6; i++) {
        await mouse.moveTo(Offset.lerp(p, pc, i / 6)!);
        await frame();
      }
      await tester.sendEventToBinding(PointerDownEvent(position: pc, kind: PointerDeviceKind.mouse));
      await frame();
      await tester.sendEventToBinding(PointerUpEvent(position: pc, kind: PointerDeviceKind.mouse));
      for (var i = 0; i < 22; i++) {
        await frame();
      }
      // 4. Typing the PIN: every key sends a pulse.
      final field = find.byType(TextField).last;
      for (final t in ['0', '00', '000', '0000']) {
        await tester.enterText(field, t);
        for (var i = 0; i < 3; i++) {
          await frame();
        }
      }
      // 5. Wrong PIN: red pulse + shake.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      for (var i = 0; i < 18; i++) {
        await frame();
      }
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
    });
  }
}
