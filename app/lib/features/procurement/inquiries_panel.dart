import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/signing/e_signature.dart';
import '../../core/signing/signature_field.dart';
import 'application.dart';
import 'domain.dart';
import 'financial_approval_fields.dart';
import 'inquiry.dart';
import 'payment_request.dart';
import 'signers.dart' show StoredImage;
import 'vendor.dart';
import '../../core/i18n/text.dart';

final _t = intl.DateFormat('MM/dd HH:mm');

/// Keeps a phone number like +249... in left-to-right order inside Arabic text.
String ltr(String v) => v.isEmpty ? v : '\u2066$v\u2069';

/// In a request's details: ask registered vendors about the item over
/// WhatsApp, follow their replies and the invoice they send, then prepare
/// the payment request for accounting.
class InquiriesPanel extends ConsumerStatefulWidget {
  const InquiriesPanel({super.key, required this.request, required this.vendors});
  final ItRequest request;
  final List<Vendor> vendors;
  @override
  ConsumerState<InquiriesPanel> createState() => _InquiriesPanelState();
}

class _InquiriesPanelState extends ConsumerState<InquiriesPanel> {
  final _text = TextEditingController();
  String? _textFor; // vendor the suggested text was written for
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final me = ref.watch(sessionProvider);
    final canWrite = me?.canCode('procurement.write') ?? false;
    final a = ref.read(procurementActionsProvider);
    final all = (ref.watch(inquiriesProvider).value ?? const <VendorInquiry>[]).where((q) => q.requestId == r.id).toList()
      ..sort((x, y) => y.createdAt.compareTo(x.createdAt));
    final vendor = widget.vendors.where((v) => v.id == r.vendorId).firstOrNull;
    final wa = vendor == null ? '' : normalizePhone(vendor.whatsapp.isNotEmpty ? vendor.whatsapp : vendor.phone);
    if (vendor != null && _textFor != vendor.id) {
      _textFor = vendor.id;
      _text.text = a.inquiryText(r, vendor);
    }
    final server = ref.read(supabaseProvider) != null;

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF25D366).withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF25D366).withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.chat_rounded, color: Color(0xFF128C7E)),
              SizedBox(width: 8),
              Expanded(
                child: Text('مراسلة المورد عبر واتساب', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final q in all) _InquiryCard(q: q, canWrite: canWrite),
          if (canWrite && r.status.toBuy) ...[
            if (vendor == null)
              const Text('اختر المورد من القائمة أعلاه أولاً', style: TextStyle(color: AppColors.muted))
            else if (wa.isEmpty)
              Text(
                'لا يوجد رقم واتساب للمورد ${vendor.name}: أضفه من تبويب "الموردون" بالصيغة الدولية.',
                style: const TextStyle(color: AppColors.amber, fontWeight: FontWeight.w700),
              )
            else ...[
              TextField(
                controller: _text,
                minLines: 3,
                maxLines: 7,
                decoration: InputDecoration(labelText: tr('نص الرسالة إلى ${vendor.name} (${ltr(wa)})')),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF128C7E)),
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.send_rounded),
                    label: Text(all.isEmpty ? 'إرسال استعلام عبر واتساب' : 'إرسال رسالة أخرى'),
                    onPressed: _busy
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            final q = await runAction(context, () => a.sendInquiry(r, vendor, _text.text));
                            if (mounted) setState(() => _busy = false);
                            if (q != null && context.mounted) {
                              showToast(
                                context,
                                q.manual ? 'فُتح واتساب بالرسالة جاهزة: اضغط إرسال هناك' : 'أُرسلت الرسالة من رقم واتساب الجهة',
                              );
                            }
                          },
                  ),
                  Text(
                    server
                        ? 'تُرسل من رقم واتساب الجهة إن كان مفعّلاً على الخادم، ويظهر رد المورد هنا تلقائياً.'
                        : 'يفتح واتساب على هذا الجهاز بالرسالة جاهزة، وسجّل رد المورد هنا.',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _InquiryCard extends ConsumerWidget {
  const _InquiryCard({required this.q, required this.canWrite});
  final VendorInquiry q;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.read(procurementActionsProvider);
    final v = ref.read(vendorsRepo).byId(q.vendorId);
    final open = q.status != InquiryStatus.closed && q.status != InquiryStatus.unavailable;

    Widget bubble(String text, {required bool mine, DateTime? at, String? media, String? mime}) => Align(
      alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFFDCF8C6) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (media != null) SizedBox(width: 220, child: StoredImage(media, mime: mime, height: 160)),
            if (text.isNotEmpty) Text(text, style: const TextStyle(fontSize: 12.5)),
            if (at != null) Text(_t.format(at), style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          ],
        ),
      ),
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(v?.name ?? 'مورد', style: const TextStyle(fontWeight: FontWeight.w800)),
                Pill(q.status.label, color: q.status.color, icon: q.status.icon),
                if (q.manual) const Pill('من واتساب الجهاز', color: AppColors.muted),
                if (q.paymentNumber != null) Pill('طلب صرف ${q.paymentNumber}', color: AppColors.emerald, icon: Icons.outgoing_mail),
              ],
            ),
            if (q.sendError != null && q.status == InquiryStatus.failed)
              Text(q.sendError!, style: const TextStyle(color: AppColors.rose, fontSize: 12)),
            const SizedBox(height: 6),
            bubble(q.message, mine: true, at: q.sentAt ?? q.createdAt),
            for (final rp in q.replies) bubble(rp.text, mine: false, at: rp.at, media: rp.mediaKey, mime: rp.mime),
            if (q.invoiceKey != null && !q.replies.any((x) => x.mediaKey == q.invoiceKey))
              bubble('الفاتورة', mine: false, media: q.invoiceKey, mime: q.invoiceMime),
            if (canWrite && open) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (q.status != InquiryStatus.available && q.status != InquiryStatus.invoiced)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.check_circle_outline, color: AppColors.emerald),
                      label: const Text('المنتج متوفر'),
                      onPressed: () => _reply(context, ref, InquiryStatus.available),
                    ),
                  if (q.status != InquiryStatus.invoiced)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.remove_shopping_cart_outlined, color: AppColors.rose),
                      label: const Text('غير متوفر'),
                      onPressed: () => _reply(context, ref, InquiryStatus.unavailable),
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.upload_file_rounded),
                    label: Text(q.invoiceKey == null ? 'رفع الفاتورة المرسلة' : 'استبدال الفاتورة'),
                    onPressed: () async {
                      final f = await pickBytes(const ['jpg', 'jpeg', 'png', 'pdf'], title: 'اختر الفاتورة التي أرسلها المورد');
                      if (f == null || !context.mounted) return;
                      await runAction(context, () => a.attachInquiryInvoice(q, f.$1, f.$2), success: 'تم حفظ الفاتورة');
                    },
                  ),
                  if (q.invoiceKey != null)
                    FilledButton.icon(
                      icon: const Icon(Icons.outgoing_mail),
                      label: const Text('تجهيز طلب صرف وإرساله للحسابات'),
                      onPressed: () => showPaymentRequest(context, q.id),
                    ),
                ],
              ),
            ] else if (q.paymentSentAt != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'جُهّز طلب الصرف ${q.paymentNumber ?? ''} إلى ${q.paymentTo ?? ''} — ${_t.format(q.paymentSentAt!)}'
                  '${q.amount == null ? '' : ' — ${money(q.amount!, q.currency)}'}',
                  style: const TextStyle(fontSize: 12, color: AppColors.emerald, fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _reply(BuildContext context, WidgetRef ref, InquiryStatus outcome) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(outcome.label),
        content: TextField(
          controller: c,
          maxLines: 3,
          decoration: InputDecoration(labelText: tr('رد المورد (السعر، مدة التوريد...) — اختياري')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await runAction(
      context,
      () => ref.read(procurementActionsProvider).recordReply(q, outcome, text: c.text),
      success: 'تم تسجيل رد المورد',
    );
  }
}

Future<void> showPaymentRequest(BuildContext context, String inquiryId) => showAdaptiveForm(
  context,
  title: 'طلب صرف لقسم الحسابات',
  builder: (_) => PaymentRequestForm(inquiryId: inquiryId),
);

/// Shows what will be sent (filled in automatically from the invoice) and
/// opens the e-mail to accounting; the person only presses Send.
class PaymentRequestForm extends ConsumerStatefulWidget {
  const PaymentRequestForm({super.key, required this.inquiryId});
  final String inquiryId;
  @override
  ConsumerState<PaymentRequestForm> createState() => _PaymentRequestFormState();
}

class _PaymentRequestFormState extends ConsumerState<PaymentRequestForm> {
  final _amount = TextEditingController();
  final _currency = TextEditingController();
  final _notes = TextEditingController();
  final _account = TextEditingController();
  String? _company;
  final _sig = SignatureFieldController(preferSaved: true);

  @override
  void dispose() {
    _sig.dispose();
    super.dispose();
  }

  String? _filled;
  bool _reading = false;

  void _fill(PaymentRequestData d, VendorInquiry q) {
    final sig = '${q.invoiceKey}|${q.invoiceReading?.hashCode}';
    if (_filled == sig) return;
    _filled = sig;
    if (d.amount > 0) _amount.text = d.amount.toStringAsFixed(2);
    _currency.text = d.currency;
    if (_account.text.isEmpty) _account.text = d.beneficiaryAccount;
    final v = ref.read(vendorsRepo).byId(q.vendorId);
    _company ??= q.paymentCompany ?? v?.paymentCompany;
  }

  @override
  Widget build(BuildContext context) {
    final q = (ref.watch(inquiriesProvider).value ?? const <VendorInquiry>[]).where((x) => x.id == widget.inquiryId).firstOrNull;
    if (q == null) return const EmptyState('الاستفسار غير موجود');
    final a = ref.read(procurementActionsProvider);
    _fill(a.paymentRequestFor(q), q);
    final d = a.paymentRequestFor(
      q,
      amount: double.tryParse(_amount.text.replaceAll(',', '').trim()),
      currency: _currency.text.trim(),
      company: _company,
      account: _account.text,
    );
    final to = PaymentSettings.accountsEmail(ref.watch(storeProvider));
    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (q.invoiceKey != null) SizedBox(width: 170, child: StoredImage(q.invoiceKey!, mime: q.invoiceMime, height: 220)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  kv('إلى', to.isEmpty ? 'لم يُحدد بريد الحسابات (الإعدادات ← إعدادات الجهة)' : to),
                  kv('المستفيد', d.vendorName),
                  kv('هاتف المورد', ltr(d.vendorPhone)),
                  kv('طلب الموظف', d.requestCode),
                  kv('الموظف', [d.employee, d.department].where((x) => x.isNotEmpty).join(' — ')),
                  kv(
                    'فاتورة المورد',
                    [
                      d.invoiceNumber,
                      if (d.invoiceDate != null) intl.DateFormat('yyyy/MM/dd').format(d.invoiceDate!),
                    ].where((x) => x.isNotEmpty).join(' — '),
                  ),
                  const SizedBox(height: 6),
                  for (final l in d.lines)
                    Text(
                      '• ${l.description} × ${l.quantity}${l.total == null ? '' : ' = ${money(l.total!)}'}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (q.invoiceReading == null && ref.read(supabaseProvider) != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: _reading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.document_scanner_outlined),
            label: const Text('قراءة الفاتورة تلقائياً وتعبئة النموذج'),
            onPressed: _reading
                ? null
                : () async {
                    setState(() => _reading = true);
                    final r = await runAction(context, () => a.readInquiryInvoice(q));
                    if (mounted) setState(() => _reading = false);
                    if (r == null && context.mounted) showToast(context, 'القراءة الآلية غير مفعّلة على الخادم: اكتب المبلغ يدوياً');
                  },
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _amount,
                onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr('المبلغ المطلوب صرفه')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _currency,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: tr('العملة')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        FinancialApprovalFields(
          data: d,
          company: _company,
          onCompany: (v) => setState(() => _company = v),
          account: _account,
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 10),
        SignatureField(title: 'توقيع مقدم الطلب', controller: _sig, allowSaved: true, height: 100),
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('ملاحظات للحسابات (اختياري)')),
        ),
        const SizedBox(height: 8),
        const Text(
          'سيُفتح بريد جديد في برنامج البريد لديك موجّه لقسم الحسابات، ومرفق به التصديق المالي (PDF) وفاتورة المورد. راجعه ثم اضغط إرسال.',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(Icons.outgoing_mail),
          label: const Padding(padding: EdgeInsets.all(8), child: Text('تجهيز البريد للحسابات')),
          onPressed: () async {
            final amount = double.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0;
            final n = await runAction(
              context,
              () async => a.sendPaymentRequest(
                q,
                amount: amount,
                currency: _currency.text.trim(),
                notes: _notes.text,
                company: _company,
                account: _account.text,
                signature: await _sig.mark(ref, signer: ref.read(sessionProvider)?.name ?? '', role: SignerRole.requester),
              ),
            );
            if (n != null && context.mounted) {
              showToast(context, 'جُهّز طلب الصرف $n: اضغط إرسال في برنامج البريد');
              Navigator.pop(context);
            }
          },
        ),
      ],
    );
  }
}
