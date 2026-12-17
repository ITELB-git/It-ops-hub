import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' as intl;
import 'package:printing/printing.dart';

import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/signing/e_signature.dart';
import '../../core/signing/signature_field.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/custody.dart';
import '../employees/domain.dart';
import 'application.dart';
import '../../core/i18n/text.dart';

enum _Filter { open, toUpload, toRead, toVerify, toApprove, approved, rejected, all }

extension on _Filter {
  String get label => switch (this) {
    _Filter.open => 'قيد الإجراء',
    _Filter.toUpload => 'بانتظار رفع الموقّع',
    _Filter.toRead => 'بانتظار القراءة',
    _Filter.toVerify => 'بانتظار التحقق',
    _Filter.toApprove => 'بانتظار الاعتماد',
    _Filter.approved => 'معتمدة',
    _Filter.rejected => 'مرفوضة',
    _Filter.all => 'الكل',
  };

  bool test(ClearanceDoc d) => switch (this) {
    _Filter.open => d.isOpen,
    _Filter.toUpload => d.status == ClearanceStatus.printed || d.status == ClearanceStatus.draft,
    _Filter.toRead => d.status == ClearanceStatus.uploaded,
    _Filter.toVerify => d.status == ClearanceStatus.extracted,
    _Filter.toApprove => d.status == ClearanceStatus.verified,
    _Filter.approved => d.status == ClearanceStatus.approved,
    _Filter.rejected => d.status == ClearanceStatus.rejected,
    _Filter.all => true,
  };
}

final _filterProvider = NotifierProvider<_FilterState, _Filter>(_FilterState.new);

class _FilterState extends Notifier<_Filter> {
  @override
  _Filter build() => _Filter.open;
  void set(_Filter f) => state = f;
}

/// Signed custody forms: upload the signed copy, read it, verify it against
/// what was printed, then approve it into the employee file.
class CustodyDocsPage extends ConsumerWidget {
  const CustodyDocsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docs = [...(ref.watch(clearanceDocsProvider).value ?? const <ClearanceDoc>[])]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final employees = {for (final e in ref.watch(employeesProvider).value ?? const <Employee>[]) e.id: e};
    final filter = ref.watch(_filterProvider);
    final shown = docs.where(filter.test).toList();
    final u = ref.watch(sessionProvider);
    final canWrite = u?.canCode('custody.write') ?? false;
    int count(_Filter f) => docs.where(f.test).length;
    final monthStart = DateTime(DateTime.now().year, DateTime.now().month);
    final approvedMonth = docs
        .where((d) => d.status == ClearanceStatus.approved && (d.approvedAt ?? d.createdAt).isAfter(monthStart))
        .length;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'نماذج العهد الموقّعة',
          subtitle: 'ارفع النسخة الموقّعة صورةً أو PDF، تُقرأ بياناتها وتُطابق مع المطبوع، ثم تُعتمد في ملف الموظف',
          actions: [
            FilledButton.icon(
              onPressed: canWrite
                  ? () => _startUpload(context, ref)
                  : () => showToast(context, 'لا تملك صلاحية رفع نماذج العهد', error: true),
              icon: const Icon(Icons.upload_file),
              label: const Text('رفع نموذج موقّع'),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 1000 ? 5 : (c.maxWidth > 640 ? 3 : 2);
            final w = (c.maxWidth - 12 * (cols - 1)) / cols;
            Widget k(_Filter f, String label, IconData icon, Color color, {int? value}) => SizedBox(
              width: w,
              child: KpiCard(
                label: label,
                value: '${value ?? count(f)}',
                icon: icon,
                color: color,
                onTap: () => ref.read(_filterProvider.notifier).set(f),
              ),
            );
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                k(_Filter.toUpload, 'بانتظار التوقيع', Icons.print_outlined, AppColors.amber),
                k(_Filter.toRead, 'بانتظار القراءة', Icons.document_scanner_outlined, AppColors.sky),
                k(_Filter.toVerify, 'بانتظار التحقق', Icons.fact_check_outlined, AppColors.violet),
                k(_Filter.toApprove, 'بانتظار الاعتماد', Icons.verified_outlined, AppColors.navy),
                k(_Filter.approved, 'معتمدة هذا الشهر', Icons.task_alt, AppColors.emerald, value: approvedMonth),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'النماذج',
          icon: Icons.assignment_outlined,
          trailing: Text(
            '${shown.length}',
            style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in _Filter.values)
                    ChoiceChip(
                      label: Text('${f.label} (${count(f)})'),
                      selected: filter == f,
                      onSelected: (_) => ref.read(_filterProvider.notifier).set(f),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (shown.isEmpty)
                const EmptyState('لا توجد نماذج في هذا التصنيف')
              else
                for (final d in shown) _DocRow(doc: d, employee: employees[d.employeeId]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _HowItWorks(),
      ],
    );
  }

  Future<void> _startUpload(BuildContext context, WidgetRef ref) async {
    final r = await showAdaptiveForm<(Employee, ClearanceKind)>(
      context,
      title: 'رفع نموذج عهدة موقّع',
      builder: (_) => const _NewUploadForm(),
    );
    if (r == null || !context.mounted) return;
    await uploadAndReview(context, ref, employee: r.$1, kind: r.$2);
  }
}

/// Picks the signed file, uploads it, tries the automatic reading, then opens the review.
Future<void> uploadAndReview(
  BuildContext context,
  WidgetRef ref, {
  ClearanceDoc? doc,
  Employee? employee,
  ClearanceKind kind = ClearanceKind.handover,
}) async {
  final f = await pickBytes(const ['jpg', 'jpeg', 'png', 'pdf'], title: 'اختر صورة أو PDF للنموذج الموقّع');
  if (f == null || !context.mounted) return;
  final actions = ref.read(custodyDocActionsProvider);
  final d = await runAction(
    context,
    () => actions.uploadSigned(doc: doc, employee: employee, kind: kind, fileName: f.$1, bytes: f.$2),
    success: 'تم رفع النموذج وحفظ بصمته الرقمية',
  );
  if (d == null || !context.mounted) return;
  final read = await runAction(context, () => actions.extract(d));
  if (!context.mounted) return;
  if (read == false) showToast(context, 'القراءة التلقائية غير مفعّلة على الخادم، أدخل البيانات من النموذج يدوياً');
  showCustodyReview(context, d.id);
}

class _DocRow extends ConsumerWidget {
  const _DocRow({required this.doc, required this.employee});
  final ClearanceDoc doc;
  final Employee? employee;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fmt = intl.DateFormat('yyyy/MM/dd');
    final diffs = doc.extracted == null ? const <CustodyMismatch>[] : compareCustody(doc.expected, doc.extracted);
    final blocking = diffs.where((m) => m.blocking).length;
    final step = ClearanceStatus.values.indexOf(doc.status);
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final pills = <Widget>[
      if (blocking > 0 && doc.isOpen)
        Tooltip(
          message: tr('فروقات تمنع الاعتماد'),
          child: Pill('$blocking فروقات', color: AppColors.rose, icon: Icons.error_outline),
        ),
      Pill(doc.status.label, color: doc.status.color),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: doc.status.color),
            Expanded(
              child: InkWell(
                onTap: () => showCustodyReview(context, doc.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(gradient: AppColors.tile(doc.status.color), borderRadius: BorderRadius.circular(12)),
                        child: Icon(
                          doc.signedFileMime == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.assignment_outlined,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  employee?.name ?? 'موظف غير معروف',
                                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                                ),
                                Pill(doc.kind.label, color: AppColors.muted),
                                if (doc.number != null) Text(doc.number!, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (var i = 1; i <= 5; i++)
                                  Container(
                                    width: 28,
                                    height: 5,
                                    margin: const EdgeInsetsDirectional.only(end: 4),
                                    decoration: BoxDecoration(
                                      color: doc.status == ClearanceStatus.rejected
                                          ? AppColors.rose.withValues(alpha: 0.4)
                                          : (step >= i ? doc.status.color : AppColors.border),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                const SizedBox(width: 6),
                                Text(fmt.format(doc.createdAt), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                              ],
                            ),
                            if (narrow) ...[const SizedBox(height: 6), Wrap(spacing: 6, runSpacing: 6, children: pills)],
                          ],
                        ),
                      ),
                      if (!narrow) ...[
                        for (final p in pills) Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: p),
                        const SizedBox(width: 4),
                      ],
                      const Icon(Icons.chevron_right, color: AppColors.muted),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NewUploadForm extends ConsumerStatefulWidget {
  const _NewUploadForm();
  @override
  ConsumerState<_NewUploadForm> createState() => _NewUploadFormState();
}

class _NewUploadFormState extends ConsumerState<_NewUploadForm> {
  Employee? _e;
  ClearanceKind _kind = ClearanceKind.handover;
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(employeesProvider).value ?? const <Employee>[];
    final list = all.where((e) => _q.isEmpty || e.matches(_q)).take(30).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'للنماذج التي طُبعت من البرنامج افتحها من القائمة واضغط "رفع الموقّع". هنا ترفع نموذجاً لموظف مباشرة.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        SegmentedButton<ClearanceKind>(
          segments: [for (final k in ClearanceKind.values) ButtonSegment(value: k, label: Text(k.label))],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() => _kind = s.first),
        ),
        const SizedBox(height: 12),
        SearchField(hint: 'ابحث عن الموظف بالاسم أو الرقم', onChanged: (v) => setState(() => _q = v)),
        const SizedBox(height: 8),
        SizedBox(
          height: 260,
          child: list.isEmpty
              ? const EmptyState('لا يوجد موظفون')
              : ListView(
                  children: [
                    for (final e in list)
                      RadioListTile<String>(
                        value: e.id,
                        // ignore: deprecated_member_use
                        groupValue: _e?.id,
                        // ignore: deprecated_member_use
                        onChanged: (_) => setState(() => _e = e),
                        title: Text(e.name),
                        subtitle: Text([e.code, e.department].where((x) => x != null && x.isNotEmpty).join(' · ')),
                        dense: true,
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _e == null ? null : () => Navigator.pop(context, (_e!, _kind)),
          icon: const Icon(Icons.attach_file),
          label: const Text('اختيار الملف الموقّع'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- review

void showCustodyReview(BuildContext context, String docId) {
  if (isWide(context)) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1180, maxHeight: 820), child: _Review(docId)),
      ),
    );
  } else {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => FractionallySizedBox(heightFactor: 0.95, child: _Review(docId)),
    );
  }
}

class _Review extends ConsumerStatefulWidget {
  const _Review(this.docId);
  final String docId;
  @override
  ConsumerState<_Review> createState() => _ReviewState();
}

class _ReviewState extends ConsumerState<_Review> {
  Future<Uint8List?>? _file;
  String? _fileKey;
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final docs = ref.watch(clearanceDocsProvider).value ?? const <ClearanceDoc>[];
    final doc = docs.where((d) => d.id == widget.docId).firstOrNull;
    if (doc == null) return const Padding(padding: EdgeInsets.all(40), child: EmptyState('النموذج غير موجود'));
    final e = ref.watch(employeesRepo).byId(doc.employeeId);
    if (doc.signedFileKey != _fileKey) {
      _fileKey = doc.signedFileKey;
      _file = ref.read(custodyDocActionsProvider).signedFile(doc);
    }
    final u = ref.watch(sessionProvider);
    final diffs = compareCustody(doc.expected, doc.extracted);
    final wide = isWide(context);

    final header = Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      decoration: const BoxDecoration(
        gradient: AppColors.darkGradient,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Row(
        children: [
          const Icon(Icons.assignment_turned_in_outlined, color: AppColors.cyan),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${doc.kind.label} — ${e?.name ?? ''}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17),
                ),
                Text(
                  [
                    doc.number ?? 'بدون رقم بعد',
                    if (doc.signedFileSha256 != null) 'SHA-256 ${doc.signedFileSha256!.substring(0, 16)}…',
                  ].join('   ·   '),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          Pill(doc.status.label, color: doc.status.color),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, color: Colors.white),
          ),
        ],
      ),
    );

    final preview = _Preview(
      doc: doc,
      file: _file,
      onUpload: doc.isOpen && (u?.canCode('custody.write') ?? false) ? () => uploadAndReview(context, ref, doc: doc) : null,
      onSign: doc.isOpen && e != null && (u?.canCode('custody.write') ?? false)
          ? () => showAdaptiveForm<void>(
              context,
              title: 'توقيع ${doc.kind.label} — ${e.name}',
              builder: (_) => _SignNow(doc: doc, employee: e),
            )
          : null,
    );
    final right = _editing
        ? _ReadingForm(doc: doc, onDone: () => setState(() => _editing = false))
        : _Comparison(doc: doc, diffs: diffs, onEdit: doc.isOpen && doc.hasSignedFile ? () => setState(() => _editing = true) : null);

    return Column(
      children: [
        header,
        _Stepper(doc.status),
        Expanded(
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 440, child: preview),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: right),
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    SizedBox(height: 320, child: preview),
                    const SizedBox(height: 12),
                    right,
                  ],
                ),
        ),
        const Divider(height: 1),
        if (!_editing) _ActionsBar(doc: doc, diffs: diffs),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper(this.status);
  final ClearanceStatus status;

  @override
  Widget build(BuildContext context) {
    const steps = [
      (ClearanceStatus.printed, 'طباعة', Icons.print_outlined),
      (ClearanceStatus.uploaded, 'رفع الموقّع', Icons.upload_file),
      (ClearanceStatus.extracted, 'قراءة', Icons.document_scanner_outlined),
      (ClearanceStatus.verified, 'تحقق', Icons.fact_check_outlined),
      (ClearanceStatus.approved, 'اعتماد', Icons.verified),
    ];
    final at = ClearanceStatus.values.indexOf(status);
    final rejected = status == ClearanceStatus.rejected;
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0)
              Expanded(
                child: Container(
                  height: 2,
                  color: !rejected && at >= ClearanceStatus.values.indexOf(steps[i].$1) ? AppColors.sky : AppColors.border,
                ),
              ),
            Builder(
              builder: (_) {
                final done = !rejected && at >= ClearanceStatus.values.indexOf(steps[i].$1);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: done ? AppColors.sky : Colors.white,
                      child: Icon(steps[i].$3, size: 16, color: done ? Colors.white : AppColors.muted),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      steps[i].$2,
                      style: TextStyle(fontSize: 11, color: done ? AppColors.navy : AppColors.muted, fontWeight: FontWeight.w700),
                    ),
                  ],
                );
              },
            ),
          ],
          if (rejected) ...[const SizedBox(width: 12), const Pill('مرفوض', color: AppColors.rose, icon: Icons.block)],
        ],
      ),
    );
  }
}

/// The employee signs a printed form on the screen instead of on paper.
class _SignNow extends ConsumerStatefulWidget {
  const _SignNow({required this.doc, required this.employee});
  final ClearanceDoc doc;
  final Employee employee;
  @override
  ConsumerState<_SignNow> createState() => _SignNowState();
}

class _SignNowState extends ConsumerState<_SignNow> {
  final _employee = SignatureFieldController();
  final _it = SignatureFieldController(preferSaved: true);

  @override
  void dispose() {
    _employee.dispose();
    _it.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SignatureField(title: 'توقيع ${widget.employee.name}', controller: _employee),
      const SizedBox(height: 8),
      SignatureField(title: 'توقيع موظف تقنية المعلومات', controller: _it, allowSaved: true, height: 110),
      const SizedBox(height: 12),
      FilledButton.icon(
        icon: const Icon(Icons.verified_outlined),
        label: const Text('حفظ النموذج موقّعاً'),
        onPressed: () async {
          final me = ref.read(sessionProvider);
          final ok = await runAction(context, () async {
            final emp = await _employee.mark(ref, signer: widget.employee.name, role: SignerRole.employee);
            if (emp == null) throw StateError('يجب أن يوقّع الموظف داخل المربع');
            final it = await _it.mark(ref, signer: me?.name ?? '', role: SignerRole.itStaff);
            await ref.read(custodyDocActionsProvider).signOnScreen(doc: widget.doc, e: widget.employee, employee: emp, it: it);
            return true;
          }, success: 'حُفظ النموذج موقّعاً على الشاشة. راجعه ثم اعتمده');
          if (ok == true && context.mounted) Navigator.pop(context);
        },
      ),
    ],
  );
}

class _Preview extends StatelessWidget {
  const _Preview({required this.doc, required this.file, this.onUpload, this.onSign});
  final ClearanceDoc doc;
  final Future<Uint8List?>? file;
  final VoidCallback? onUpload;
  final VoidCallback? onSign;

  @override
  Widget build(BuildContext context) {
    if (!doc.hasSignedFile) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_upload_outlined, size: 56, color: AppColors.muted),
            const SizedBox(height: 8),
            const Text('لم تُرفع النسخة الموقّعة بعد', style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (onSign != null)
                  FilledButton.icon(onPressed: onSign, icon: const Icon(Icons.draw_outlined), label: const Text('توقيع على الشاشة الآن')),
                if (onUpload != null)
                  OutlinedButton.icon(onPressed: onUpload, icon: const Icon(Icons.upload_file), label: const Text('رفع الموقّع ورقياً')),
              ],
            ),
          ],
        ),
      );
    }
    return Container(
      color: const Color(0xFFE9EEF5),
      child: FutureBuilder<Uint8List?>(
        future: file,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final bytes = s.data;
          if (bytes == null) {
            return const Center(
              child: Text('تعذر تحميل الملف', style: TextStyle(color: AppColors.muted)),
            );
          }
          final isPdf = doc.signedFileMime == 'application/pdf';
          return Stack(
            children: [
              Positioned.fill(
                child: isPdf
                    ? PdfPreview(
                        build: (_) async => bytes,
                        useActions: false,
                        canChangeOrientation: false,
                        canChangePageFormat: false,
                        canDebug: false,
                        scrollViewDecoration: const BoxDecoration(color: Color(0xFFE9EEF5)),
                      )
                    : InteractiveViewer(
                        maxScale: 6,
                        child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
                      ),
              ),
              PositionedDirectional(
                bottom: 10,
                start: 10,
                child: Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => saveBytes(
                        '${doc.number ?? doc.id.substring(0, 8)}.${isPdf ? 'pdf' : 'jpg'}',
                        bytes,
                        mime: doc.signedFileMime ?? 'application/octet-stream',
                      ),
                      icon: const Icon(Icons.download, size: 18),
                      label: const Text('حفظ نسخة'),
                    ),
                    if (onUpload != null) ...[
                      const SizedBox(width: 8),
                      FilledButton.tonalIcon(
                        onPressed: onUpload,
                        icon: const Icon(Icons.swap_horiz, size: 18),
                        label: const Text('استبدال'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.doc, required this.diffs, this.onEdit});
  final ClearanceDoc doc;
  final List<CustodyMismatch> diffs;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final exp = doc.expected;
    final found = doc.extracted;
    final assets = [for (final a in (exp['assets'] as List?) ?? const []) Map<String, dynamic>.from(a as Map)];
    final sims = [for (final a in (exp['sims'] as List?) ?? const []) Map<String, dynamic>.from(a as Map)];
    final conf = (doc.confidence?['overall'] as num?)?.toDouble();
    final low = [for (final x in (doc.confidence?['low'] as List?) ?? const []) '$x'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            const Text(
              'المطابقة مع المطبوع',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 16),
            ),
            Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (doc.extractionProvider != null)
                  Pill(
                    doc.extractionProvider == 'manual' ? 'قراءة يدوية' : 'قراءة آلية',
                    color: AppColors.violet,
                    icon: Icons.auto_awesome,
                  ),
                if (conf != null)
                  Pill('الثقة ${(conf * (conf <= 1 ? 100 : 1)).round()}%', color: conf >= 0.8 ? AppColors.emerald : AppColors.amber),
                if (onEdit != null)
                  TextButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_note),
                    label: Text(found == null ? 'إدخال يدوي' : 'تصحيح القراءة'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (found == null)
          _Note(
            Icons.hourglass_empty,
            doc.hasSignedFile ? 'لم تُقرأ بيانات النموذج بعد. اضغط "قراءة آلية" أو أدخلها يدوياً.' : 'ارفع النسخة الموقّعة أولاً.',
            AppColors.amber,
          )
        else if (diffs.isEmpty)
          const _Note(Icons.verified_outlined, 'النموذج الموقّع مطابق تماماً لما طُبع من البرنامج.', AppColors.emerald)
        else
          for (final m in diffs)
            _Note(
              m.blocking ? Icons.error_outline : Icons.info_outline,
              '${m.label}: المطبوع «${m.expected}» — الموقّع «${m.found}»',
              m.blocking ? AppColors.rose : AppColors.amber,
            ),
        if (low.isNotEmpty) _Note(Icons.visibility_outlined, 'حقول غير واضحة في الصورة، راجعها بعينك: ${low.join('، ')}', AppColors.sky),
        const SizedBox(height: 14),
        Panel(
          title: 'ما طُبع على النموذج',
          icon: Icons.print_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (assets.isEmpty && sims.isEmpty)
                const Text('لا توجد أجهزة أو شرائح في هذا النموذج', style: TextStyle(color: AppColors.muted)),
              for (final a in assets)
                _Line(
                  Icons.devices_other,
                  [a['category'], a['model']].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
                  'S/N ${a['serial'] ?? '—'}   ${a['tag'] ?? ''}',
                  ok: _seen(found, a),
                ),
              for (final s in sims)
                _Line(
                  Icons.sim_card_outlined,
                  '${s['provider'] ?? ''} ${s['number'] ?? ''}',
                  s['iccid'] == null ? '' : 'ICCID ${s['iccid']}',
                ),
            ],
          ),
        ),
        if (found != null) ...[
          const SizedBox(height: 12),
          Panel(
            title: 'ما قُرئ من النسخة الموقّعة',
            icon: Icons.document_scanner_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Line(
                  Icons.person_outline,
                  '${(found['employee'] as Map?)?['name'] ?? '—'}',
                  '${(found['employee'] as Map?)?['code'] ?? ''}',
                ),
                _Line(
                  Icons.draw_outlined,
                  found['signature_present'] == true ? 'التوقيع موجود' : 'التوقيع غير ظاهر',
                  [found['signer_name'], found['signed_date']].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
                  ok: found['signature_present'] == true,
                ),
                for (final a in (found['assets'] as List?) ?? const [])
                  _Line(
                    Icons.devices_other,
                    [(a as Map)['category'], a['model']].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
                    'S/N ${a['serial'] ?? '—'}${a['returned'] == true ? '   · مُرجع' : ''}',
                  ),
                if ('${found['missing_items_notes'] ?? ''}'.isNotEmpty)
                  _Line(Icons.report_gmailerrorred, 'نواقص مكتوبة', '${found['missing_items_notes']}'),
                if ('${found['handwritten_notes'] ?? ''}'.isNotEmpty)
                  _Line(Icons.edit_outlined, 'ملاحظات بخط اليد', '${found['handwritten_notes']}'),
              ],
            ),
          ),
        ],
        if (doc.rejectionReason != null) ...[
          const SizedBox(height: 12),
          _Note(Icons.block, 'سبب الرفض: ${doc.rejectionReason}', AppColors.rose),
        ],
      ],
    );
  }

  static bool? _seen(Map<String, dynamic>? found, Map<String, dynamic> a) {
    if (found == null) return null;
    final s = '${a['serial'] ?? ''}'.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
    return ((found['assets'] as List?) ?? const []).any(
      (x) => '${(x as Map)['serial'] ?? ''}'.toUpperCase().replaceAll(RegExp(r'[\s\-]'), '') == s,
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.icon, this.text, this.color);
  final IconData icon;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.25)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.ink)),
        ),
      ],
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.title, this.sub, {this.ok});
  final IconData icon;
  final String title;
  final String sub;
  final bool? ok;
  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, color: AppColors.sky),
    title: Text(title.isEmpty ? '—' : title, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: sub.isEmpty ? null : Text(sub),
    trailing: ok == null ? null : Icon(ok! ? Icons.check_circle : Icons.cancel, color: ok! ? AppColors.emerald : AppColors.rose, size: 20),
  );
}

class _ActionsBar extends ConsumerWidget {
  const _ActionsBar({required this.doc, required this.diffs});
  final ClearanceDoc doc;
  final List<CustodyMismatch> diffs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(sessionProvider);
    final a = ref.read(custodyDocActionsProvider);
    final blocking = diffs.any((m) => m.blocking);
    final canVerify = u?.canCode('custody.verify') ?? false;
    final canApprove = u?.canCode('custody.approve') ?? false;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              context.go('/employees/${doc.employeeId}');
            },
            icon: const Icon(Icons.badge_outlined),
            label: const Text('ملف الموظف'),
          ),
          if (doc.isOpen && doc.hasSignedFile)
            OutlinedButton.icon(
              onPressed: () async {
                final ok = await runAction(context, () => a.extract(doc));
                if (ok == false && context.mounted) showToast(context, 'القراءة الآلية غير مفعّلة على الخادم، استخدم الإدخال اليدوي');
              },
              icon: const Icon(Icons.auto_awesome),
              label: const Text('قراءة آلية'),
            ),
          if (doc.isOpen && canApprove)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.rose),
              onPressed: () async {
                final reason = await _askReason(context);
                if (reason != null && context.mounted) await runAction(context, () => a.reject(doc, reason), success: 'تم رفض النموذج');
              },
              icon: const Icon(Icons.block),
              label: const Text('رفض'),
            ),
          if (doc.status == ClearanceStatus.extracted || doc.status == ClearanceStatus.uploaded)
            FilledButton.icon(
              onPressed: !canVerify || blocking || doc.extracted == null
                  ? null
                  : () => runAction(context, () => a.verify(doc), success: 'تم التحقق، النموذج بانتظار الاعتماد'),
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(blocking ? 'صحّح الفروقات للتحقق' : 'تأكيد المطابقة'),
            ),
          if (doc.status == ClearanceStatus.verified)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
              onPressed: canApprove ? () => runAction(context, () => a.approve(doc), success: 'تم اعتماد النموذج وتحديث ملف الموظف') : null,
              icon: const Icon(Icons.verified),
              label: Text(canApprove ? 'اعتماد وتحديث ملف الموظف' : 'الاعتماد للمخوّلين فقط'),
            ),
        ],
      ),
    );
  }

  Future<String?> _askReason(BuildContext context) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('سبب رفض النموذج'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(hintText: tr('مثال: التوقيع غير واضح، الرقم التسلسلي مختلف')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().isEmpty ? null : c.text.trim()), child: const Text('رفض')),
        ],
      ),
    );
  }
}

/// Manual reading (or correction of the automatic one), pre-filled from the
/// printed snapshot so the technician only changes what differs on paper.
class _ReadingForm extends ConsumerStatefulWidget {
  const _ReadingForm({required this.doc, required this.onDone});
  final ClearanceDoc doc;
  final VoidCallback onDone;
  @override
  ConsumerState<_ReadingForm> createState() => _ReadingFormState();
}

class _ReadingFormState extends ConsumerState<_ReadingForm> {
  late final Map<String, dynamic> _r;
  late final TextEditingController _name;
  late final TextEditingController _code;
  late final TextEditingController _missing;
  late final List<TextEditingController> _serials;

  @override
  void initState() {
    super.initState();
    final d = widget.doc;
    final exp = d.expected;
    _r = d.extracted != null
        ? Map<String, dynamic>.from(d.extracted!)
        : {
            'employee': Map<String, dynamic>.from((exp['employee'] as Map?) ?? const {}),
            'assets': [
              for (final a in (exp['assets'] as List?) ?? const [])
                {
                  'tag': (a as Map)['tag'] ?? '',
                  'category': a['category'] ?? '',
                  'model': a['model'] ?? '',
                  'serial': a['serial'] ?? '',
                  // A return form returns what was printed on it unless unticked.
                  'returned': d.kind == ClearanceKind.returned || d.kind == ClearanceKind.clearance,
                },
            ],
            'sims': [
              for (final s in (exp['sims'] as List?) ?? const [])
                {'provider': (s as Map)['provider'] ?? '', 'number': s['number'] ?? '', 'iccid': s['iccid'] ?? ''},
            ],
            'accessories': [
              for (final x in (exp['accessories'] as List?) ?? const [])
                {'asset_tag': _tagOf(exp, (x as Map)['asset_id']), 'type': x['type'] ?? '', 'present': x['present'] != false},
            ],
            'signature_present': false,
            'missing_items_notes': '',
          };
    _r['assets'] = [for (final a in (_r['assets'] as List?) ?? const []) Map<String, dynamic>.from(a as Map)];
    _r['accessories'] = [for (final a in (_r['accessories'] as List?) ?? const []) Map<String, dynamic>.from(a as Map)];
    final emp = Map<String, dynamic>.from((_r['employee'] as Map?) ?? const {});
    _r['employee'] = emp;
    _name = TextEditingController(text: '${emp['name'] ?? ''}');
    _code = TextEditingController(text: '${emp['code'] ?? ''}');
    _missing = TextEditingController(text: '${_r['missing_items_notes'] ?? ''}');
    _serials = [for (final a in _r['assets'] as List) TextEditingController(text: '${(a as Map)['serial'] ?? ''}')];
  }

  static String _tagOf(Map<String, dynamic> exp, Object? assetId) {
    for (final a in (exp['assets'] as List?) ?? const []) {
      if ((a as Map)['id'] == assetId) return '${a['serial'] ?? a['tag'] ?? ''}';
    }
    return '';
  }

  @override
  void dispose() {
    for (final c in [_name, _code, _missing, ..._serials]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final assets = _r['assets'] as List;
    for (var i = 0; i < assets.length; i++) {
      (assets[i] as Map)['serial'] = _serials[i].text.trim();
    }
    (_r['employee'] as Map)['name'] = _name.text.trim();
    (_r['employee'] as Map)['code'] = _code.text.trim();
    _r['missing_items_notes'] = _missing.text.trim();
    final provider = widget.doc.extractionProvider == null || widget.doc.extractionProvider == 'manual'
        ? 'manual'
        : '${widget.doc.extractionProvider}+manual';
    final ok = await runAction(
      context,
      () => ref.read(custodyDocActionsProvider).saveReading(widget.doc, _r, provider: provider),
      success: 'تم حفظ القراءة',
    );
    if (ok != null) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final assets = _r['assets'] as List;
    final acc = _r['accessories'] as List;
    final returning = widget.doc.kind == ClearanceKind.returned || widget.doc.kind == ClearanceKind.clearance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'اكتب ما هو مكتوب على الورقة الموقّعة. الحقول معبأة مسبقاً مما طُبع؛ غيّر فقط ما يختلف.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          value: _r['signature_present'] == true,
          onChanged: (v) => setState(() => _r['signature_present'] = v),
          title: const Text('توقيع الموظف موجود على النموذج', style: TextStyle(fontWeight: FontWeight.w700)),
          secondary: const Icon(Icons.draw_outlined),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _name,
                decoration: InputDecoration(labelText: tr('اسم الموظف كما في النموذج')),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 160,
              child: TextField(
                controller: _code,
                decoration: InputDecoration(labelText: tr('الرقم الوظيفي')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (assets.isNotEmpty)
          const Text(
            'الأجهزة',
            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
        for (var i = 0; i < assets.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _serials[i],
                    decoration: InputDecoration(
                      labelText: tr(
                        'الرقم التسلسلي — ${[(assets[i] as Map)['category'], (assets[i] as Map)['model']].where((x) => x != null && '$x'.isNotEmpty).join(' ')}',
                      ),
                    ),
                  ),
                ),
                if (returning) ...[
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('أُرجع'),
                    selected: (assets[i] as Map)['returned'] == true,
                    onSelected: (v) => setState(() => (assets[i] as Map)['returned'] = v),
                  ),
                ],
              ],
            ),
          ),
        if (acc.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            'الملحقات (أزل التحديد عن الناقص)',
            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final x in acc)
                FilterChip(
                  label: Text('${(x as Map)['type']}'),
                  selected: x['present'] != false,
                  onSelected: (v) => setState(() => x['present'] = v),
                ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          controller: _missing,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('نواقص أو ملاحظات مكتوبة على النموذج')),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: widget.onDone, child: const Text('إلغاء')),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_outlined), label: const Text('حفظ القراءة')),
          ],
        ),
      ],
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();
  @override
  Widget build(BuildContext context) => const Panel(
    title: 'كيف يعمل الاعتماد',
    icon: Icons.route_outlined,
    child: Text(
      '١. اطبع النموذج من ملف الموظف (يحمل رقماً فريداً).  ٢. بعد توقيع الموظف صوّره أو امسحه وارفعه هنا؛ تُحفظ بصمته الرقمية SHA-256 لكشف أي تعديل لاحق.  '
      '٣. تُقرأ بياناته آلياً (أو يدوياً) وتُطابق مع ما طُبع.  ٤. يؤكد الفني المطابقة.  ٥. يعتمد المخوَّل النموذج فتُحدَّث العهدة والملحقات والإرجاعات في ملف الموظف تلقائياً. '
      'لا يُعتمد نموذج بلا توقيع ظاهر، ولا يعتمده وحده من رفعه وتحقق منه إلا المدير.',
      style: TextStyle(height: 1.8, color: AppColors.ink),
    ),
  );
}
