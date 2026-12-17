import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

/// What the QR code on an employee label carries. The employee code is also
/// printed as a Code 128 barcode for ordinary USB / Bluetooth scanners.
String employeeQrData(Employee e) => 'ITMS-EMP:${e.id}';

/// The employee a scanned text points to: the QR content, the employee code
/// (Code 128), or the id itself.
Employee? employeeFromScan(List<Employee> all, String raw) {
  final v = raw.trim();
  if (v.isEmpty) return null;
  final id = v.toUpperCase().startsWith('ITMS-EMP:') ? v.substring(9).trim() : v;
  String norm(String x) => x.toUpperCase().replaceAll(RegExp(r'[\s\-_/.]'), '');
  return all.where((e) => e.id == id).firstOrNull ?? all.where((e) => (e.code ?? '').isNotEmpty && norm(e.code!) == norm(v)).firstOrNull;
}

/// Label sizes the person can print on.
enum LabelSize {
  small('ملصق 62×29 مم', 62, 29),
  medium('ملصق 70×40 مم', 70, 40),
  a4('ورقة A4 (24 ملصقاً)', 210, 297);

  const LabelSize(this.label, this.w, this.h);
  final String label;
  final double w, h;
}

/// The label as PDF: name, code, department, branch, QR code and Code 128.
Future<Uint8List> buildEmployeeLabelPdf(Employee e, {LabelSize size = LabelSize.medium}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
    title: 'ملصق ${e.name}',
  );
  final code = (e.code ?? '').trim();
  final sub = [e.department, Branches.label(e.branch)].where((x) => x.trim().isNotEmpty).join(' • ');

  pw.Widget label(double w, double h) {
    final compact = h < 32;
    final qr = h - (compact ? 4 : 6);
    return pw.Container(
      width: w * PdfPageFormat.mm,
      height: h * PdfPageFormat.mm,
      padding: const pw.EdgeInsets.all(5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.BarcodeWidget(
            barcode: pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium),
            data: employeeQrData(e),
            width: qr * PdfPageFormat.mm * 0.82,
            height: qr * PdfPageFormat.mm * 0.82,
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                if (!compact && OrgSettings.orgName.trim().isNotEmpty)
                  pw.Text(OrgSettings.orgName.trim(), style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.grey700), maxLines: 1),
                pw.Text(
                  e.name,
                  style: pw.TextStyle(fontSize: compact ? 7.5 : 9, fontWeight: pw.FontWeight.bold),
                  maxLines: 1,
                ),
                if (sub.isNotEmpty) pw.Text(sub, style: const pw.TextStyle(fontSize: 5.5), maxLines: 1),
                pw.SizedBox(height: 2),
                if (code.isNotEmpty)
                  pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(),
                    data: code,
                    height: (compact ? 7 : 10) * PdfPageFormat.mm,
                    textStyle: const pw.TextStyle(fontSize: 6),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  if (size == LabelSize.a4) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(8 * PdfPageFormat.mm),
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Wrap(
          children: [
            for (var i = 0; i < 24; i++)
              pw.Container(
                decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey300, width: 0.3)),
                child: label(64, 34),
              ),
          ],
        ),
      ),
    );
  } else {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(size.w * PdfPageFormat.mm, size.h * PdfPageFormat.mm),
        margin: pw.EdgeInsets.zero,
        textDirection: pw.TextDirection.rtl,
        build: (_) => label(size.w, size.h),
      ),
    );
  }
  return doc.save();
}

/// Preview and print an employee's barcode label.
Future<void> showEmployeeLabel(BuildContext context, Employee e) =>
    showAdaptiveForm<void>(context, title: 'ملصق باركود — ${e.name}', builder: (_) => _LabelSheet(e));

class _LabelSheet extends StatefulWidget {
  const _LabelSheet(this.e);
  final Employee e;
  @override
  State<_LabelSheet> createState() => _LabelSheetState();
}

class _LabelSheetState extends State<_LabelSheet> {
  LabelSize _size = LabelSize.medium;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Select<LabelSize>(
        label: 'المقاس',
        width: null,
        value: _size,
        items: {for (final s in LabelSize.values) s: s.label},
        onChanged: (v) => setState(() => _size = v),
      ),
      const SizedBox(height: 10),
      if ((widget.e.code ?? '').trim().isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text(
            'لا يوجد رقم وظيفي لهذا الموظف: سيُطبع رمز QR فقط. أضف الرقم الوظيفي ليُطبع الباركود العادي أيضاً.',
            style: TextStyle(fontSize: 12, color: AppColors.amber),
          ),
        ),
      SizedBox(
        height: 300,
        child: PdfPreview(
          key: ValueKey(_size),
          build: (_) => buildEmployeeLabelPdf(widget.e, size: _size),
          useActions: false,
          canChangeOrientation: false,
          canChangePageFormat: false,
          canDebug: false,
          scrollViewDecoration: const BoxDecoration(color: Color(0xFFE9EEF5)),
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'رمز QR يُقرأ بكاميرا الهاتف من داخل البرنامج، والباركود العادي (الرقم الوظيفي) يُقرأ بأي قارئ باركود USB. '
        'كلاهما يفتح ملف الموظف كاملاً.',
        style: TextStyle(fontSize: 11.5, color: AppColors.muted),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        icon: const Icon(Icons.print),
        label: const Text('طباعة الملصق'),
        onPressed: () async {
          final bytes = await buildEmployeeLabelPdf(widget.e, size: _size);
          await Printing.layoutPdf(
            onLayout: (_) async => bytes,
            name: 'ملصق_${widget.e.name}.pdf',
            format: _size == LabelSize.a4 ? PdfPageFormat.a4 : PdfPageFormat(_size.w * PdfPageFormat.mm, _size.h * PdfPageFormat.mm),
          );
        },
      ),
    ],
  );
}

bool get _hasCamera => !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

/// Reads a label: the phone camera, or a USB / Bluetooth scanner (it types
/// the code followed by Enter), or the code typed by hand. Opens the
/// employee's full file.
Future<void> showScanEmployee(BuildContext context) =>
    showAdaptiveForm<void>(context, title: 'قراءة باركود موظف', builder: (_) => const _ScanSheet());

class _ScanSheet extends ConsumerStatefulWidget {
  const _ScanSheet();
  @override
  ConsumerState<_ScanSheet> createState() => _ScanSheetState();
}

class _ScanSheetState extends ConsumerState<_ScanSheet> {
  final _input = TextEditingController();
  bool _camera = _hasCamera;
  String? _error;
  bool _done = false;

  void _open(String raw) {
    if (_done) return;
    final all = ref.read(employeesRepo).list();
    final e = employeeFromScan(all, raw);
    if (e == null) {
      setState(() => _error = 'لم يُعثر على موظف لهذا الرمز: $raw');
      return;
    }
    _done = true;
    ref.read(auditServiceProvider).log(ref.read(sessionProvider), 'قراءة باركود موظف', e.name);
    Navigator.pop(context);
    GoRouter.of(context).go('/employees/${e.id}');
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_hasCamera) ...[
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('الكاميرا'), icon: Icon(Icons.qr_code_scanner)),
            ButtonSegment(value: false, label: Text('قارئ USB / كتابة'), icon: Icon(Icons.keyboard_outlined)),
          ],
          selected: {_camera},
          onSelectionChanged: (v) => setState(() => _camera = v.first),
        ),
        const SizedBox(height: 12),
      ],
      if (_camera)
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: 300,
            child: MobileScanner(
              onDetect: (c) {
                final v = c.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
                if (v != null) _open(v);
              },
            ),
          ),
        )
      else
        TextField(
          controller: _input,
          autofocus: true,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: tr('امسح الملصق بالقارئ أو اكتب الرقم الوظيفي'), prefixIcon: Icon(Icons.qr_code_2)),
          onSubmitted: _open,
        ),
      if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: const TextStyle(color: AppColors.rose))],
      if (!_camera) ...[
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: () => _open(_input.text), icon: const Icon(Icons.search), label: const Text('فتح ملف الموظف')),
      ],
    ],
  );
}
