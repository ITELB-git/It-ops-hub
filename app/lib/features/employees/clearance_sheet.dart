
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
  String _kind = 'clearance';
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
      await runAction(context, () => actions.recordClearance(widget.e, png, _kind));
      final bytes = await buildClearancePdf(widget.e, _kind, png);
      final name = '${_kind == 'clearance' ? 'اخلاء_طرف' : 'استلام_عهدة'}_${widget.e.name}.pdf';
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
    final e = widget.e;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'handover', label: Text('استلام عهدة'), icon: Icon(Icons.call_received)),
          ButtonSegment(value: 'clearance', label: Text('إخلاء طرف'), icon: Icon(Icons.assignment_turned_in_outlined)),
        ],
        selected: {_kind},
        onSelectionChanged: (s) => setState(() => _kind = s.first),
      ),
      const SizedBox(height: 12),
      Text('الجهاز: ${e.primaryDevice}\nالهاتف: ${e.phoneInfo}\nالشريحة: ${e.simInfo}', style: const TextStyle(fontSize: 13)),
      if (e.missingAccessories.isNotEmpty) ...[
        const SizedBox(height: 8),
        Pill('نواقص: ${e.missingAccessories.join('، ')}', color: AppColors.rose),
      ],
      const SizedBox(height: 12),
      const Text('توقيع الموظف:', style: TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Container(
        decoration: BoxDecoration(border: Border.all(color: AppColors.muted), borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: Signature(controller: _sig, height: 160, backgroundColor: const Color(0xFFF8FAFC)),
      ),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton.icon(onPressed: _sig.clear, icon: const Icon(Icons.refresh), label: const Text('مسح التوقيع')),
      ),
      const SizedBox(height: 8),
      Row(children: [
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
      ]),
    ]);
  }
}

Future<Uint8List> buildClearancePdf(Employee e, String kind, Uint8List? signature) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final theme = pw.ThemeData.withFont(base: regular, bold: bold);
  final navy = PdfColor.fromInt(0xFF0F2942);
  final title = kind == 'clearance' ? 'نموذج إخلاء طرف وتسليم عهدة تقنية المعلومات' : 'نموذج استلام عهدة تقنية المعلومات';
  final date = intl.DateFormat('yyyy/MM/dd – HH:mm').format(DateTime.now());

  pw.Widget row(String k, String v) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300))),
        child: pw.Row(children: [
          pw.SizedBox(width: 140, child: pw.Text(k, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.Expanded(child: pw.Text(v.isEmpty ? '-' : v)),
        ]),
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
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    margin: const pw.EdgeInsets.all(32),
    build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Container(
        color: navy,
        padding: const pw.EdgeInsets.all(14),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(OrgSettings.printedHeader, style: pw.TextStyle(color: PdfColors.white, fontSize: 16, fontWeight: pw.FontWeight.bold)),
            pw.Text(OrgSettings.orgName.trim().isEmpty ? AppConfig.appName : 'قسم تقنية المعلومات — ${AppConfig.appName}', style: const pw.TextStyle(color: PdfColors.white, fontSize: 10)),
          ]),
          pw.Text(date, style: const pw.TextStyle(color: PdfColors.white, fontSize: 10)),
        ]),
      ),
      pw.SizedBox(height: 14),
      pw.Center(child: pw.Text(title, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: navy))),
      pw.SizedBox(height: 14),
      row('اسم الموظف', e.name),
      row('الرقم الوظيفي', e.code ?? ''),
      row('القسم / الوظيفة', '${e.department} — ${e.grade}'),
      row('الفرع', e.branch),
      row('الجهاز الرئيسي', e.primaryDevice),
      row('نظام التشغيل', e.osType),
      row('الهاتف المسلَّم', e.phoneInfo),
      row('الشريحة', e.simInfo),
      row('الواي فاي / ماي فاي', e.mifiInfo),
      row('الحسابات الرقمية', e.accounts),
      pw.SizedBox(height: 12),
      pw.Text('الملحقات:', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 6),
      pw.Wrap(spacing: 8, runSpacing: 6, children: [
        check('الشاحن', e.accCharger),
        check('شنطة اللابتوب', e.accBag),
        check('كفر الهاتف', e.accCover),
        check('كرتونة الهاتف', e.accBox),
      ]),
      pw.SizedBox(height: 10),
      row('حالة العهدة', e.custodyStatus),
      pw.SizedBox(height: 14),
      pw.Text(
        kind == 'clearance'
            ? 'أقر أنا الموظف المذكور أعلاه بأنني قمت بتسليم العهدة الموضحة أعلاه إلى قسم تقنية المعلومات، وأن النواقص المذكورة (إن وجدت) تحت مسؤوليتي.'
            : 'أقر أنا الموظف المذكور أعلاه بأنني استلمت العهدة الموضحة أعلاه بحالة سليمة، وألتزم بالمحافظة عليها وإعادتها عند الطلب.',
        style: const pw.TextStyle(fontSize: 10),
      ),
      pw.Spacer(),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Column(children: [
          if (signature != null) pw.Image(pw.MemoryImage(signature), height: 70, width: 200),
          pw.Container(width: 200, height: 1, color: PdfColors.grey600),
          pw.Text('توقيع الموظف'),
        ]),
        pw.Column(children: [
          pw.SizedBox(height: 70),
          pw.Container(width: 200, height: 1, color: PdfColors.grey600),
          pw.Text('مدير تقنية المعلومات'),
        ]),
      ]),
    ]),
  ));
  return doc.save();
}
