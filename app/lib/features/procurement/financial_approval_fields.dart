import 'package:flutter/material.dart' hide Text;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'financial_approval.dart';
import 'payment_request.dart';
import '../../core/i18n/text.dart';

/// What the requester fills on the company form: the company, and the
/// beneficiary account. Everything else shown here comes from the invoice.
class FinancialApprovalFields extends StatelessWidget {
  const FinancialApprovalFields({
    super.key,
    required this.data,
    required this.company,
    required this.onCompany,
    required this.account,
    this.onChanged,
  });

  /// The request as it will be printed (for the preview of the filled lines).
  final PaymentRequestData data;
  final String? company;
  final ValueChanged<String> onCompany;
  final TextEditingController account;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final companies = paymentCompanies();
    final f = FinancialApproval.of(data);
    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.request_quote_outlined, size: 18, color: AppColors.sky),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('التصديق المالي (نموذج الشركة)', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              TextButton.icon(
                onPressed: () => previewFinancialApproval(data),
                icon: const Icon(Icons.visibility_outlined, size: 18),
                label: const Text('معاينة'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (companies.isEmpty)
            const Text(
              'أضف شركات المجموعة من الإعدادات ← إعدادات الجهة لتظهر هنا.',
              style: TextStyle(color: AppColors.rose, fontSize: 12.5),
            )
          else
            Select<String>(
              label: 'الشركة',
              width: null,
              value: companies.containsKey(company) ? company! : (companies.length == 1 ? companies.keys.first : ''),
              items: {if (!companies.containsKey(company) && companies.length > 1) '': 'اختر الشركة', ...companies},
              onChanged: onCompany,
            ),
          const SizedBox(height: 10),
          TextField(
            controller: account,
            onChanged: (_) => onChanged?.call(),
            decoration: InputDecoration(
              labelText: tr('رقم حساب المستفيد'),
              hintText: tr('رقم الحساب – اسم البنك، أو طريقة السداد'),
              helperText: tr('يُحفظ للمورد ويُعبأ تلقائياً في الطلب القادم'),
            ),
          ),
          const SizedBox(height: 10),
          kv('المبلغ بالأرقام', f.amountInDigits),
          kv('المبلغ بالحروف', f.amountInWords),
          kv('اسم المستفيد', f.beneficiary),
          kv('الغرض', f.purpose),
          kv('المرفقات', [for (var i = 0; i < f.attachments.length; i++) '${i + 1}/ ${f.attachments[i]}'].join('   ')),
        ],
      ),
    );
  }
}

/// Opens the filled form in the print preview.
Future<void> previewFinancialApproval(PaymentRequestData data) async {
  final bytes = await buildFinancialApprovalPdf([FinancialApproval.of(data)]);
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'تصديق_مالي.pdf', format: PdfPageFormat.letter);
}
