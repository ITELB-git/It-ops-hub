import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/io/files.dart';
import '../../core/io/stored_files.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

/// A stored image (signature or form scan), or a note for PDFs.
class StoredImage extends ConsumerWidget {
  const StoredImage(this.fileKey, {super.key, this.mime, this.height = 120});
  final String fileKey;
  final String? mime;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (mime == 'application/pdf') {
      return SizedBox(
        height: 60,
        child: Center(
          child: TextButton.icon(
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('ملف PDF — حفظه لعرضه'),
            onPressed: () async {
              final b = await ref.read(storedFilesProvider).get(fileKey);
              if (b != null) await saveBytes(fileKey.split('/').last, b, mime: 'application/pdf');
            },
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: ref
          .watch(storedFileProvider(fileKey))
          .when(
            data: (b) => b == null
                ? const Center(
                    child: Text('الملف غير متاح على هذا الجهاز', style: TextStyle(color: AppColors.muted)),
                  )
                : InteractiveViewer(maxScale: 5, child: Image.memory(b, fit: BoxFit.contain)),
            loading: () => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            error: (e, _) => Center(
              child: Text('تعذر تحميل الملف: $e', style: const TextStyle(color: AppColors.rose)),
            ),
          ),
    );
  }
}

/// Settings → reference signatures that employee request forms are compared with.
Future<void> showRequestSigners(BuildContext context) =>
    showAdaptiveForm(context, title: 'التوقيعات المعتمدة لطلبات الموظفين', builder: (_) => const _Signers());

class _Signers extends ConsumerWidget {
  const _Signers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(requestSignersProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'طلبات الموظفين تصل على ورقة موقعة من مدير الموارد البشرية (أو من تحدده الجهة). '
          'احفظ هنا صورة التوقيع المعتمد؛ عند رفع ورقة أي طلب تظهر بجانبها للمطابقة، '
          'وبعد المطابقة يصبح الطلب "موثقاً".',
          style: TextStyle(color: AppColors.muted, height: 1.6),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty) const EmptyState('لا توجد توقيعات معتمدة بعد'),
        for (final s in list)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                        if (s.title.isNotEmpty) Text(s.title, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  if (s.signatureKey != null)
                    Container(
                      width: 180,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: StoredImage(s.signatureKey!, height: 70),
                    ),
                  IconButton(
                    tooltip: tr('تعديل'),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => showAdaptiveForm(
                      context,
                      title: 'تعديل التوقيع',
                      builder: (_) => _SignerForm(existing: s),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('حذف'),
                    icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                    onPressed: () =>
                        runAction(context, () => ref.read(procurementActionsProvider).removeSigner(s), success: 'تم حذف التوقيع'),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.draw_outlined),
          label: const Text('إضافة توقيع معتمد'),
          onPressed: () => showAdaptiveForm(context, title: 'توقيع معتمد جديد', builder: (_) => const _SignerForm()),
        ),
      ],
    );
  }
}

class _SignerForm extends ConsumerStatefulWidget {
  const _SignerForm({this.existing});
  final RequestSigner? existing;
  @override
  ConsumerState<_SignerForm> createState() => _SignerFormState();
}

class _SignerFormState extends ConsumerState<_SignerForm> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _title = TextEditingController(text: widget.existing?.title ?? 'مدير الموارد البشرية');
  String? _file;
  Uint8List? _bytes;

  @override
  Widget build(BuildContext context) {
    final key = widget.existing?.signatureKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: InputDecoration(labelText: tr('اسم صاحب التوقيع')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('الصفة')),
        ),
        const SizedBox(height: 12),
        Container(
          height: 110,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: _bytes != null
              ? Image.memory(_bytes!, fit: BoxFit.contain)
              : (key != null
                    ? StoredImage(key, height: 110)
                    : const Center(
                        child: Text('لم تُرفع صورة التوقيع', style: TextStyle(color: AppColors.muted)),
                      )),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.upload_file),
          label: Text(_file ?? 'رفع صورة التوقيع (PNG / JPG)'),
          onPressed: () async {
            final f = await pickBytes(const ['png', 'jpg', 'jpeg'], title: 'اختر صورة التوقيع');
            if (f == null) return;
            setState(() {
              _file = f.$1;
              _bytes = f.$2;
            });
          },
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () async {
            final s = RequestSigner(
              id: widget.existing?.id ?? newId(),
              name: _name.text.trim(),
              title: _title.text.trim(),
              signatureKey: widget.existing?.signatureKey,
              sha256: widget.existing?.sha256,
            );
            final ok = await runAction(context, () async {
              await ref.read(procurementActionsProvider).saveSigner(s, fileName: _file, bytes: _bytes);
              return true;
            }, success: 'تم حفظ التوقيع المعتمد');
            if (ok == true && context.mounted) Navigator.pop(context);
          },
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}
