import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/storage/local_store.dart';

/// Where payment requests go and which WhatsApp number vendors talk to
/// (org_settings.accounts_email / whatsapp_number, kept in meta).
abstract final class PaymentSettings {
  static const accountsKey = 'cfg.accounts_email';
  static const whatsappKey = 'cfg.whatsapp_number';
  static String accountsEmail(LocalStore store) => (store.meta(accountsKey) ?? '').trim();
  static String whatsappNumber(LocalStore store) => (store.meta(whatsappKey) ?? '').trim();
}

/// Everything printed on a payment request ("طلب صرف").
class PaymentRequestData {
  const PaymentRequestData({
    required this.number,
    required this.date,
    required this.branch,
    required this.vendorName,
    this.vendorPhone = '',
    required this.requestCode,
    this.employee = '',
    this.department = '',
    required this.lines,
    required this.amount,
    this.currency = '',
    this.invoiceNumber = '',
    this.invoiceDate,
    this.notes = '',
    this.preparedBy = '',
    this.purpose = 'مقابل مشتريات قسم تقنية المعلومات',
    this.requestLabel = 'رقم طلب الموظف',
  });

  /// What the payment is for (one line of the letter to accounting).
  final String purpose;

  /// Label of [requestCode]: the employee request, or the bill's account number.
  final String requestLabel;
  final String number;
  final DateTime date;
  final String branch;
  final String vendorName;
  final String vendorPhone;
  final String requestCode;
  final String employee;
  final String department;
  final List<PaymentLine> lines;
  final double amount;
  final String currency;
  final String invoiceNumber;
  final DateTime? invoiceDate;
  final String notes;
  final String preparedBy;
}

class PaymentLine {
  const PaymentLine(this.description, this.quantity, this.unitPrice, this.total);
  final String description;
  final num quantity;
  final double? unitPrice;
  final double? total;
}

/// An e-mail ready for the person to send (attachments included).
class EmailDraft {
  const EmailDraft({required this.to, required this.subject, required this.html, required this.text, this.attachments = const []});
  final String to;
  final String subject;
  final String html;
  final String text;
  final List<EmailAttachment> attachments;
}

class EmailAttachment {
  const EmailAttachment(this.name, this.bytes, this.mime);
  final String name;
  final Uint8List bytes;
  final String mime;
}

final _d = intl.DateFormat('yyyy/MM/dd');
final _money = intl.NumberFormat('#,##0.00');
String money(double v, [String currency = '']) => '${_money.format(v)}${currency.isEmpty ? '' : ' $currency'}';

const _navy = PdfColor.fromInt(0xFF0F2942);
const _soft = PdfColor.fromInt(0xFFF1F5FA);
const _line = PdfColor.fromInt(0xFFCBD5E1);

/// The payment request form (A4, Arabic). An invoice that is an image is
/// added as a second page so the form stands on its own when printed.
Future<Uint8List> buildPaymentRequestPdf(PaymentRequestData p, {Uint8List? invoiceImage}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
    title: 'طلب صرف ${p.number}',
    author: AppConfig.appName,
  );
  const small = pw.TextStyle(fontSize: 9, color: PdfColors.grey700);

  pw.Widget field(String k, String v) => pw.Expanded(
    child: pw.Container(
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _line)),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(k, style: small),
          pw.Text(v.isEmpty ? '-' : v, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10.5)),
        ],
      ),
    ),
  );

  pw.Widget sign(String role) => pw.Expanded(
    child: pw.Container(
      margin: const pw.EdgeInsets.symmetric(horizontal: 4),
      padding: const pw.EdgeInsets.all(8),
      height: 70,
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _line)),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(role, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
          pw.Text('الاسم: ..................  التوقيع: ..............', style: small),
        ],
      ),
    ),
  );

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      textDirection: pw.TextDirection.rtl,
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: pw.BoxDecoration(color: _navy, borderRadius: pw.BorderRadius.circular(8)),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'نموذج طلب صرف',
                      style: pw.TextStyle(color: PdfColors.white, fontSize: 18, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text(
                      '${OrgSettings.printedHeader} • ${Branches.label(p.branch)}',
                      style: const pw.TextStyle(color: PdfColors.white, fontSize: 9),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      p.number,
                      style: pw.TextStyle(color: PdfColors.white, fontSize: 13, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text(_d.format(p.date), style: const pw.TextStyle(color: PdfColors.white, fontSize: 9)),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            children: [
              field('الجهة الطالبة', 'قسم تقنية المعلومات'),
              field('المستفيد (المورد)', p.vendorName),
              field('هاتف المورد', p.vendorPhone),
            ],
          ),
          pw.Row(
            children: [
              field(p.requestLabel, p.requestCode),
              field('الموظف', [p.employee, p.department].where((x) => x.isNotEmpty).join(' — ')),
              field(
                'فاتورة المورد',
                [p.invoiceNumber, if (p.invoiceDate != null) _d.format(p.invoiceDate!)].where((x) => x.isNotEmpty).join(' — '),
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            headers: const ['#', 'البيان', 'الكمية', 'سعر الوحدة', 'الإجمالي'],
            data: [
              for (var i = 0; i < p.lines.length; i++)
                [
                  '${i + 1}',
                  p.lines[i].description,
                  '${p.lines[i].quantity}',
                  p.lines[i].unitPrice == null ? '-' : money(p.lines[i].unitPrice!),
                  p.lines[i].total == null ? '-' : money(p.lines[i].total!),
                ],
            ],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: _navy),
            cellStyle: const pw.TextStyle(fontSize: 10),
            cellAlignment: pw.Alignment.centerRight,
            columnWidths: {
              0: const pw.FixedColumnWidth(24),
              1: const pw.FlexColumnWidth(5),
              2: const pw.FixedColumnWidth(50),
              3: const pw.FixedColumnWidth(80),
              4: const pw.FixedColumnWidth(90),
            },
            oddRowDecoration: const pw.BoxDecoration(color: _soft),
            border: pw.TableBorder.all(color: _line, width: 0.5),
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(color: _soft, borderRadius: pw.BorderRadius.circular(6)),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('المبلغ المطلوب صرفه', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
                pw.Text(money(p.amount, p.currency), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14)),
              ],
            ),
          ),
          if (p.notes.isNotEmpty) ...[pw.SizedBox(height: 8), pw.Text('ملاحظات: ${p.notes}', style: const pw.TextStyle(fontSize: 10))],
          pw.SizedBox(height: 6),
          pw.Text('مرفق: فاتورة المورد.', style: small),
          pw.Spacer(),
          pw.Row(
            children: [
              sign('أعدّه: ${p.preparedBy.isEmpty ? 'قسم تقنية المعلومات' : p.preparedBy}'),
              sign('مدير تقنية المعلومات'),
              sign('الحسابات'),
              sign('الاعتماد'),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Text('صادر من ${AppConfig.appName} — ${_d.format(DateTime.now())}', style: small, textAlign: pw.TextAlign.center),
        ],
      ),
    ),
  );
  if (invoiceImage != null) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        textDirection: pw.TextDirection.rtl,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text('مرفق طلب الصرف ${p.number}: فاتورة المورد ${p.vendorName}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            pw.Expanded(child: pw.Image(pw.MemoryImage(invoiceImage), fit: pw.BoxFit.contain)),
          ],
        ),
      ),
    );
  }
  return doc.save();
}

/// The e-mail to accounting: a short Arabic letter with the details table.
EmailDraft paymentRequestEmail(PaymentRequestData p, {required String to, required List<EmailAttachment> attachments}) {
  final rows = <(String, String)>[
    ('رقم طلب الصرف', p.number),
    ('التاريخ', _d.format(p.date)),
    ('المستفيد (المورد)', p.vendorName),
    if (p.vendorPhone.isNotEmpty) ('هاتف المورد', p.vendorPhone),
    if (p.requestCode.isNotEmpty && p.requestCode != '-') (p.requestLabel, p.requestCode),
    if (p.employee.isNotEmpty) ('الموظف', [p.employee, p.department].where((x) => x.isNotEmpty).join(' — ')),
    for (final l in p.lines) ('البيان', '${l.description} × ${l.quantity}'),
    if (p.invoiceNumber.isNotEmpty) ('رقم فاتورة المورد', p.invoiceNumber),
    ('المبلغ المطلوب', money(p.amount, p.currency)),
    if (p.notes.isNotEmpty) ('ملاحظات', p.notes),
  ];
  String esc(String v) => const HtmlEscape().convert(v);
  final html = StringBuffer()
    ..write('<div dir="rtl" style="font-family:Tahoma,Arial,sans-serif;font-size:14px">')
    ..write('<p>السادة/ قسم الحسابات المحترمين،</p>')
    ..write('<p>تحية طيبة، نرفق لكم طلب صرف لصالح <b>${esc(p.vendorName)}</b> ${esc(p.purpose)}، ')
    ..write('مع الفاتورة، نرجو التكرم باتخاذ اللازم.</p>')
    ..write('<table cellpadding="6" style="border-collapse:collapse;border:1px solid #cbd5e1">');
  for (final (k, v) in rows) {
    html.write(
      '<tr><td style="background:#f1f5fa;border:1px solid #cbd5e1"><b>${esc(k)}</b></td><td style="border:1px solid #cbd5e1">${esc(v)}</td></tr>',
    );
  }
  html.write(
    '</table><p>مع التحية،<br>${esc(p.preparedBy.isEmpty ? 'قسم تقنية المعلومات' : p.preparedBy)}<br>قسم تقنية المعلومات</p></div>',
  );
  final text = [
    'السادة/ قسم الحسابات المحترمين،',
    'نرفق لكم طلب صرف لصالح ${p.vendorName} ${p.purpose}، مع الفاتورة.',
    '',
    for (final (k, v) in rows) '$k: $v',
    '',
    'مع التحية،',
    p.preparedBy.isEmpty ? 'قسم تقنية المعلومات' : p.preparedBy,
  ].join('\n');
  return EmailDraft(
    to: to,
    subject: 'طلب صرف ${p.number} — ${p.vendorName} — ${money(p.amount, p.currency)}',
    html: html.toString(),
    text: text,
    attachments: attachments,
  );
}

/// The draft as an .eml file marked "unsent", which Outlook (and most desktop
/// mail programs) open as a new message ready to send.
Uint8List buildEml(EmailDraft m, {DateTime? now}) {
  String enc(String v) => '=?UTF-8?B?${base64Encode(utf8.encode(v))}?=';
  String b64(List<int> bytes) {
    final s = base64Encode(bytes);
    final out = StringBuffer();
    for (var i = 0; i < s.length; i += 76) {
      out.write('${s.substring(i, i + 76 > s.length ? s.length : i + 76)}\r\n');
    }
    return out.toString();
  }

  final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final mixed = 'itms-mixed-$stamp';
  final alt = 'itms-alt-$stamp';
  final b = StringBuffer()
    ..write('To: ${m.to}\r\n')
    ..write('Subject: ${enc(m.subject)}\r\n')
    ..write('X-Unsent: 1\r\n')
    ..write('MIME-Version: 1.0\r\n')
    ..write('Content-Type: multipart/mixed; boundary="$mixed"\r\n\r\n')
    ..write('--$mixed\r\n')
    ..write('Content-Type: multipart/alternative; boundary="$alt"\r\n\r\n')
    ..write('--$alt\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n')
    ..write(b64(utf8.encode(m.text)))
    ..write('--$alt\r\nContent-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n')
    ..write(b64(utf8.encode(m.html)))
    ..write('--$alt--\r\n');
  for (final a in m.attachments) {
    b
      ..write('--$mixed\r\n')
      ..write('Content-Type: ${a.mime}; name="${enc(a.name)}"\r\n')
      ..write('Content-Transfer-Encoding: base64\r\n')
      ..write('Content-Disposition: attachment; filename="${enc(a.name)}"\r\n\r\n')
      ..write(b64(a.bytes));
  }
  b.write('--$mixed--\r\n');
  return Uint8List.fromList(utf8.encode(b.toString()));
}

/// Opens the draft in the person's mail program; they only press Send.
/// Desktop: an .eml draft with the attachments (Outlook, Thunderbird, Mail).
/// Phones: the share sheet with the form PDF, subject and recipient filled in.
typedef EmailDraftOpener = Future<void> Function(EmailDraft draft);

final emailDraftOpenerProvider = Provider<EmailDraftOpener>((ref) => openEmailDraft);

Future<void> openEmailDraft(EmailDraft m) async {
  final desktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  if (desktop) {
    final dir = await getTemporaryDirectory();
    final safe = m.subject.split('—').first.trim().replaceAll(RegExp(r'[^\w\-]+'), '_');
    final f = File('${dir.path}${Platform.pathSeparator}$safe.eml');
    await f.writeAsBytes(buildEml(m));
    if (await launchUrl(Uri.file(f.path))) return;
  }
  final pdf = m.attachments.where((a) => a.mime == 'application/pdf').firstOrNull;
  if (pdf != null) {
    await Printing.sharePdf(bytes: pdf.bytes, filename: pdf.name, subject: m.subject, body: m.text, emails: [m.to]);
  } else {
    await launchUrl(Uri(scheme: 'mailto', path: m.to, queryParameters: {'subject': m.subject, 'body': m.text}));
  }
}

/// Opens a WhatsApp chat with the text filled in (when the server has no
/// WhatsApp Business number the person sends it from their own WhatsApp).
typedef UrlOpener = Future<bool> Function(Uri uri);
final urlOpenerProvider = Provider<UrlOpener>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

Uri whatsAppLink(String e164, String text) => Uri.parse('https://wa.me/${e164.replaceAll('+', '')}?text=${Uri.encodeComponent(text)}');
