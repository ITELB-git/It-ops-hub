import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/org/org_data.dart';
import '../employees/badge_label.dart' show employeeQrData;
import '../employees/domain.dart';
import 'domain.dart';

/// Everything needed to draw one card.
class CardRender {
  const CardRender({required this.template, required this.employee, required this.card, this.photo, this.logo});
  final CardTemplate template;
  final Employee employee;
  final EmployeeCard card;
  final Uint8List? photo;
  final Uint8List? logo;

  String get company {
    if (template.company.isNotEmpty) return OrgData.label('company', template.company);
    if (employee.company.isNotEmpty) return employee.companyLabel;
    return OrgSettings.orgName.trim();
  }
}

/// How cards are laid out for printing.
enum CardSheet {
  card('مقاس البطاقة (طابعة بطاقات)'),
  a4('ورقة A4 (الوجه والظهر متجاوران للقص)');

  const CardSheet(this.label);
  final String label;
}

const _cardW = 85.6 * PdfPageFormat.mm, _cardH = 54 * PdfPageFormat.mm;
final _date = intl.DateFormat('yyyy/MM/dd');

PdfColor _pdf(String hex) => PdfColor.fromInt(int.parse('FF${hex.replaceAll('#', '')}', radix: 16));

/// Front and back of each card, in order.
Future<Uint8List> buildCardsPdf(List<CardRender> cards, {CardSheet sheet = CardSheet.card}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
    title: 'بطاقات الموظفين',
  );
  for (final c in cards) {
    final w = c.template.landscape ? _cardW : _cardH, h = c.template.landscape ? _cardH : _cardW;
    final front = cardFront(c, w, h), back = cardBack(c, w, h);
    if (sheet == CardSheet.card) {
      for (final side in [front, back]) {
        doc.addPage(
          pw.Page(pageFormat: PdfPageFormat(w, h), margin: pw.EdgeInsets.zero, textDirection: pw.TextDirection.rtl, build: (_) => side),
        );
      }
    }
  }
  if (sheet == CardSheet.a4) {
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(12 * PdfPageFormat.mm),
        textDirection: pw.TextDirection.rtl,
        build: (_) => [
          for (final c in cards)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 6 * PdfPageFormat.mm),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  for (final side in [
                    cardFront(c, c.template.landscape ? _cardW : _cardH, c.template.landscape ? _cardH : _cardW),
                    cardBack(c, c.template.landscape ? _cardW : _cardH, c.template.landscape ? _cardH : _cardW),
                  ])
                    pw.Container(
                      margin: const pw.EdgeInsets.symmetric(horizontal: 3 * PdfPageFormat.mm),
                      decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.3)),
                      child: side,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
  return doc.save();
}

String _value(CardRender c, CardField f) {
  final e = c.employee;
  return switch (f) {
    CardField.jobTitle => e.grade,
    CardField.department => e.department,
    CardField.empCode => e.code ?? '',
    CardField.branch => Branches.label(e.branch),
    CardField.company => c.company,
    CardField.phone => e.workPhone.isNotEmpty ? e.workPhone : e.phone,
    CardField.issued => _date.format(c.card.issuedAt.toLocal()),
    CardField.expiry => c.card.expiresAt == null ? '' : _date.format(c.card.expiresAt!),
    _ => '',
  };
}

pw.Widget cardFront(CardRender c, double w, double h) {
  final t = c.template;
  final primary = _pdf(t.primary), accent = _pdf(t.accent);
  final landscape = t.landscape;
  final rows = [
    for (final f in t.fields)
      if (f != CardField.photo && f != CardField.name && f != CardField.jobTitle && _value(c, f).trim().isNotEmpty) (f.label, _value(c, f)),
  ];
  final photoSize = (landscape ? 22.0 : 21.0) * PdfPageFormat.mm;
  final photo = t.shows(CardField.photo)
      ? pw.Container(
          width: photoSize * 0.8,
          height: photoSize,
          decoration: pw.BoxDecoration(
            color: PdfColors.grey200,
            border: pw.Border.all(color: PdfColors.white, width: 2),
            borderRadius: pw.BorderRadius.circular(4),
            image: c.photo == null ? null : pw.DecorationImage(image: pw.MemoryImage(c.photo!), fit: pw.BoxFit.cover),
          ),
        )
      : null;
  final qr = t.showQr
      ? pw.BarcodeWidget(
          barcode: pw.Barcode.qrCode(),
          data: employeeQrData(c.employee),
          width: 13 * PdfPageFormat.mm,
          height: 13 * PdfPageFormat.mm,
        )
      : null;

  final header = pw.Container(
    width: w,
    height: (landscape ? 14 : 15) * PdfPageFormat.mm,
    color: primary,
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: pw.Row(
      children: [
        if (c.logo != null) ...[pw.Image(pw.MemoryImage(c.logo!), height: 26, width: 26, fit: pw.BoxFit.contain), pw.SizedBox(width: 6)],
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              if (c.company.isNotEmpty)
                pw.Text(
                  c.company,
                  style: pw.TextStyle(color: PdfColors.white, fontSize: 8, fontWeight: pw.FontWeight.bold),
                  maxLines: 1,
                ),
              pw.Text(t.title.isNotEmpty ? t.title : t.type.label, style: pw.TextStyle(color: accent, fontSize: 6.5), maxLines: 1),
            ],
          ),
        ),
      ],
    ),
  );

  final title = pw.Column(
    crossAxisAlignment: landscape ? pw.CrossAxisAlignment.start : pw.CrossAxisAlignment.center,
    children: [
      pw.Text(
        c.employee.name,
        style: pw.TextStyle(fontSize: landscape ? 9 : 9.5, fontWeight: pw.FontWeight.bold, color: primary),
        maxLines: 2,
        textAlign: landscape ? pw.TextAlign.right : pw.TextAlign.center,
      ),
      if (t.shows(CardField.jobTitle) && c.employee.grade.trim().isNotEmpty)
        pw.Text(
          c.employee.grade,
          style: pw.TextStyle(fontSize: 6.5, color: accent, fontWeight: pw.FontWeight.bold),
          maxLines: 1,
        ),
    ],
  );
  final details = pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      for (final (k, v) in rows)
        pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Text('$k: ', style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.grey700)),
            pw.Text(v, style: pw.TextStyle(fontSize: 5.8, fontWeight: pw.FontWeight.bold), maxLines: 1),
          ],
        ),
    ],
  );
  final info = pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [title, pw.SizedBox(height: 3), details]);

  final footer = pw.Container(
    width: w,
    height: 4.5 * PdfPageFormat.mm,
    color: accent,
    padding: const pw.EdgeInsets.symmetric(horizontal: 6),
    alignment: pw.Alignment.center,
    child: pw.Text(
      c.card.number ?? '',
      style: pw.TextStyle(fontSize: 5.5, color: primary, fontWeight: pw.FontWeight.bold),
    ),
  );

  return pw.Container(
    width: w,
    height: h,
    color: PdfColors.white,
    child: pw.Column(
      children: [
        header,
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            child: landscape
                ? pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      ?photo,
                      pw.SizedBox(width: 7),
                      pw.Expanded(child: info),
                      if (qr != null) ...[pw.SizedBox(width: 4), qr],
                    ],
                  )
                : pw.Column(
                    children: [
                      ?photo,
                      pw.SizedBox(height: 3),
                      title,
                      pw.Spacer(),
                      pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pw.Expanded(child: details),
                          ?qr,
                        ],
                      ),
                    ],
                  ),
          ),
        ),
        footer,
      ],
    ),
  );
}

pw.Widget cardBack(CardRender c, double w, double h) {
  final t = c.template;
  final primary = _pdf(t.primary);
  final code = (c.employee.code ?? '').trim();
  final text = t.backText.trim().isNotEmpty
      ? t.backText.trim()
      : 'هذه البطاقة ملك ${c.company.isEmpty ? 'الجهة المصدرة' : c.company}، وهي شخصية ولا يجوز استخدامها لغير حاملها. '
            'في حال العثور عليها يرجى إعادتها إلى قسم تقنية المعلومات أو الموارد البشرية.';
  return pw.Container(
    width: w,
    height: h,
    padding: const pw.EdgeInsets.all(8),
    decoration: pw.BoxDecoration(
      color: PdfColors.white,
      border: pw.Border.all(color: primary, width: 3),
    ),
    child: pw.Column(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        if (c.company.isNotEmpty)
          pw.Text(
            c.company,
            style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold, color: primary),
            maxLines: 1,
          ),
        pw.Text(text, style: const pw.TextStyle(fontSize: 6, lineSpacing: 1.5), textAlign: pw.TextAlign.center),
        if (code.isNotEmpty)
          pw.BarcodeWidget(
            barcode: pw.Barcode.code128(),
            data: code,
            width: w * 0.7,
            height: 8 * PdfPageFormat.mm,
            textStyle: const pw.TextStyle(fontSize: 5.5),
          ),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(c.card.number ?? '', style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.grey700)),
            if (c.card.expiresAt != null)
              pw.Text('صالحة حتى ${_date.format(c.card.expiresAt!)}', style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.grey700)),
          ],
        ),
      ],
    ),
  );
}
