import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/io/stored_files.dart';
import '../../core/org/org_data.dart';
import '../../core/security/rbac.dart';
import '../../core/signing/e_signature.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';
import '../procurement/application.dart' show rememberPaymentDetails;
import '../procurement/financial_approval.dart';
import '../procurement/payment_request.dart';
import '../procurement/vendor.dart';

enum BillService {
  internet('internet', 'إنترنت', Icons.router_outlined),
  sims('sims', 'شرائح واتصالات', Icons.sim_card_outlined),
  other('other', 'أخرى', Icons.receipt_long_outlined);

  const BillService(this.db, this.label, this.icon);
  final String db;
  final String label;
  final IconData icon;
  static BillService parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => other);
}

enum BillStatus {
  received('received', 'وصلت — بانتظار المراجعة', AppColors.amber),
  checked('checked', 'مُراجعة — جاهزة لطلب الصرف', AppColors.sky),
  paymentRequested('payment_requested', 'أُرسل طلب الصرف', AppColors.violet),
  paid('paid', 'مدفوعة', AppColors.emerald),
  disputed('disputed', 'معترض عليها', AppColors.rose);

  const BillStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static BillStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => received);
}

enum BillSource {
  upload('upload', 'رُفعت يدوياً', Icons.upload_file),
  email('email', 'وصلت بالبريد', Icons.alternate_email),
  whatsapp('whatsapp', 'وصلت بالواتساب', Icons.chat_outlined);

  const BillSource(this.db, this.label, this.icon);
  final String db;
  final String label;
  final IconData icon;
  static BillSource parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => upload);
}

/// A monthly internet / SIM bill (server `telecom_bills`).
class TelecomBill implements Entity {
  TelecomBill({
    required this.id,
    this.service = BillService.sims,
    this.vendorId,
    this.provider = '',
    this.accountRef = '',
    this.billNumber = '',
    this.branch = '',
    this.month,
    this.amount,
    this.currency = '',
    this.due,
    this.status = BillStatus.received,
    this.source = BillSource.upload,
    this.fileKey,
    this.fileMime,
    this.fileSha256,
    this.reading,
    this.paymentNumber,
    this.paymentRequestedAt,
    this.paymentTo,
    this.paidAt,
    this.notes = '',
    this.paymentCompany,
    this.paymentAccount,
  });

  @override
  final String id;
  final BillService service;
  final String? vendorId;
  final String provider; // lookup sim_provider code (telecom company)
  final String accountRef;
  final String billNumber;
  final String branch;
  final DateTime? month; // first day of the billed month
  final double? amount;
  final String currency;
  final DateTime? due;
  final BillStatus status;
  final BillSource source;
  final String? fileKey;
  final String? fileMime;
  final String? fileSha256;
  final Map<String, dynamic>? reading;
  final String? paymentNumber;
  final DateTime? paymentRequestedAt;
  final String? paymentTo;
  final DateTime? paidAt;
  final String notes;
  final String? paymentCompany; // lookup 'company' code printed on the form
  final String? paymentAccount; // beneficiary account printed on the form

  /// Who issued it: the vendor, else the telecom company, else what was read.
  String get issuer {
    final v = vendorId == null ? '' : OrgData.vendorName(vendorId);
    if (v.isNotEmpty) return v;
    if (provider.isNotEmpty) return OrgData.label('sim_provider', provider);
    return '${reading?['issuer_name'] ?? ''}'.trim().isEmpty ? 'جهة غير محددة' : '${reading!['issuer_name']}';
  }

  bool get isOverdue {
    if (due == null || status == BillStatus.paid) return false;
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day).isAfter(due!);
  }

  static DateTime? _day(Map<String, dynamic> j, String k) {
    final v = DateTime.tryParse(s(j, k));
    return v == null ? null : DateTime(v.year, v.month, v.day);
  }

  static String? _date(DateTime? d) =>
      d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  factory TelecomBill.fromJson(Map<String, dynamic> j) => TelecomBill(
    id: s(j, 'id'),
    service: BillService.parse(sn(j, 'service')),
    vendorId: sn(j, 'vendor_id'),
    provider: s(j, 'provider_code'),
    accountRef: s(j, 'account_ref'),
    billNumber: s(j, 'bill_number'),
    branch: sn(j, 'site_id') == null ? '' : OrgData.siteCodeOf(sn(j, 'site_id')),
    month: _day(j, 'period_month'),
    amount: j['amount'] == null ? null : double.tryParse('${j['amount']}'),
    currency: s(j, 'currency'),
    due: _day(j, 'due_date'),
    status: BillStatus.parse(sn(j, 'status')),
    source: BillSource.parse(sn(j, 'source')),
    fileKey: sn(j, 'file_key'),
    fileMime: sn(j, 'file_mime'),
    fileSha256: sn(j, 'file_sha256'),
    reading: j['extracted_json'] is Map ? Map<String, dynamic>.from(j['extracted_json'] as Map) : null,
    paymentNumber: sn(j, 'payment_request_number'),
    paymentRequestedAt: dt(j, 'payment_requested_at'),
    paymentTo: sn(j, 'payment_request_to'),
    paidAt: dt(j, 'paid_at'),
    notes: s(j, 'notes'),
    paymentCompany: sn(j, 'payment_company'),
    paymentAccount: sn(j, 'payment_account'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'service': service.db,
    'vendor_id': vendorId,
    'provider_code': provider.isEmpty ? null : provider,
    'account_ref': accountRef.isEmpty ? null : accountRef,
    'bill_number': billNumber.isEmpty ? null : billNumber,
    'site_id': branch.isEmpty ? null : OrgData.siteIdOf(branch),
    'period_month': _date(month == null ? null : DateTime(month!.year, month!.month)),
    'amount': amount,
    'currency': currency.trim().isEmpty ? null : currency.trim().toUpperCase(),
    'due_date': _date(due),
    'status': status.db,
    'source': source.db,
    'file_key': fileKey,
    'file_mime': fileMime,
    'file_sha256': fileSha256,
    'extracted_json': reading,
    'payment_request_number': paymentNumber,
    'payment_requested_at': paymentRequestedAt?.toUtc().toIso8601String(),
    'payment_request_to': paymentTo,
    'paid_at': paidAt?.toUtc().toIso8601String(),
    'notes': notes.isEmpty ? null : notes,
    'payment_company': paymentCompany,
    'payment_account': paymentAccount,
  };

  TelecomBill copyWith({
    BillService? service,
    String? vendorId,
    String? provider,
    String? accountRef,
    String? billNumber,
    String? branch,
    DateTime? month,
    double? amount,
    String? currency,
    DateTime? due,
    BillStatus? status,
    Map<String, dynamic>? reading,
    String? paymentNumber,
    DateTime? paymentRequestedAt,
    String? paymentTo,
    DateTime? paidAt,
    String? notes,
    String? paymentCompany,
    String? paymentAccount,
  }) => TelecomBill(
    id: id,
    service: service ?? this.service,
    vendorId: vendorId ?? this.vendorId,
    provider: provider ?? this.provider,
    accountRef: accountRef ?? this.accountRef,
    billNumber: billNumber ?? this.billNumber,
    branch: branch ?? this.branch,
    month: month ?? this.month,
    amount: amount ?? this.amount,
    currency: currency ?? this.currency,
    due: due ?? this.due,
    status: status ?? this.status,
    source: source,
    fileKey: fileKey,
    fileMime: fileMime,
    fileSha256: fileSha256,
    reading: reading ?? this.reading,
    paymentNumber: paymentNumber ?? this.paymentNumber,
    paymentRequestedAt: paymentRequestedAt ?? this.paymentRequestedAt,
    paymentTo: paymentTo ?? this.paymentTo,
    paidAt: paidAt ?? this.paidAt,
    notes: notes ?? this.notes,
    paymentCompany: paymentCompany ?? this.paymentCompany,
    paymentAccount: paymentAccount ?? this.paymentAccount,
  );

  /// Fills the empty fields from what was read on the bill.
  TelecomBill withReading(Map<String, dynamic> x) {
    final m = RegExp(r'^(\d{4})-(\d{2})').firstMatch('${x['billing_month'] ?? ''}');
    final total = (x['total_due'] as num?)?.toDouble();
    final cur = '${x['currency'] ?? ''}'.trim().toUpperCase();
    return copyWith(
      reading: x,
      amount: amount ?? (total != null && total > 0 ? total : null),
      currency: currency.isEmpty && RegExp(r'^[A-Z]{3}$').hasMatch(cur) ? cur : null,
      billNumber: billNumber.isEmpty && '${x['bill_number'] ?? ''}'.trim().isNotEmpty ? '${x['bill_number']}'.trim() : null,
      accountRef: accountRef.isEmpty && '${x['account_number'] ?? ''}'.trim().isNotEmpty ? '${x['account_number']}'.trim() : null,
      month: month ?? (m == null ? null : DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!))),
      due: due ?? DateTime.tryParse('${x['due_date'] ?? ''}'),
    );
  }
}

final billsRepo = Provider((ref) => Repository<TelecomBill>(ref.watch(storeProvider), 'telecom_bills', TelecomBill.fromJson));
final billsProvider = StreamProvider((ref) => ref.watch(billsRepo).watch());

/// Use cases for the monthly bills: sims.write to register, check and request
/// payment (the database applies the same rule, migration 000011).
class BillActions {
  BillActions(this.ref);
  final Ref ref;

  Future<String> _need(String what) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.can(Permission.toggleSimStatus)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
      throw AccessDenied('⛔ لا تملك صلاحية: $what');
    }
    return u.id;
  }

  Future<void> _log(String action, String detail) => ref.read(auditServiceProvider).log(ref.read(sessionProvider), action, detail);

  /// Registers a bill from a file the person picked (scan, photo or PDF).
  Future<TelecomBill> upload({
    required String fileName,
    required Uint8List bytes,
    BillService service = BillService.sims,
    String? vendorId,
    String provider = '',
    String branch = '',
  }) async {
    await _need('تسجيل الفواتير الشهرية');
    if (bytes.length > 20 * 1024 * 1024) throw StateError('حجم الملف أكبر من 20 ميجابايت');
    final sha = crypto.sha256.convert(bytes).toString();
    final repo = ref.read(billsRepo);
    final dup = repo.list().where((b) => b.fileSha256 == sha).firstOrNull;
    if (dup != null) throw StateError('هذه الفاتورة مسجلة من قبل (${dup.issuer})');
    final id = newId();
    final mime = StoredFiles.mimeOf(fileName);
    final key = 'bills/$id/bill-${sha.substring(0, 12)}.${StoredFiles.extOf(mime)}';
    await ref.read(storedFilesProvider).put(key, bytes, mime);
    final bill = TelecomBill(
      id: id,
      service: service,
      vendorId: vendorId,
      provider: provider,
      branch: branch,
      fileKey: key,
      fileMime: mime,
      fileSha256: sha,
    );
    repo.save(bill);
    await _log('تسجيل فاتورة شهرية', '${bill.service.label} — ${bill.issuer}');
    return bill;
  }

  /// Reads the bill with the server (Claude) and fills the empty fields.
  /// Returns false when reading isn't available (standalone or not set up).
  Future<bool> read(TelecomBill b) async {
    await _need('قراءة الفواتير');
    final c = ref.read(supabaseProvider);
    if (c == null || b.fileKey == null) return false;
    try {
      final res = await c.functions.invoke('bills', body: {'bill_id': b.id});
      final x = (res.data as Map?)?['extracted'];
      if (x is Map) ref.read(billsRepo).save(b.withReading(Map<String, dynamic>.from(x)));
      return true;
    } on FunctionException catch (e) {
      if (e.status == 501) return false;
      final d = e.details;
      throw StateError(d is Map && d['error'] != null ? '${d['error']}' : 'تعذرت قراءة الفاتورة (${e.status})');
    }
  }

  /// The person confirms the amounts (after reading or typing them).
  Future<TelecomBill> check(TelecomBill b) async {
    await _need('مراجعة الفواتير');
    if (b.amount == null || b.amount! <= 0) throw StateError('اكتب مبلغ الفاتورة');
    if (b.month == null) throw StateError('حدد شهر الفاتورة');
    final next = b.copyWith(status: b.status == BillStatus.received || b.status == BillStatus.disputed ? BillStatus.checked : null);
    ref.read(billsRepo).save(next);
    await _log('مراجعة فاتورة شهرية', '${b.issuer} — ${money(b.amount!, b.currency)}');
    return next;
  }

  Future<void> dispute(TelecomBill b, String reason) async {
    await _need('الاعتراض على الفواتير');
    if (reason.trim().isEmpty) throw StateError('اكتب سبب الاعتراض');
    ref.read(billsRepo).save(b.copyWith(status: BillStatus.disputed, notes: reason.trim()));
    await _log('اعتراض على فاتورة', '${b.issuer}: ${reason.trim()}');
  }

  Future<void> markPaid(TelecomBill b) async {
    await _need('تسجيل سداد الفواتير');
    ref.read(billsRepo).save(b.copyWith(status: BillStatus.paid, paidAt: DateTime.now()));
    await _log('سداد فاتورة', '${b.issuer} — ${b.paymentNumber ?? ''}');
  }

  /// What the payment request will say.
  PaymentRequestData paymentRequestFor(TelecomBill b, {String number = '—', String? company, String? account, DateTime? date}) {
    final v = b.vendorId == null ? null : ref.read(vendorsRepo).byId(b.vendorId!);
    final last = _lastPaid(b);
    final short = b.provider.isNotEmpty ? OrgData.label('sim_provider', b.provider) : b.issuer;
    final month = b.month == null ? '' : '${b.month!.year}/${b.month!.month.toString().padLeft(2, '0')}';
    final lines = <PaymentLine>[
      for (final x in (b.reading?['lines'] as List?) ?? const [])
        if (x is Map && '${x['line'] ?? ''}'.isNotEmpty)
          PaymentLine(
            [x['line'], x['package']].where((e) => '${e ?? ''}'.isNotEmpty).join(' — '),
            1,
            null,
            (x['amount'] as num?)?.toDouble(),
          ),
    ];
    if (lines.isEmpty) {
      lines.add(
        PaymentLine('فاتورة ${b.service.label} لشهر $month${b.accountRef.isEmpty ? '' : ' — حساب ${b.accountRef}'}', 1, b.amount, b.amount),
      );
    }
    return PaymentRequestData(
      company: paymentCompanyName(company ?? b.paymentCompany ?? last?.paymentCompany ?? v?.paymentCompany),
      beneficiaryAccount: (account ?? b.paymentAccount ?? last?.paymentAccount ?? v?.bankAccount ?? '').trim(),
      statement:
          'عبارة عن فاتورة ${b.service == BillService.internet ? 'إنترنت' : 'شرائح'} $short'
          '${b.month == null ? '' : ' لشهر ${arabicMonth(b.month!)}'}',
      number: number,
      date: date ?? DateTime.now(),
      branch: b.branch.isEmpty ? Branches.first : b.branch,
      vendorName: b.issuer,
      vendorPhone: v == null ? '' : (v.whatsapp.isNotEmpty ? v.whatsapp : v.phone),
      requestCode: b.accountRef.isEmpty ? '-' : b.accountRef,
      requestLabel: 'رقم الحساب / العقد',
      purpose: 'سداد فاتورة ${b.service.label} لشهر $month',
      lines: lines,
      amount: b.amount ?? 0,
      currency: b.currency,
      invoiceNumber: b.billNumber,
      notes: b.due == null ? '' : 'آخر موعد للسداد: ${b.due!.year}/${b.due!.month}/${b.due!.day}',
      preparedBy: ref.read(sessionProvider)?.name ?? '',
    );
  }

  /// Fills the payment request, prepares the e-mail to accounting with the
  /// form and the bill attached, and opens it: the person only presses Send.
  Future<String> requestPayment(TelecomBill b, {String? company, String? account, SignatureMark? signature}) async {
    await _need('إعداد طلبات الصرف');
    if (b.status == BillStatus.received || b.status == BillStatus.disputed) throw StateError('راجع الفاتورة أولاً');
    if (b.amount == null || b.amount! <= 0) throw StateError('اكتب مبلغ الفاتورة');
    final to = PaymentSettings.accountsEmail(ref.read(storeProvider));
    if (to.isEmpty) throw StateError('حدد بريد قسم الحسابات من الإعدادات ← إعدادات الجهة');
    var number = b.paymentNumber;
    if (number == null) {
      final c = ref.read(supabaseProvider);
      number = c != null ? '${await c.rpc('next_payment_request_number')}' : _nextLocalNumber();
    }
    final data = paymentRequestFor(b, number: number, company: company, account: account);
    checkFinancialApproval(data);
    final file = b.fileKey == null ? null : await ref.read(storedFilesProvider).get(b.fileKey!);
    final isImage = (b.fileMime ?? '').startsWith('image/');
    final pdf = await buildFinancialApprovalPdf([FinancialApproval.of(data, signature: signature)], invoices: [isImage ? file : null]);
    if (signature != null) await ref.read(eSignaturesProvider).record(signature, docType: 'financial_approval', docRef: number);
    final draft = paymentRequestEmail(
      data,
      to: to,
      attachments: [
        EmailAttachment('تصديق_مالي_$number.pdf', pdf, 'application/pdf'),
        if (file != null)
          EmailAttachment('فاتورة_$number.${StoredFiles.extOf(b.fileMime ?? 'image/jpeg')}', file, b.fileMime ?? 'image/jpeg'),
      ],
    );
    await ref.read(emailDraftOpenerProvider)(draft);
    final repo = ref.read(billsRepo);
    repo.save(
      (repo.byId(b.id) ?? b).copyWith(
        status: BillStatus.paymentRequested,
        paymentNumber: number,
        paymentRequestedAt: DateTime.now(),
        paymentTo: to,
        paymentCompany: company ?? b.paymentCompany ?? _lastPaid(b)?.paymentCompany,
        paymentAccount: data.beneficiaryAccount,
      ),
    );
    await rememberPaymentDetails(ref, b.vendorId, company: company, account: data.beneficiaryAccount);
    await _log('طلب صرف فاتورة شهرية', '$number — ${b.issuer} — ${money(b.amount!, b.currency)} — $to');
    return number;
  }

  /// The latest earlier bill of the same issuer that had a payment request:
  /// its company and beneficiary account are used again.
  TelecomBill? _lastPaid(TelecomBill b) {
    final same =
        ref
            .read(billsRepo)
            .list()
            .where(
              (x) =>
                  x.id != b.id &&
                  x.paymentAccount != null &&
                  (b.vendorId != null
                      ? x.vendorId == b.vendorId
                      : (b.provider.isNotEmpty && x.provider == b.provider && x.service == b.service)),
            )
            .toList()
          ..sort((x, y) => (y.paymentRequestedAt ?? DateTime(0)).compareTo(x.paymentRequestedAt ?? DateTime(0)));
    return same.firstOrNull;
  }

  /// One PDF with the company form of every bill given that has had a
  /// payment request (as the accounts department files them each month).
  Future<Uint8List> combinedApprovals(List<TelecomBill> bills) async {
    final sig = ref.read(eSignaturesProvider);
    final forms = [
      for (final b in bills)
        if (b.paymentNumber != null)
          FinancialApproval.of(
            paymentRequestFor(b, number: b.paymentNumber!, date: b.paymentRequestedAt?.toLocal()),
            signature: await sig.markOf('financial_approval', b.paymentNumber!, SignerRole.requester),
          ),
    ];
    if (forms.isEmpty) throw StateError('لا توجد فواتير أُرسل لها طلب صرف');
    return buildFinancialApprovalPdf(forms);
  }

  /// Standalone numbering, shared with purchase payment requests.
  String _nextLocalNumber() {
    final head = 'PR-${DateTime.now().year}-';
    var max = 0;
    final store = ref.read(storeProvider);
    for (final t in const ['telecom_bills', 'vendor_inquiries']) {
      for (final r in store.all(t)) {
        final n = '${r['payment_request_number'] ?? ''}';
        final v = n.startsWith(head) ? int.tryParse(n.substring(head.length)) ?? 0 : 0;
        if (v > max) max = v;
      }
    }
    return '$head${(max + 1).toString().padLeft(5, '0')}';
  }
}

final billActionsProvider = Provider((ref) => BillActions(ref));

/// Vendors that send monthly bills.
List<Vendor> billingVendors(WidgetRef ref) =>
    (ref.watch(vendorsProvider).value ?? const <Vendor>[]).where((v) => v.billService.isNotEmpty).toList();
