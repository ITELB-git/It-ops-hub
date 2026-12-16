// Renders assets/icon/app_icon.png from the AppLogo widget.
// flutter test tool/render_icon_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/layout/app_logo.dart';
import 'package:it_ops_hub/core/theme/app_theme.dart';

void main() {
  testWidgets('app icon', (tester) async {
    await tester.runAsync(() async {
      final f = FontLoader('Cairo')
        ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/Cairo-800.ttf').readAsBytesSync())));
      await f.load();
    });
    tester.view.physicalSize = const Size(1024, 1024);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: AppColors.navy,
        child: Padding(padding: EdgeInsets.all(150), child: AppLogo(size: 724)),
      ),
    ));
    await expectLater(find.byType(ColoredBox), matchesGoldenFile('../assets/icon/app_icon.png'));
  });
}
