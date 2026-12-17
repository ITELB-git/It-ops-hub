import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/config/app_config.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/signing/e_signature.dart';
import '../../core/signing/signature_field.dart';
import '../../core/signing/signature_pdf.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../custody/application.dart';
import 'application.dart';
import 'custody.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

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
  final _employeeSig = SignatureFieldController();
  final _itSig = SignatureFieldController(preferSaved: true);
  ClearanceKind _kind = ClearanceKind.clearance;
  bool _busy = false;

  @override
  void dispose() {
    _employeeSig.dispose();
    _itSig.dispose();
    super.dispose();
  }

  Future<void> _print({required bool share}) async {
    setState(() => _busy = true);
    try {
      final me = ref.read(sessionProvider);
      final e = widget.e;
      final bytes = await runAction(context, () async {
        final employee = await _employeeSig.mark(ref, signer: e.name, role: SignerRole.employee);
        final it = await _itSig.mark(ref, signer: me?.name ?? '', role: SignerRole.itStaff);
        if (employee == null) {
          // Printed for a signature on paper: it is uploaded later.
          final doc = await ref.read(employeeActionsProvider).recordClearance(e, _kind);
          return buildClearancePdf(e, ref.read(custodyProvider(e.id)), _kind, it: it, docNumber: doc.number);
        }
        final doc = await ref.read(custodyDocActionsProvider).signOnScreen(e: e, kind: _kind, employee: employee, it: it);
        return (await ref.read(custodyDocActionsProvider).signedFile(doc))!;
      });
      if (bytes == null) return;
      final name = '${_kind.label.replaceAll(' ', '_')}_${e.name}.pdf';
      if (share) {
        await Printing.sharePdf(bytes: bytes, filename: name);
      } else {
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: name, format: PdfPageFormat.a4);
      }
      if (mounted && !_employeeSig.isEmpty) Navigator.pop(context);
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
        SignatureField(title: 'توقيع الموظف (الآن على الشاشة)', controller: _employeeSig),
        const SizedBox(height: 8),
        SignatureField(title: 'توقيع موظف تقنية المعلومات', controller: _itSig, allowSaved: true, height: 110),
        const SizedBox(height: 6),
        const Text(
          'إذا وقّع الموظف على الشاشة يُحفظ النموذج موقّعاً فوراً بانتظار الاعتماد، دون طباعة ورفع. '
          'وإن تُرك توقيعه فارغاً يُطبع للتوقيع على الورق ثم يُرفع من صفحة نماذج العهد.',
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : () => _print(share: false),
                icon: const Icon(Icons.print),
                label: const Text('حفظ وطباعة'),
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

Future<Uint8List> buildClearancePdf(
  Employee e,
  Custody c,
  ClearanceKind kind, {
  SignatureMark? employee,
  SignatureMark? it,
  String? docNumber,
}) async {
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
              pdfSignature(employee, 'توقيع الموظف'),
              pdfSignature(it, it == null ? 'قسم تقنية المعلومات' : 'قسم تقنية المعلومات: ${it.signer}'),
            ],
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
