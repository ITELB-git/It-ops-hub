import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/custody.dart';
import 'data_io.dart';
import 'pdf_reports.dart';
import 'smart_import_view.dart';
import '../../core/i18n/text.dart';

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});
  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  final _sets = {...DataSet.values};
  int _days = 30;
  bool _busy = false;

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await runAction(context, f);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _stamp => intl.DateFormat('yyyy-MM-dd').format(DateTime.now());

  Future<void> _export() => _run(() async {
    final branch = ref.read(branchFilterProvider);
    final bytes = await ref.read(dataIoProvider).export(_sets, branch: branch);
    if (await saveBytes('ITMS_$_stamp.xlsx', bytes, mime: xlsxMime) && mounted) showToast(context, 'تم حفظ ملف Excel');
  });

  Future<void> _template() => _run(() async {
    if (await saveBytes('ITMS_نموذج_استيراد.xlsx', ref.read(dataIoProvider).template(), mime: xlsxMime) && mounted) {
      showToast(context, 'تم حفظ النموذج. املأه ثم استورده.');
    }
  });

  Future<void> _import() => _run(() async {
    final f = await pickBytes(['xlsx', 'csv'], title: 'اختر ملف Excel أو CSV');
    if (f == null || !mounted) return;
    final previews = ref.read(dataIoProvider).parse(f.$1, f.$2);
    if (previews.isEmpty) {
      showToast(context, 'لم أجد أوراقاً معروفة في الملف. استخدم «تحميل نموذج الاستيراد» لمعرفة الأعمدة.', error: true);
      return;
    }
    await showAdaptiveForm(context, title: 'مراجعة الاستيراد — ${f.$1}', builder: (_) => _ImportReview(previews));
    if (mounted) setState(() {});
  });

  Future<void> _smartImport() => _run(() async {
    final f = await pickBytes(['xlsx', 'xlsm', 'csv', 'tsv', 'txt', 'json'], title: 'اختر الملف: Excel أو CSV أو تصدير من نظام ERP');
    if (f == null || !mounted) return;
    final sheets = ref.read(dataIoProvider).analyzeAny(f.$1, f.$2);
    if (sheets.isEmpty) {
      showToast(context, 'الملف فارغ أو لا يمكن قراءته', error: true);
      return;
    }
    await showAdaptiveForm(
      context,
      title: 'الاستيراد الذكي — ${f.$1}',
      builder: (_) => SmartImportView(file: f.$1, sheets: sheets),
    );
    if (mounted) setState(() {});
  });

  ReportData _data() {
    final branch = ref.read(branchFilterProvider);
    return ReportData(
      devices: (ref.read(devicesProvider).value ?? const []).where((d) => inBranch(branch, d.branch)).toList(),
      employees: (ref.read(employeesProvider).value ?? const []).where((e) => inBranch(branch, e.branch)).toList(),
      custody: ref.read(custodyMapProvider),
      tickets: (ref.read(ticketsProvider).value ?? const []).where((t) => inBranch(branch, t.branch)).toList(),
      licenses: ref.read(licensesProvider).value ?? const [],
      branch: branch,
      from: _days == 0 ? null : DateTime.now().subtract(Duration(days: _days)),
    );
  }

  Future<void> _pdf(PdfReport r, {required bool share}) => _run(() async {
    final u = ref.read(sessionProvider);
    final bytes = await buildReport(r, _data(), by: u?.name ?? '');
    await ref.read(auditServiceProvider).log(u, 'إصدار تقرير PDF', r.title);
    final name = '${r.title.replaceAll(' ', '_')}_$_stamp.pdf';
    if (share) {
      await Printing.sharePdf(bytes: bytes, filename: name);
    } else {
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: name, format: PdfPageFormat.a4);
    }
  });

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(sessionProvider);
    final canExport = u?.canCode('export.run') ?? false;
    final canImport = u?.canCode('import.write') ?? false;
    final history = ref.read(dataIoProvider).history();
    final branch = ref.watch(branchFilterProvider);

    final reports = Panel(
      title: 'تقارير PDF جاهزة للطباعة',
      icon: Icons.picture_as_pdf_rounded,
      trailing: SizedBox(
        width: 170,
        child: Select<int>(
          value: _days,
          width: null,
          items: const {7: 'آخر 7 أيام', 30: 'آخر 30 يوماً', 90: 'آخر 3 أشهر', 365: 'آخر سنة', 0: 'كل الفترات'},
          onChanged: (v) => setState(() => _days = v),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final cols = c.maxWidth > 700 ? 2 : 1;
          final w = (c.maxWidth - 12 * (cols - 1)) / cols;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final r in PdfReport.values)
                SizedBox(
                  width: w,
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(gradient: AppColors.tile(AppColors.rose), borderRadius: BorderRadius.circular(12)),
                          child: Icon(switch (r) {
                            PdfReport.inventory => Icons.inventory_rounded,
                            PdfReport.custody => Icons.assignment_ind_rounded,
                            PdfReport.tickets => Icons.query_stats_rounded,
                            PdfReport.licenses => Icons.workspace_premium_rounded,
                          }, color: Colors.white),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                r.title,
                                style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                              ),
                              Text(r.description, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: tr('معاينة وطباعة'),
                          onPressed: _busy ? null : () => _pdf(r, share: false),
                          icon: const Icon(Icons.print_rounded),
                        ),
                        IconButton(
                          tooltip: tr('حفظ / مشاركة'),
                          onPressed: _busy ? null : () => _pdf(r, share: true),
                          icon: const Icon(Icons.ios_share_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );

    final export = Panel(
      title: 'تصدير إلى Excel',
      icon: Icons.file_download_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'ملف واحد بورقة لكل نوع بيانات. النطاق: ${Branches.label(branch)}',
            style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in DataSet.values)
                FilterChip(
                  label: Text(s.label),
                  selected: _sets.contains(s),
                  onSelected: (v) => setState(() => v ? _sets.add(s) : _sets.remove(s)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: !canExport || _busy || _sets.isEmpty ? null : _export,
              icon: const Icon(Icons.grid_on_rounded),
              label: Text(canExport ? 'تصدير ملف Excel' : 'لا تملك صلاحية التصدير'),
            ),
          ),
        ],
      ),
    );

    final import = Panel(
      title: 'استيراد من Excel أو CSV',
      icon: Icons.file_upload_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'لإدخال بيانات كثيرة دفعة واحدة: الأجهزة والموظفين والشرائح والتراخيص. تُراجَع كل الصفوف قبل الحفظ، '
            'والصف الموجود مسبقاً (بالرمز أو السيريال أو الرقم الوظيفي أو رقم الهاتف) يُحدَّث بدلاً من تكراره.',
            style: TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _template,
                icon: const Icon(Icons.description_outlined),
                label: const Text('تحميل نموذج الاستيراد'),
              ),
              FilledButton.icon(
                onPressed: !canImport || _busy ? null : _import,
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(canImport ? 'اختيار ملف للاستيراد' : 'لا تملك صلاحية الاستيراد'),
              ),
            ],
          ),
          if (history.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              'عمليات الاستيراد السابقة',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
            ),
            for (final b in history.take(5))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, color: AppColors.muted),
                title: Text('${DataSet.values.byName(b['set'] as String).label}: ${b['rows']} صف — ${b['file']}'),
                subtitle: Text('${b['by']} • ${'${b['at']}'.substring(0, 16).replaceFirst('T', ' ')}'),
                trailing: TextButton(
                  onPressed: !canImport
                      ? null
                      : () => _run(() async {
                          final n = await ref.read(dataIoProvider).undo(b);
                          if (mounted) showToast(this.context, 'تم حذف $n صف أُضيف بهذا الاستيراد');
                        }),
                  child: const Text('تراجع', style: TextStyle(color: AppColors.rose)),
                ),
              ),
          ],
        ],
      ),
    );

    final smart = Panel(
      title: 'الاستيراد الذكي',
      icon: Icons.auto_awesome_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'ارفع أي ملف: Excel أو CSV أو تصدير من نظام ERP (Odoo، SAP...) بأعمدته كما هي. يتعرّف البرنامج على الأعمدة '
            'ونوع البيانات (أجهزة، موظفون، شرائح، تراخيص)، ويأخذ فقط ما يناسب التطبيق ويتجاهل الباقي (مثل الأثاث والسيارات '
            'وسطور الإجمالي)، ويضع كل صف في مكانه. تراجع الربط قبل الحفظ، ويتذكر البرنامج اختيارك للملفات المشابهة.',
            style: TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: !canImport || _busy ? null : _smartImport,
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(canImport ? 'استيراد ذكي من أي ملف' : 'لا تملك صلاحية الاستيراد'),
            ),
          ),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const PageHeader(title: 'التقارير والاستيراد', subtitle: 'تقارير PDF للإدارة، وتصدير البيانات واستيرادها عبر Excel'),
        if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
        reports,
        const SizedBox(height: 12),
        smart,
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            if (c.maxWidth < 900) return Column(children: [export, const SizedBox(height: 12), import]);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: export),
                const SizedBox(width: 12),
                Expanded(child: import),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ImportReview extends ConsumerStatefulWidget {
  const _ImportReview(this.previews);
  final List<ImportPreview> previews;
  @override
  ConsumerState<_ImportReview> createState() => _ImportReviewState();
}

class _ImportReviewState extends ConsumerState<_ImportReview> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in widget.previews) ...[
          Row(
            children: [
              Text(
                p.set.label,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.navy),
              ),
              const SizedBox(width: 8),
              Pill('${p.rows.where((r) => r.ok && !r.updates).length} جديد', color: AppColors.emerald),
              const SizedBox(width: 6),
              Pill('${p.rows.where((r) => r.ok && r.updates).length} تحديث', color: AppColors.sky),
              const SizedBox(width: 6),
              if (p.invalid > 0) Pill('${p.invalid} به أخطاء', color: AppColors.rose),
            ],
          ),
          const SizedBox(height: 6),
          for (final r in p.rows.where((r) => !r.ok).take(8))
            Text('سطر ${r.line}: ${r.errors.join('، ')}', style: const TextStyle(fontSize: 12, color: AppColors.rose)),
          if (p.invalid > 8) Text('… و${p.invalid - 8} صفوف أخرى بها أخطاء', style: const TextStyle(fontSize: 12, color: AppColors.rose)),
          const Divider(height: 24),
        ],
        const Text(
          'الصفوف التي بها أخطاء لن تُحفظ. صحّحها في الملف وأعد استيراده.',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.check_rounded),
          label: Text('حفظ ${widget.previews.fold<int>(0, (n, p) => n + p.valid)} صف'),
          onPressed: _busy || widget.previews.every((p) => p.valid == 0)
              ? null
              : () async {
                  setState(() => _busy = true);
                  var n = 0;
                  for (final p in widget.previews) {
                    if (!context.mounted) return;
                    n += await runAction(context, () => ref.read(dataIoProvider).commit(p)) ?? 0;
                  }
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  showToast(context, 'تم استيراد $n صف');
                },
        ),
      ],
    );
  }
}
