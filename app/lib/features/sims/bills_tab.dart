import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/io/stored_files.dart';
import '../../core/security/rbac.dart';
import '../../core/signing/e_signature.dart';
import '../../core/signing/signature_field.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../procurement/financial_approval_fields.dart';
import '../procurement/payment_request.dart' show PaymentSettings, money;
import 'bills.dart';
import '../../core/i18n/text.dart';

final _fmt = intl.DateFormat('yyyy/MM/dd');
String _monthLabel(DateTime? m) => m == null ? 'شهر غير محدد' : '${intl.DateFormat.MMMM(I18n.lang).format(m)} ${m.year}';

/// Monthly internet and SIM bills: received (uploaded, or by WhatsApp /
/// e-mail from a billing vendor), checked, payment requested, paid.
class BillsView extends ConsumerStatefulWidget {
  const BillsView({super.key});
  @override
  ConsumerState<BillsView> createState() => _BillsViewState();
}

class _BillsViewState extends ConsumerState<BillsView> {
  String _service = 'ALL';
  String _status = 'open';

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final canWrite = ref.watch(sessionProvider)?.can(Permission.toggleSimStatus) ?? false;
    final all = (ref.watch(billsProvider).value ?? const <TelecomBill>[])
        .where((b) => b.branch.isEmpty || inBranch(branch, b.branch))
        .toList();
    // The latest billed month (bills arrive after the month ends).
    final months = all.map((b) => b.month).whereType<DateTime>().toList()..sort();
    final latest = months.lastOrNull;
    final thisMonth = all.where((b) => latest != null && b.month == latest);
    final list =
        all
            .where((b) => _service == 'ALL' || b.service.db == _service)
            .where(
              (b) => switch (_status) {
                'ALL' => true,
                'open' => b.status != BillStatus.paid,
                _ => b.status.db == _status,
              },
            )
            .toList()
          ..sort((a, b) => (b.month ?? DateTime(1900)).compareTo(a.month ?? DateTime(1900)));
    String total(Iterable<TelecomBill> xs) {
      final byCur = <String, double>{};
      for (final b in xs) {
        if (b.amount != null) byCur[b.currency] = (byCur[b.currency] ?? 0) + b.amount!;
      }
      return byCur.isEmpty ? '0' : byCur.entries.map((e) => money(e.value, e.key)).join(' + ');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KpiRow([
          KpiCard(
            label: latest == null ? 'فواتير الشهر' : 'فواتير ${_monthLabel(latest)}',
            value: total(thisMonth),
            sub: '${thisMonth.length} فاتورة',
            icon: Icons.receipt_long,
            color: AppColors.navy,
          ),
          KpiCard(
            label: 'بانتظار المراجعة',
            value: '${all.where((b) => b.status == BillStatus.received).length}',
            icon: Icons.fact_check_outlined,
            color: AppColors.amber,
            onTap: () => setState(() => _status = BillStatus.received.db),
          ),
          KpiCard(
            label: 'بانتظار السداد',
            value: '${all.where((b) => b.status == BillStatus.checked || b.status == BillStatus.paymentRequested).length}',
            sub: total(all.where((b) => b.status == BillStatus.paymentRequested)),
            icon: Icons.payments_outlined,
            color: AppColors.violet,
            onTap: () => setState(() => _status = 'open'),
          ),
          KpiCard(
            label: 'متأخرة عن موعد السداد',
            value: '${all.where((b) => b.isOverdue).length}',
            icon: Icons.alarm,
            color: AppColors.rose,
          ),
        ]),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Select<String>(
              value: _service,
              items: {'ALL': 'الإنترنت والشرائح', for (final s in BillService.values) s.db: s.label},
              onChanged: (v) => setState(() => _service = v),
            ),
            Select<String>(
              value: _status,
              items: {'open': 'غير المدفوعة', 'ALL': 'كل الحالات', for (final s in BillStatus.values) s.db: s.label},
              onChanged: (v) => setState(() => _status = v),
            ),
            if (canWrite)
              FilledButton.icon(onPressed: () => _upload(context), icon: const Icon(Icons.upload_file), label: const Text('رفع فاتورة')),
            if (list.any((b) => b.paymentNumber != null))
              OutlinedButton.icon(
                onPressed: () async {
                  final bytes = await runAction(context, () => ref.read(billActionsProvider).combinedApprovals(list));
                  if (bytes == null) return;
                  await Printing.layoutPdf(
                    onLayout: (_) async => bytes,
                    name: 'التصديقات_المالية_المجمعة.pdf',
                    format: PdfPageFormat.letter,
                  );
                },
                icon: const Icon(Icons.print_outlined),
                label: Text('التصديقات المجمعة (${list.where((b) => b.paymentNumber != null).length})'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'فواتير مزودي الإنترنت وشركات الاتصالات المسجلين كـ"فواتير شهرية" في الموردين تصل هنا تلقائياً من الواتساب أو البريد وتُقرأ، '
          'ثم تراجعها وتُعدّ طلب الصرف لقسم الحسابات.',
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty) const EmptyState('لا توجد فواتير'),
        for (final b in list) _BillCard(bill: b, canWrite: canWrite),
      ],
    );
  }

  Future<void> _upload(BuildContext context) async {
    final f = await pickBytes(const ['pdf', 'jpg', 'jpeg', 'png'], title: 'اختر ملف الفاتورة');
    if (f == null || !context.mounted) return;
    final (fileName, bytes) = f;
    final vendors = billingVendors(ref);
    BillService service = BillService.sims;
    String? vendorId = vendors.firstOrNull?.id;
    String branch = Branches.codes.isEmpty ? '' : Branches.first;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('فاتورة جديدة'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(fileName, style: const TextStyle(color: AppColors.muted)),
                const SizedBox(height: 12),
                SegmentedButton<BillService>(
                  segments: [
                    for (final s in BillService.values.where((s) => s != BillService.other))
                      ButtonSegment(value: s, label: Text(s.label), icon: Icon(s.icon)),
                  ],
                  selected: {service},
                  onSelectionChanged: (v) => set(() => service = v.first),
                ),
                const SizedBox(height: 12),
                Select<String?>(
                  label: 'الجهة المصدرة',
                  width: null,
                  value: vendorId,
                  items: {null: 'غير محددة (تُقرأ من الفاتورة)', for (final v in vendors) v.id: v.name},
                  onChanged: (v) => set(() => vendorId = v),
                ),
                if (Branches.codes.length > 1) ...[
                  const SizedBox(height: 12),
                  Select<String>(
                    label: 'الفرع',
                    width: null,
                    value: branch,
                    items: {for (final c in Branches.codes) c: Branches.label(c)},
                    onChanged: (v) => set(() => branch = v),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تسجيل وقراءة')),
          ],
        ),
      ),
    );
    if (go != true || !context.mounted) return;
    final a = ref.read(billActionsProvider);
    final bill = await runAction(
      context,
      () => a.upload(fileName: fileName, bytes: bytes, service: service, vendorId: vendorId, branch: branch),
    );
    if (bill == null || !context.mounted) return;
    final read = await runAction(context, () => a.read(bill));
    if (!context.mounted) return;
    showToast(context, read == true ? 'سُجلت الفاتورة وقُرئت. راجع المبلغ والشهر' : 'سُجلت الفاتورة. أدخل المبلغ والشهر');
    final fresh = ref.read(billsRepo).byId(bill.id);
    if (fresh != null && context.mounted) openBillForm(context, fresh);
  }
}

class _BillCard extends ConsumerWidget {
  const _BillCard({required this.bill, required this.canWrite});
  final TelecomBill bill;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = bill;
    final a = ref.read(billActionsProvider);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: b.isOverdue ? AppColors.rose.withValues(alpha: 0.5) : AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.sky.withValues(alpha: 0.12),
                  child: Icon(b.service.icon, color: AppColors.sky),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${b.issuer} — ${_monthLabel(b.month)}',
                        style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Pill(b.status.label, color: b.status.color),
                          Pill(b.service.label, color: AppColors.navy, icon: b.service.icon),
                          Pill(b.source.label, color: AppColors.muted, icon: b.source.icon),
                          if (b.isOverdue) const Pill('تجاوزت موعد السداد', color: AppColors.rose, icon: Icons.alarm),
                          if (b.paymentNumber != null) Pill('طلب صرف ${b.paymentNumber}', color: AppColors.violet),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (b.accountRef.isNotEmpty) 'الحساب \u2066${b.accountRef}\u2069',
                          if (b.billNumber.isNotEmpty) 'فاتورة \u2066${b.billNumber}\u2069',
                          if (b.due != null) 'السداد قبل ${_fmt.format(b.due!)}',
                          if (b.branch.isNotEmpty) Branches.label(b.branch),
                        ].join(' • '),
                        style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                      ),
                      if (b.notes.isNotEmpty) Text(b.notes, style: const TextStyle(fontSize: 11.5)),
                    ],
                  ),
                ),
                Text(
                  b.amount == null ? '—' : '\u2066${money(b.amount!, b.currency)}\u2069',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.navy),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                if (b.fileKey != null)
                  TextButton.icon(
                    onPressed: () => showBillFile(context, b),
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('الفاتورة'),
                  ),
                if (canWrite && b.status != BillStatus.paid)
                  OutlinedButton.icon(
                    onPressed: () => openBillForm(context, b),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: Text(b.status == BillStatus.received ? 'مراجعة' : 'تعديل'),
                  ),
                if (canWrite && (b.status == BillStatus.checked || b.status == BillStatus.paymentRequested))
                  FilledButton.icon(
                    onPressed: () => openBillPayment(context, b),
                    icon: const Icon(Icons.outgoing_mail),
                    label: Text(b.status == BillStatus.paymentRequested ? 'إعادة فتح طلب الصرف' : 'طلب صرف للحسابات'),
                  ),
                if (canWrite && b.status == BillStatus.paymentRequested)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                    onPressed: () => runAction(context, () => a.markPaid(b), success: 'سُجلت الفاتورة مدفوعة'),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('تم السداد'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showBillFile(BuildContext context, TelecomBill b) => showDialog<void>(
  context: context,
  builder: (ctx) => Consumer(
    builder: (ctx, ref, _) {
      final file = ref.watch(storedFileProvider(b.fileKey!));
      final isImage = (b.fileMime ?? '').startsWith('image/');
      return AlertDialog(
        title: Text('${b.issuer} — ${_monthLabel(b.month)}'),
        content: SizedBox(
          width: 520,
          child: file.when(
            data: (bytes) => bytes == null
                ? const Text('تعذر تحميل الملف')
                : isImage
                ? InteractiveViewer(child: Image.memory(bytes))
                : Text('ملف PDF (${(bytes.length / 1024).round()} KB). يُرفق مع طلب الصرف.'),
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('$e'),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      );
    },
  ),
);

/// The company form for a bill: choose the company, check the account, send.
Future<void> openBillPayment(BuildContext context, TelecomBill b) =>
    showAdaptiveForm<void>(context, title: 'طلب صرف — ${b.issuer}', builder: (_) => _BillPayment(b));

class _BillPayment extends ConsumerStatefulWidget {
  const _BillPayment(this.bill);
  final TelecomBill bill;
  @override
  ConsumerState<_BillPayment> createState() => _BillPaymentState();
}

class _BillPaymentState extends ConsumerState<_BillPayment> {
  late final _a = ref.read(billActionsProvider);
  late final _first = _a.paymentRequestFor(widget.bill);
  late final _account = TextEditingController(text: _first.beneficiaryAccount);
  late String? _company = widget.bill.paymentCompany;
  final _sig = SignatureFieldController(preferSaved: true);

  @override
  void dispose() {
    _sig.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.bill;
    final d = _a.paymentRequestFor(b, company: _company, account: _account.text);
    final to = PaymentSettings.accountsEmail(ref.watch(storeProvider));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'إلى: ${to.isEmpty ? 'لم يُحدد بريد الحسابات (الإعدادات ← إعدادات الجهة)' : to}',
          style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
        ),
        const SizedBox(height: 10),
        FinancialApprovalFields(
          data: d,
          company: _company,
          onCompany: (v) => setState(() => _company = v),
          account: _account,
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 10),
        SignatureField(title: 'توقيع مقدم الطلب', controller: _sig, allowSaved: true, height: 100),
        const SizedBox(height: 8),
        const Text(
          'سيُفتح بريد جديد موجّه لقسم الحسابات ومرفق به التصديق المالي (PDF) والفاتورة. راجعه ثم اضغط إرسال.',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(Icons.outgoing_mail),
          label: const Padding(padding: EdgeInsets.all(8), child: Text('تجهيز البريد للحسابات')),
          onPressed: () async {
            final me = ref.read(sessionProvider);
            final n = await runAction(context, () async {
              final sig = await _sig.mark(ref, signer: me?.name ?? '', role: SignerRole.requester);
              return _a.requestPayment(b, company: _company, account: _account.text, signature: sig);
            });
            if (n != null && context.mounted) {
              showToast(context, 'طلب الصرف $n جاهز في برنامج البريد. اضغط إرسال فقط');
              Navigator.pop(context);
            }
          },
        ),
      ],
    );
  }
}

Future<void> openBillForm(BuildContext context, TelecomBill b) =>
    showAdaptiveForm<void>(context, title: 'مراجعة الفاتورة — ${b.issuer}', builder: (_) => _BillForm(b));

class _BillForm extends ConsumerStatefulWidget {
  const _BillForm(this.bill);
  final TelecomBill bill;
  @override
  ConsumerState<_BillForm> createState() => _BillFormState();
}

class _BillFormState extends ConsumerState<_BillForm> {
  late final b = widget.bill;
  late final _amount = TextEditingController(text: b.amount == null ? '' : money(b.amount!).replaceAll(',', ''));
  late final _currency = TextEditingController(text: b.currency);
  late final _account = TextEditingController(text: b.accountRef);
  late final _number = TextEditingController(text: b.billNumber);
  late final _notes = TextEditingController(text: b.notes);
  late DateTime? _month = b.month;
  late DateTime? _due = b.due;
  late String? _vendor = b.vendorId;
  late BillService _service = b.service;
  late String _provider = b.provider;

  TelecomBill _edited() => TelecomBill(
    id: b.id,
    service: _service,
    vendorId: _vendor,
    provider: _provider,
    accountRef: _account.text.trim(),
    billNumber: _number.text.trim(),
    branch: b.branch,
    month: _month,
    amount: double.tryParse(_amount.text.trim().replaceAll(',', '')),
    currency: _currency.text.trim(),
    due: _due,
    status: b.status,
    source: b.source,
    fileKey: b.fileKey,
    fileMime: b.fileMime,
    fileSha256: b.fileSha256,
    reading: b.reading,
    paymentNumber: b.paymentNumber,
    paymentRequestedAt: b.paymentRequestedAt,
    paymentTo: b.paymentTo,
    paidAt: b.paidAt,
    notes: _notes.text.trim(),
  );

  @override
  Widget build(BuildContext context) {
    final vendors = billingVendors(ref);
    final r = b.reading;
    final lines = (r?['lines'] as List?) ?? const [];
    final now = DateTime.now();
    final months = [for (var i = -12; i <= 1; i++) DateTime(now.year, now.month + i)];
    if (_month != null && !months.contains(_month)) months.add(_month!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r != null)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: AppColors.sky.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
            child: Text(
              'قُرئت الفاتورة تلقائياً${r['issuer_name'] == null ? '' : ' (${r['issuer_name']})'}'
              '${(r['low_confidence_fields'] as List?)?.isNotEmpty == true ? '. تحقق من: ${(r['low_confidence_fields'] as List).join('، ')}' : ''}',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        const SizedBox(height: 12),
        SegmentedButton<BillService>(
          segments: [for (final s in BillService.values) ButtonSegment(value: s, label: Text(s.label))],
          selected: {_service},
          onSelectionChanged: (v) => setState(() => _service = v.first),
        ),
        const SizedBox(height: 12),
        Select<String?>(
          label: 'الجهة المصدرة',
          width: null,
          value: vendors.any((v) => v.id == _vendor) ? _vendor : null,
          items: {null: '— غير محددة —', for (final v in vendors) v.id: v.name},
          onChanged: (v) => setState(() => _vendor = v),
        ),
        if (_service == BillService.sims) ...[
          const SizedBox(height: 12),
          Select<String>(
            label: 'شركة الاتصالات',
            width: null,
            value: OrgSettings.simProviders.containsKey(_provider) ? _provider : '',
            items: {'': '—', ...OrgSettings.simProviders},
            onChanged: (v) => setState(() => _provider = v),
          ),
        ],
        const SizedBox(height: 12),
        Select<DateTime?>(
          label: 'شهر الفاتورة *',
          width: null,
          value: _month,
          items: {null: 'اختر الشهر', for (final m in months.reversed) m: _monthLabel(m)},
          onChanged: (v) => setState(() => _month = v),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr('المبلغ المستحق *')),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 110,
              child: TextField(
                controller: _currency,
                decoration: InputDecoration(labelText: tr('العملة')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _account,
                decoration: InputDecoration(labelText: tr('رقم الحساب / العقد')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _number,
                decoration: InputDecoration(labelText: tr('رقم الفاتورة')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () async {
            final d = await showDatePicker(
              context: context,
              initialDate: _due ?? DateTime.now(),
              firstDate: DateTime(2020),
              lastDate: DateTime(2040),
            );
            if (d != null) setState(() => _due = d);
          },
          icon: const Icon(Icons.event),
          label: Text('آخر موعد للسداد: ${_due == null ? '-' : _fmt.format(_due!)}'),
        ),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text('البنود المقروءة', style: TextStyle(fontWeight: FontWeight.w800)),
          for (final x in lines.take(30))
            if (x is Map)
              Text(
                '• \u2066${x['line'] ?? ''}\u2069 ${x['package'] ?? ''}: \u2066${x['amount'] ?? ''}\u2069',
                style: const TextStyle(fontSize: 12),
              ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('ملاحظات / سبب الاعتراض')),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: [
            if (b.fileKey != null && ref.read(supabaseProvider) != null)
              TextButton.icon(
                onPressed: () async {
                  final ok = await runAction(context, () => ref.read(billActionsProvider).read(b));
                  if (ok == true && context.mounted) {
                    Navigator.pop(context);
                    final fresh = ref.read(billsRepo).byId(b.id);
                    if (fresh != null) openBillForm(context, fresh);
                  }
                },
                icon: const Icon(Icons.auto_awesome),
                label: const Text('إعادة القراءة'),
              ),
            TextButton(
              onPressed: () async {
                final ok = await runAction(context, () async {
                  await ref.read(billActionsProvider).dispute(_edited(), _notes.text);
                  return true;
                }, success: 'سُجل الاعتراض');
                if (ok == true && context.mounted) Navigator.pop(context);
              },
              child: const Text('اعتراض', style: TextStyle(color: AppColors.rose)),
            ),
            FilledButton(
              onPressed: () async {
                final ok = await runAction(context, () async {
                  await ref.read(billActionsProvider).check(_edited());
                  return true;
                }, success: 'تمت مراجعة الفاتورة');
                if (ok == true && context.mounted) Navigator.pop(context);
              },
              child: const Padding(padding: EdgeInsets.all(8), child: Text('اعتماد المبلغ')),
            ),
          ],
        ),
      ],
    );
  }
}
