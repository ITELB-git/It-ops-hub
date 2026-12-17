import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../di.dart';
import 'text.dart';

/// Saved interface language ('ar' or 'en'), kept on this device.
class LanguageNotifier extends Notifier<String> {
  static const metaKey = 'cfg.lang';

  @override
  String build() {
    final saved = ref.read(storeProvider).meta(metaKey);
    I18n.lang = saved ?? I18n.lang;
    return I18n.lang;
  }

  void set(String lang) {
    I18n.lang = lang;
    ref.read(storeProvider).setMeta(metaKey, I18n.lang);
    state = I18n.lang;
  }

  void toggle() => set(state == 'en' ? 'ar' : 'en');
}

final languageProvider = NotifierProvider<LanguageNotifier, String>(LanguageNotifier.new);

/// Small "English / عربي" switch. [light] for dark backgrounds.
class LanguageToggle extends ConsumerWidget {
  const LanguageToggle({super.key, this.light = false, this.compact = false});
  final bool light;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final en = ref.watch(languageProvider) == 'en';
    // The label names the other language, written in that language.
    final label = en ? 'العربية' : 'English';
    final color = light ? Colors.white : null;
    if (compact) {
      return IconButton(
        tooltip: label,
        onPressed: () => ref.read(languageProvider.notifier).toggle(),
        icon: Icon(Icons.translate_rounded, color: light ? const Color(0xB3FFFFFF) : null, size: 20),
      );
    }
    return TextButton.icon(
      onPressed: () => ref.read(languageProvider.notifier).toggle(),
      icon: Icon(Icons.translate_rounded, size: 18, color: color),
      label: Text(
        label,
        style: TextStyle(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Settings card: choose the interface language.
class LanguageSetting extends ConsumerWidget {
  const LanguageSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(languageProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'ar', label: Text('العربية'), icon: Icon(Icons.translate_rounded)),
            ButtonSegment(value: 'en', label: Text('English'), icon: Icon(Icons.language_rounded)),
          ],
          selected: {lang},
          onSelectionChanged: (s) => ref.read(languageProvider.notifier).set(s.first),
        ),
        const SizedBox(height: 8),
        const Text(
          'تتغير لغة الواجهة على هذا الجهاز فقط. النماذج المطبوعة للشركة (التصديق المالي) تبقى بالعربية.',
          style: TextStyle(fontSize: 12, color: Colors.black54),
        ),
      ],
    );
  }
}
