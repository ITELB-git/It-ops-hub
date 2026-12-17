import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/app_config.dart';
import '../../core/config/org_settings.dart';
import '../../core/org/org_data.dart';
import '../../core/signing/e_signature.dart';
import 'payment_request.dart';

/// The company's own payment request form ("تصديق مالي"), as the accounts
/// department receives it: the company is chosen, the beneficiary account is
/// typed by the requester, and everything else comes from the invoice.

const arabicMonths = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

/// "نوفمبر 2026".
String arabicMonth(DateTime d) => '${arabicMonths[d.month - 1]} ${d.year}';

/// The group companies a form can be issued for (Settings → إعدادات الجهة),
/// or the organisation name when no companies are listed.
Map<String, String> paymentCompanies() {
  final list = OrgData.options('company');
  if (list.isNotEmpty) return list;
  final org = OrgSettings.orgName.trim();
  return org.isEmpty ? const {} : {'': org};
}

/// The company printed on the form: [code] when it is one of the companies,
/// else the only one there is, else ''.
String paymentCompanyName(String? code) {
  final all = paymentCompanies();
  if (code != null && all.containsKey(code)) return all[code]!;
  if (code != null && code.isNotEmpty) {
    final l = OrgData.label('company', code);
    if (l.isNotEmpty && l != code) return l;
  }
  return all.length == 1 ? all.values.first : '';
}

/// A counted noun: one, two, 3–10, 11–99 ("جنيه، جنيهان، جنيهات، جنيهًا").
class _Noun {
  const _Noun(this.one, this.two, this.few, this.many);
  final String one, two, few, many;

  String forCount(int n) {
    final r = n % 100;
    if (r >= 3 && r <= 10) return few;
    if (r >= 11) return many;
    return one;
  }
}

class _Currency {
  const _Currency(this.name, this.unit, this.sub);
  final String name;
  final _Noun unit;
  final _Noun sub;
}

const _currencies = {
  'SDG': _Currency('جنيه سوداني', _Noun('جنيه', 'جنيهان', 'جنيهات', 'جنيهًا'), _Noun('قرش', 'قرشان', 'قروش', 'قرشًا')),
  'EGP': _Currency('جنيه مصري', _Noun('جنيه', 'جنيهان', 'جنيهات', 'جنيهًا'), _Noun('قرش', 'قرشان', 'قروش', 'قرشًا')),
  'USD': _Currency('دولار أمريكي', _Noun('دولار', 'دولاران', 'دولارات', 'دولارًا'), _Noun('سنت', 'سنتان', 'سنتات', 'سنتًا')),
  'EUR': _Currency('يورو', _Noun('يورو', 'يورو', 'يورو', 'يورو'), _Noun('سنت', 'سنتان', 'سنتات', 'سنتًا')),
  'SAR': _Currency('ريال سعودي', _Noun('ريال', 'ريالان', 'ريالات', 'ريالًا'), _Noun('هللة', 'هللتان', 'هللات', 'هللة')),
  'AED': _Currency('درهم إماراتي', _Noun('درهم', 'درهمان', 'دراهم', 'درهمًا'), _Noun('فلس', 'فلسان', 'فلوس', 'فلسًا')),
};

/// ISO code of what was typed as the currency ('sdg', 'جنيه', 'ج.س' → SDG).
String currencyCode(String raw) {
  final v = raw.trim();
  final up = v.toUpperCase();
  if (_currencies.containsKey(up)) return up;
  if (v.isEmpty || v.contains('سودان') || v == 'جنيه' || v.startsWith('ج.س') || v == 'ج س') return 'SDG';
  if (v.contains('مصر')) return 'EGP';
  if (v.contains('دولار') || v == r'$') return 'USD';
  if (v.contains('يورو') || v == '€') return 'EUR';
  if (v.contains('ريال')) return 'SAR';
  if (v.contains('درهم')) return 'AED';
  return up;
}

/// "جنيه سوداني" for SDG; the currency as typed when it is not known.
String currencyName(String raw) => _currencies[currencyCode(raw)]?.name ?? raw.trim();

const _ones = [
  '',
  'واحد',
  'اثنان',
  'ثلاثة',
  'أربعة',
  'خمسة',
  'ستة',
  'سبعة',
  'ثمانية',
  'تسعة',
  'عشرة',
  'أحد عشر',
  'اثنا عشر',
  'ثلاثة عشر',
  'أربعة عشر',
  'خمسة عشر',
  'ستة عشر',
  'سبعة عشر',
  'ثمانية عشر',
  'تسعة عشر',
];
const _tens = ['', '', 'عشرون', 'ثلاثون', 'أربعون', 'خمسون', 'ستون', 'سبعون', 'ثمانون', 'تسعون'];
const _hundreds = ['', 'مائة', 'مائتان', 'ثلاثمائة', 'أربعمائة', 'خمسمائة', 'ستمائة', 'سبعمائة', 'ثمانمائة', 'تسعمائة'];
const _scales = [
  (1000000000, _Noun('مليار', 'ملياران', 'مليارات', 'مليارًا')),
  (1000000, _Noun('مليون', 'مليونان', 'ملايين', 'مليونًا')),
  (1000, _Noun('ألف', 'ألفان', 'آلاف', 'ألفًا')),
];

String _below1000(int n) {
  final parts = <String>[];
  if (n >= 100) parts.add(_hundreds[n ~/ 100]);
  final r = n % 100;
  if (r > 0 && r < 20) parts.add(_ones[r]);
  if (r >= 20) parts.add(r % 10 == 0 ? _tens[r ~/ 10] : '${_ones[r % 10]} و${_tens[r ~/ 10]}');
  return parts.join(' و');
}

String _integerWords(int n) {
  if (n == 0) return 'صفر';
  final parts = <String>[];
  var rest = n;
  for (final (size, noun) in _scales) {
    final k = rest ~/ size;
    rest %= size;
    if (k == 0) continue;
    parts.add(
      k == 1
          ? noun.one
          : k == 2
          ? noun.two
          : '${_below1000(k)} ${rest == 0 && k % 100 >= 11 ? noun.one : noun.forCount(k)}',
    );
  }
  if (rest > 0) parts.add(_below1000(rest));
  return parts.join(' و');
}

String _counted(int n, _Noun noun) => switch (n) {
  1 => '${noun.one} واحد',
  2 => noun.two,
  _ => '${_integerWords(n)} ${noun.forCount(n)}',
};

/// The amount written out in Arabic, as on a cheque:
/// 285364.91 SDG → "مائتان وخمسة وثمانون ألفًا وثلاثمائة وأربعة وستون جنيهًا وواحد وتسعون قرشًا".
String amountInArabicWords(double amount, String currency) {
  final cents = (amount.abs() * 100).round();
  final whole = cents ~/ 100, fraction = cents % 100;
  final c = _currencies[currencyCode(currency)];
  if (c == null) {
    final words = [_integerWords(whole), if (fraction > 0) 'و$fraction/100'].join(' ');
    return currency.trim().isEmpty ? words : '$words ${currency.trim()}';
  }
  if (whole == 0 && fraction == 0) return 'صفر ${c.unit.one}';
  return [if (whole > 0) _counted(whole, c.unit), if (fraction > 0) _counted(fraction, c.sub)].join(' و');
}

/// Refuses a form that would go out without its company or beneficiary account.
void checkFinancialApproval(PaymentRequestData p) {
  if (p.company.trim().isEmpty) {
    throw StateError(
      paymentCompanies().isEmpty ? 'أضف شركات المجموعة من الإعدادات ← إعدادات الجهة' : 'اختر الشركة التي يصدر لها التصديق المالي',
    );
  }
  if (p.beneficiaryAccount.trim().isEmpty) throw StateError('اكتب رقم حساب المستفيد');
}

/// One filled form.
class FinancialApproval {
  const FinancialApproval({
    required this.company,
    required this.date,
    required this.requester,
    required this.amount,
    required this.currency,
    required this.beneficiary,
    required this.account,
    required this.purpose,
    this.attachments = const ['فاتورة'],
    this.reference = '',
    this.signature,
  });

  /// Builds the form from a payment request.
  factory FinancialApproval.of(PaymentRequestData p, {SignatureMark? signature}) => FinancialApproval(
    company: p.company,
    date: p.date,
    requester: p.preparedBy,
    amount: p.amount,
    currency: p.currency,
    beneficiary: p.vendorName,
    account: p.beneficiaryAccount,
    purpose: p.statement,
    attachments: p.attachments,
    reference: p.number,
    signature: signature,
  );

  final String company;
  final DateTime date;
  final String requester;
  final double amount;
  final String currency;
  final String beneficiary;
  final String account;
  final String purpose;
  final List<String> attachments;

  /// The app's request number (PR-YYYY-NNNNN), printed small at the foot.
  final String reference;

  /// The requester's signature, signed on screen or their saved one.
  final SignatureMark? signature;

  String get amountInDigits => '${_digits.format(amount)} ${currencyName(currency)}'.trim();
  String get amountInWords => amountInArabicWords(amount, currency);
}

final _digits = intl.NumberFormat('#,##0.00');
final _date = intl.DateFormat('yyyy/M/d');

/// The forms in the company's layout (Letter, one page each), in order;
/// [invoices] (same order, null where the invoice is not an image) are added
/// after their form.
Future<Uint8List> buildFinancialApprovalPdf(List<FinancialApproval> forms, {List<Uint8List?> invoices = const []}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
    title: forms.length == 1 ? 'تصديق مالي ${forms.first.reference}' : 'التصديقات المالية المجمعة',
    author: AppConfig.appName,
  );
  const base = pw.TextStyle(fontSize: 11, lineSpacing: 3);
  final label = base.copyWith(fontWeight: pw.FontWeight.bold);
  const dots = '................................................................................................';

  pw.Widget line(String k, String v) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 7),
    child: pw.RichText(
      text: pw.TextSpan(
        children: [
          pw.TextSpan(text: '$k : ', style: label),
          pw.TextSpan(text: v.trim().isEmpty ? '.............................................' : v, style: base),
        ],
      ),
    ),
  );

  pw.Widget underlined(String text, double size) => pw.Container(
    padding: const pw.EdgeInsets.only(bottom: 1),
    decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.8))),
    child: pw.Text(
      text,
      style: pw.TextStyle(fontSize: size, fontWeight: pw.FontWeight.bold),
    ),
  );

  pw.Widget signature(String role) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 12),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      children: [
        pw.Text('$role :- ', style: label),
        pw.Text('...........................................................', style: base),
      ],
    ),
  );

  for (var i = 0; i < forms.length; i++) {
    final f = forms[i];
    final attachments = [...f.attachments.where((x) => x.trim().isNotEmpty)];
    final shown = attachments.length < 3 ? 3 : attachments.length;
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.fromLTRB(54, 48, 54, 36),
        textDirection: pw.TextDirection.rtl,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(child: underlined(f.company, 16)),
            pw.SizedBox(height: 6),
            pw.Center(child: underlined('تصديق مالي', 14)),
            pw.SizedBox(height: 18),
            pw.Align(alignment: pw.Alignment.centerLeft, child: line('التاريخ', _date.format(f.date))),
            pw.Row(
              children: [
                pw.Expanded(child: line('اسم مقدم الطلب', f.requester)),
                pw.Expanded(
                  child: f.signature == null
                      ? line('توقيع مقدم الطلب', '.................................')
                      : pw.Row(
                          children: [
                            pw.Text('توقيع مقدم الطلب : ', style: label),
                            pw.Image(pw.MemoryImage(f.signature!.png), height: 34, width: 120, fit: pw.BoxFit.contain),
                          ],
                        ),
                ),
              ],
            ),
            line('المبلغ بالأرقام', f.amountInDigits),
            line('المبلغ بالحروف', f.amountInWords),
            line('اسم المستفيد', f.beneficiary),
            line('رقم حساب المستفيد', f.account),
            line('الغرض', f.purpose),
            pw.SizedBox(height: 4),
            pw.Text('المستندات المرفقة :', style: label),
            for (var n = 0; n < shown; n++)
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 6, right: 8),
                child: pw.Text('${n + 1}/ ${n < attachments.length ? attachments[n] : dots}', style: base),
              ),
            pw.SizedBox(height: 22),
            pw.Text('-' * 110, style: const pw.TextStyle(fontSize: 10), maxLines: 1, overflow: pw.TextOverflow.clip),
            pw.SizedBox(height: 14),
            signature('مدير الادارة'),
            signature('المدير المالي'),
            signature('المدير العام'),
            pw.Spacer(),
            if (f.signature != null)
              pw.Text('توقيع مقدم الطلب: ${f.signature!.stamp}', style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600)),
            if (f.reference.isNotEmpty && f.reference != '—')
              pw.Text('مرجع ${AppConfig.appName}: ${f.reference}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          ],
        ),
      ),
    );
    final image = i < invoices.length ? invoices[i] : null;
    if (image != null) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.letter,
          margin: const pw.EdgeInsets.all(24),
          textDirection: pw.TextDirection.rtl,
          build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text('مرفق: فاتورة ${f.beneficiary}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              pw.Expanded(child: pw.Image(pw.MemoryImage(image), fit: pw.BoxFit.contain)),
            ],
          ),
        ),
      );
    }
  }
  return doc.save();
}
