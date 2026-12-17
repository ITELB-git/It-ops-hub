import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/features/procurement/financial_approval.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('amount in Arabic words, as on the company form', () {
    expect(amountInArabicWords(285364.91, 'SDG'), 'مائتان وخمسة وثمانون ألفًا وثلاثمائة وأربعة وستون جنيهًا وواحد وتسعون قرشًا');
    expect(amountInArabicWords(1, 'SDG'), 'جنيه واحد');
    expect(amountInArabicWords(2, 'sdg'), 'جنيهان');
    expect(amountInArabicWords(7, 'جنيه'), 'سبعة جنيهات');
    expect(amountInArabicWords(1000, 'SDG'), 'ألف جنيه');
    expect(amountInArabicWords(2500, 'USD'), 'ألفان وخمسمائة دولار');
    expect(amountInArabicWords(13000, 'SDG'), 'ثلاثة عشر ألف جنيه');
    expect(amountInArabicWords(15250, 'SDG'), 'خمسة عشر ألفًا ومائتان وخمسون جنيهًا');
    expect(amountInArabicWords(3000000.5, 'SDG'), 'ثلاثة ملايين جنيه وخمسون قرشًا');
    expect(amountInArabicWords(0.25, 'USD'), 'خمسة وعشرون سنتًا');
    expect(currencyName('sdg'), 'جنيه سوداني');
    expect(currencyCode('جنيه سوداني'), 'SDG');
    expect(arabicMonth(DateTime(2026, 11)), 'نوفمبر 2026');
  });

  test('company form PDF', () async {
    final f = FinancialApproval(
      company: 'الشركة التجريبية للتجارة',
      date: DateTime(2026, 12, 3),
      requester: 'موظف تقنية تجريبي',
      amount: 285364.91,
      currency: 'SDG',
      beneficiary: 'مزود الإنترنت التجريبي',
      account: '0000111122223333 – البنك التجريبي',
      purpose: 'عبارة عن فاتورة إنترنت الشركة لشهر نوفمبر 2026',
      reference: 'PR-2026-00001',
    );
    final pdf = await buildFinancialApprovalPdf([f, f]);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    final out = Platform.environment['APPROVAL_PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(pdf);
  });
}
