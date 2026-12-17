import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:signature/signature.dart';

import '../io/files.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'e_signature.dart';
import '../i18n/text.dart';

/// Holds what was signed in a [SignatureField].
class SignatureFieldController {
  SignatureFieldController({this.preferSaved = false}) : useSaved = preferSaved;
  final bool preferSaved;
  bool useSaved;
  final pad = SignatureController(penStrokeWidth: 2.5, penColor: AppColors.navy, exportBackgroundColor: Colors.white);

  bool get isEmpty => !useSaved && pad.isEmpty;

  /// The signature as placed now, or null when nothing was signed.
  Future<SignatureMark?> mark(WidgetRef ref, {required String signer, required SignerRole role}) async {
    if (useSaved) return ref.read(eSignaturesProvider).savedMark(role);
    if (pad.isEmpty) return null;
    final png = await pad.toPngBytes();
    return png == null ? null : SignatureMark(png: png, signer: signer, role: role, method: SignMethod.live);
  }

  void dispose() => pad.dispose();
}

/// Sign on the spot (finger, pen or mouse), or, for the signed-in IT member
/// signing as themselves, with their saved electronic signature.
class SignatureField extends ConsumerStatefulWidget {
  const SignatureField({super.key, required this.title, required this.controller, this.allowSaved = false, this.height = 150});
  final String title;
  final SignatureFieldController controller;
  final bool allowSaved;
  final double height;

  @override
  ConsumerState<SignatureField> createState() => _SignatureFieldState();
}

class _SignatureFieldState extends ConsumerState<SignatureField> {
  SignatureFieldController get c => widget.controller;

  @override
  Widget build(BuildContext context) {
    final saved = widget.allowSaved ? ref.watch(mySignatureProvider).value : null;
    if (widget.allowSaved && c.preferSaved && saved == null && c.useSaved && ref.watch(mySignatureProvider).hasValue) {
      c.useSaved = false; // nothing saved yet: sign live
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            if (widget.allowSaved)
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('وقّع الآن'), icon: Icon(Icons.draw_outlined, size: 18)),
                  ButtonSegment(value: true, label: Text('توقيعي المحفوظ'), icon: Icon(Icons.verified_outlined, size: 18)),
                ],
                selected: {c.useSaved},
                onSelectionChanged: (v) => setState(() => c.useSaved = v.first),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: widget.height,
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.muted),
            borderRadius: BorderRadius.circular(12),
            color: const Color(0xFFF8FAFC),
          ),
          clipBehavior: Clip.antiAlias,
          child: c.useSaved
              ? (saved == null
                    ? const Center(
                        child: Text(
                          'لا يوجد توقيع محفوظ. احفظه من الإعدادات ← توقيعي الإلكتروني، أو وقّع الآن.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.rose),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.all(8),
                        child: Image.memory(saved, fit: BoxFit.contain),
                      ))
              : Signature(controller: c.pad, height: widget.height, backgroundColor: const Color(0xFFF8FAFC)),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                c.useSaved ? 'سيُختم بتوقيعك المحفوظ مع اسمك ووقت التوقيع.' : 'وقّع داخل المربع بالإصبع أو القلم أو الماوس.',
                style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
            ),
            if (!c.useSaved) TextButton.icon(onPressed: c.pad.clear, icon: const Icon(Icons.refresh, size: 18), label: const Text('مسح')),
          ],
        ),
      ],
    );
  }
}

/// Settings card: the signed-in member's own electronic signature.
class MySignatureCard extends ConsumerWidget {
  const MySignatureCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(mySignatureProvider).value;
    final a = ref.read(eSignaturesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'يُستخدم توقيعك الإلكتروني عند توقيعك على النماذج (التصديق المالي، استلام وتسليم العهد) بدلاً من التوقيع في كل مرة. '
          'لا يستخدمه أحد غيرك، ويُسجَّل كل استخدام له مع الوقت والجهاز.',
          style: TextStyle(fontSize: 12.5, color: AppColors.muted),
        ),
        const SizedBox(height: 10),
        Container(
          height: 110,
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(12),
            color: const Color(0xFFF8FAFC),
          ),
          padding: const EdgeInsets.all(8),
          child: saved == null
              ? const Center(
                  child: Text('لم تحفظ توقيعاً بعد', style: TextStyle(color: AppColors.muted)),
                )
              : Image.memory(saved, fit: BoxFit.contain),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => showAdaptiveForm<void>(context, title: 'رسم توقيعي', builder: (_) => const _DrawMine()),
              icon: const Icon(Icons.draw_outlined),
              label: Text(saved == null ? 'رسم توقيعي' : 'إعادة رسم التوقيع'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final f = await pickBytes(const ['png', 'jpg', 'jpeg'], title: 'اختر صورة توقيعك');
                if (f == null || !context.mounted) return;
                final (name, bytes) = f;
                await runAction(
                  context,
                  () => a.saveMine(bytes, mime: name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg'),
                  success: 'حُفظ توقيعك الإلكتروني',
                );
              },
              icon: const Icon(Icons.upload_outlined),
              label: const Text('رفع صورة التوقيع'),
            ),
            if (saved != null)
              TextButton.icon(
                onPressed: () => runAction(context, a.deleteMine, success: 'حُذف التوقيع المحفوظ'),
                icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                label: const Text('حذف', style: TextStyle(color: AppColors.rose)),
              ),
          ],
        ),
      ],
    );
  }
}

class _DrawMine extends ConsumerStatefulWidget {
  const _DrawMine();
  @override
  ConsumerState<_DrawMine> createState() => _DrawMineState();
}

class _DrawMineState extends ConsumerState<_DrawMine> {
  final _c = SignatureFieldController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SignatureField(title: 'وقّع هنا كما توقّع على الورق', controller: _c, height: 200),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: () async {
          if (_c.pad.isEmpty) return showToast(context, 'وقّع داخل المربع أولاً');
          final png = await _c.pad.toPngBytes();
          if (png == null || !context.mounted) return;
          final ok = await runAction(context, () async {
            await ref.read(eSignaturesProvider).saveMine(png);
            return true;
          }, success: 'حُفظ توقيعك الإلكتروني');
          if (ok == true && context.mounted) Navigator.pop(context);
        },
        icon: const Icon(Icons.save_outlined),
        label: const Text('حفظ التوقيع'),
      ),
    ],
  );
}
