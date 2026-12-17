import 'package:flutter/material.dart' hide Text;

import '../config/app_config.dart';
import '../i18n/text.dart';

/// "تطوير: محمد الحسن عمر" — the developer's mark under the app.
class DeveloperMark extends StatelessWidget {
  const DeveloperMark({super.key, this.color = Colors.white54});
  final Color color;
  @override
  Widget build(BuildContext context) => Text(
    'تصميم وتطوير: ${AppConfig.developer}',
    textAlign: TextAlign.center,
    style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 0.2),
  );
}
