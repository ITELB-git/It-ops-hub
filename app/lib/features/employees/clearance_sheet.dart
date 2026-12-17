import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:signature/signature.dart';

import '../../core/config/app_config.dart';
import '../../core/config/org_settings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'application.dart';
import 'custody.dart';
import 'domain.dart';

/// Collects the employee's signature then prints / shares an A4 PDF form.
void showClearanceSheet(BuildContext context, WidgetRef ref, Employee e) {
  showAdaptiveForm(context, title: 'نموذج استلام / إخلاء طرف — ${e.name}', builder: (_) => _ClearanceForm(e));
}

class _ClearanceForm extends ConsumerStatefulWidget {
  const _ClearanceForm(this.e);
  final Employee e;
  @override
  ConsumerState<_ClearanceForm> createState() => _ClearanceFormState();
}

class _ClearanceFormState extends ConsumerState<_ClearanceForm> {
  final _sig = SignatureController(penStrokeWidth: 2.5, penColor: AppColors.navy, exportBackgroundColor: Colors.white);
  ClearanceKind _kind = ClearanceKind.clearance;
  bool _busy = false;

  @override
  void dispose() {
    _sig.dispose();
    super.dispose();
  }

  Future<void> _print({required bool share}) async {
    setState(() => _busy = true);
    try {
      final png = _sig.isNotEmpty ? await _sig.toPngBytes() : null;
      final actions = ref.read(employeeActionsProvider);
      if (!mounted) return;
      final doc = await runAction(context, () => actions.recordClearance(widget.e, png, _kind));
      final bytes = await buildClearancePdf(widget.e, ref.read(custodyProvider(widget.e.id)), _kind, png, docNumber: doc?.number);
      final name = '${_kind.label.replaceAll(' ', '_')}_${widget.e.name}.pdf';
      if (share) {
        await Printing.sharePdf(bytes: bytes, filename: name);
      } else {
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: name, format: PdfPageFormat.a4);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(custodyProvider(widget.e.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<ClearanceKind>(
          segments: const [
            ButtonSegment(value: ClearanceKind.handover, label: Text('استلام عهدة'), icon: Icon(Icons.call_received)),
            ButtonSegment(value: ClearanceKind.clearance, label: Text('إخلاء طرف'), icon: Icon(Icons.assignment_turned_in_outlined)),
          ],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() => _kind = s.first),
        ),
        const SizedBox(height: 12),
        Text(
          c.isEmpty
              ? 'لا توجد عهدة مسجلة بعهدة الموظف'
              : 'الأجهزة: ${c.describe(c.devices)}${c.sims.isEmpty ? '' : '\nالشرائح: ${c.simsText}'}',
          style: const TextStyle(fontSize: 13),
        ),
        if (c.missing.isNotEmpty) ...[
          const SizedBox(height: 8),
          Pill('نواقص: ${c.missing.map((a) => a.label).join('، ')}', color: AppColors.rose),
        ],
        const SizedBox(height: 12),
        const Text('توقيع الموظف:', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.muted),
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: Signature(controller: _sig, height: 160, backgroundColor: const Color(0xFFF8FAFC)),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton.icon(onPressed: _sig.clear, icon: const Icon(Icons.refresh), label: const Text('مسح التوقيع')),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : () => _print(share: false),
                icon: const Icon(Icons.print),
                label: const Text('طباعة A4'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _print(share: true),
                icon: const Icon(Icons.share),
                label: const Text('حفظ / مشاركة PDF'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Future<Uint8List> buildClearancePdf(Employee e, Custody c, ClearanceKind kind, Uint8List? signature, {String? docNumber}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final theme = pw.ThemeData.withFont(base: regular, bold: bold);
  final navy = PdfColor.fromInt(0xFF0F2942);
  final title = kind == ClearanceKind.clearance ? 'نموذج إخلاء طرف وتسليم عهدة تقنية المعلومات' : 'نموذج ${kind.label} — تقنية المعلومات';
  final date = intl.DateFormat('yyyy/MM/dd – HH:mm').format(DateTime.now());

  pw.Widget row(String k, String v) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 8),
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300)),
    ),
    child: pw.Row(
      children: [
        pw.SizedBox(
          width: 140,
          child: pw.Text(k, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ),
        pw.Expanded(child: pw.Text(v.isEmpty ? '-' : v)),
      ],
    ),
  );

  pw.Widget check(String k, bool ok) => pw.Container(
    padding: const pw.EdgeInsets.all(6),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: ok ? PdfColors.green700 : PdfColors.red700),
      borderRadius: pw.BorderRadius.circular(6),
    ),
    child: pw.Text('${ok ? '✓' : '✗'}  $k', style: pw.TextStyle(color: ok ? PdfColors.green800 : PdfColors.red800)),
  );

  final doc = pw.Document(theme: theme, title: title, author: OrgSettings.printedHeader);
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(32),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            color: navy,
            padding: const pw.EdgeInsets.all(14),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      OrgSettings.printedHeader,
                      style: pw.TextStyle(color: PdfColors.white, fontSize: 16, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text(
                      OrgSettings.orgName.trim().isEmpty ? AppConfig.appName : 'قسم تقنية المعلومات — ${AppConfig.appName}',
                      style: const pw.TextStyle(color: PdfColors.white, fontSize: 10),
                    ),
                  ],
                ),
                pw.Text(date, style: const pw.TextStyle(color: PdfColors.white, fontSize: 10)),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Center(
            child: pw.Text(
              title,
              style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: navy),
            ),
          ),
          pw.SizedBox(height: 14),
          if (docNumber != null) row('رقم النموذج', docNumber),
          row('اسم الموظف', e.name),
          row('الرقم الوظيفي', e.code ?? ''),
          row('القسم / الوظيفة', [e.department, e.grade].where((x) => x.isNotEmpty).join(' — ')),
          row('الفرع', e.branch),
          for (final d in c.devices)
            row(
              d.categoryLabel,
              [
                d.brand,
                d.model,
                if (d.serial.isNotEmpty) 'S/N ${d.serial}',
                d.hwSummary,
                d.osType ?? '',
              ].where((x) => x.isNotEmpty).join(' '),
            ),
          for (final s in c.sims) row('شريحة ${s.providerLabel}', '${s.number} ${s.package}'),
          if (c.isEmpty) row('العهدة', 'لا توجد'),
          row('الحسابات الرقمية', e.notes),
          if (c.accessories.isNotEmpty) ...[
            pw.SizedBox(height: 12),
            pw.Text('الملحقات:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            pw.Wrap(spacing: 8, runSpacing: 6, children: [for (final a in c.accessories) check(a.label, a.isPresent)]),
          ],
          pw.SizedBox(height: 10),
          row('حالة العهدة', c.statusText),
          pw.SizedBox(height: 14),
          pw.Text(
            kind == ClearanceKind.clearance
                ? 'أقر أنا الموظف المذكور أعلاه بأنني قمت بتسليم العهدة الموضحة أعلاه إلى قسم تقنية المعلومات، وأن النواقص المذكورة (إن وجدت) تحت مسؤوليتي.'
                : 'أقر أنا الموظف المذكور أعلاه بأنني استلمت العهدة الموضحة أعلاه بحالة سليمة، وألتزم بالمحافظة عليها وإعادتها عند الطلب.',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.Spacer(),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                children: [
                  if (signature != null) pw.Image(pw.MemoryImage(signature), height: 70, width: 200),
                  pw.Container(width: 200, height: 1, color: PdfColors.grey600),
                  pw.Text('توقيع الموظف'),
                ],
              ),
              pw.Column(
                children: [
                  pw.SizedBox(height: 70),
                  pw.Container(width: 200, height: 1, color: PdfColors.grey600),
                  pw.Text('مدير تقنية المعلومات'),
                ],
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
