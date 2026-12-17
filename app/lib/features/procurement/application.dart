import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import '../../core/di.dart';
import '../../core/io/stored_files.dart';
import '../../core/storage/local_store.dart';
import '../../core/security/rbac.dart';
import '../../core/signing/e_signature.dart';
import '../../core/storage/repository.dart';
import '../devices/application.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import 'domain.dart';
import 'financial_approval.dart';
import 'inquiry.dart';
import 'payment_request.dart';
import 'vendor.dart';

/// Use cases for employee requests and purchase orders. Every action checks
/// the person's permission and writes the audit trail; the database applies
/// the same rules again (migration 000005).
class ProcurementActions {
  ProcurementActions(this.ref);
  final Ref ref;

  bool get _standalone => ref.read(supabaseProvider) == null;

  Future<void> _need(String code, String what) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode(code)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
      throw AccessDenied('⛔ لا تملك صلاحية: $what');
    }
  }

  Future<void> _log(String action, String detail) => ref.read(auditServiceProvider).log(ref.read(sessionProvider), action, detail);

  /// Next local number in standalone mode (the server numbers them otherwise).
  String? _nextNumber(String prefix, Iterable<String?> existing) {
    if (!_standalone) return null;
    final year = DateTime.now().year;
    final head = '$prefix-$year-';
    var max = 0;
    for (final n in existing) {
      if (n != null && n.startsWith(head)) {
        final v = int.tryParse(n.substring(head.length)) ?? 0;
        if (v > max) max = v;
      }
    }
    return '$head${(max + 1).toString().padLeft(5, '0')}';
  }

  // -------------------------------------------------------------------------
  // Employee requests
  // -------------------------------------------------------------------------

  /// Records a new request (always starts as "submitted").
  Future<ItRequest> createRequest(ItRequest r) async {
    await _need('requests.write', 'تسجيل طلبات الموظفين');
    if (r.title.trim().isEmpty) throw StateError('اكتب ما يطلبه الموظف');
    if (r.type == RequestType.systemAccount && r.targetSystem == null) throw StateError('اختر النظام المطلوب له الحساب');
    if (r.quantity < 1) throw StateError('الكمية يجب أن تكون 1 على الأقل');
    final repo = ref.read(requestsRepo);
    final saved = r.copyWith(status: RequestStatus.submitted, number: r.number ?? _nextNumber('REQ', repo.list().map((x) => x.number)));
    repo.save(saved);
    await _log('تسجيل طلب موظف', '${saved.code} — ${saved.title}');
    return saved;
  }

  /// Edits the details of a request that is still waiting for a decision.
  Future<void> editRequest(ItRequest r) async {
    await _need('requests.write', 'تعديل طلبات الموظفين');
    final before = ref.read(requestsRepo).byId(r.id);
    if (before == null) throw StateError('الطلب غير موجود');
    if (before.status != RequestStatus.submitted) throw StateError('لا يمكن تعديل طلب بعد البت فيه');
    // Only the details change here; the form, its verification and the status stay.
    ref
        .read(requestsRepo)
        .save(
          ItRequest(
            id: before.id,
            number: before.number,
            employeeId: r.employeeId,
            branch: r.branch,
            type: r.type,
            category: r.category,
            targetSystem: r.targetSystem,
            fulfilment: before.fulfilment,
            vendorId: before.vendorId,
            actionNotes: before.actionNotes,
            title: r.title,
            details: r.details,
            quantity: r.quantity,
            priority: r.priority,
            status: before.status,
            channel: r.channel,
            hrFormKey: before.hrFormKey,
            hrFormSha256: before.hrFormSha256,
            hrFormMime: before.hrFormMime,
            hrVerification: before.hrVerification,
            hrSigner: before.hrSigner,
            hrVerifiedAt: before.hrVerifiedAt,
            hrVerificationNotes: before.hrVerificationNotes,
            createdAt: before.createdAt,
          ),
        );
    await _log('تعديل طلب موظف', r.code);
  }

  /// Approves or rejects a request. Rejecting needs a reason.
  Future<void> decide(ItRequest r, {required bool approve, String notes = ''}) async {
    await _need('requests.approve', 'الموافقة على طلبات الموظفين أو رفضها');
    if (r.status != RequestStatus.submitted) throw StateError('تم البت في هذا الطلب من قبل');
    if (!approve && notes.trim().isEmpty) throw StateError('اكتب سبب الرفض');
    if (approve && !r.documented && notes.trim().isEmpty) {
      throw StateError('الطلب غير موثق بورقة موقعة مطابقة: اكتب سبب الموافقة بدونها في الملاحظات، أو طابق التوقيع أولاً');
    }
    ref
        .read(requestsRepo)
        .save(
          r.copyWith(
            status: approve ? RequestStatus.approved : RequestStatus.rejected,
            decisionNotes: notes.trim().isEmpty ? null : notes.trim(),
            decidedAt: DateTime.now(),
          ),
        );
    await _log(approve ? 'موافقة على طلب موظف' : 'رفض طلب موظف', '${r.code} — ${r.title}${notes.trim().isEmpty ? '' : ' — $notes'}');
  }

  /// Attaches the scan of the paper form signed by HR. Its signature then
  /// waits to be compared with the reference signatures.
  Future<ItRequest> attachHrForm(ItRequest r, {required String fileName, required Uint8List bytes}) async {
    await _need('requests.write', 'إرفاق ورقة الطلب الموقعة');
    if (bytes.length > 20 * 1024 * 1024) throw StateError('حجم الملف أكبر من 20 ميجابايت');
    if (!r.status.isOpen) throw StateError('الطلب ${r.status.label}');
    final sha = crypto.sha256.convert(bytes).toString();
    final mime = StoredFiles.mimeOf(fileName);
    final key = 'requests/${r.id}/form-${sha.substring(0, 12)}.${StoredFiles.extOf(mime)}';
    await ref.read(storedFilesProvider).put(key, bytes, mime);
    final saved = r.copyWith(hrFormKey: key, hrFormSha256: sha, hrFormMime: mime, hrVerification: HrVerification.pending);
    ref.read(requestsRepo).save(saved);
    ref.invalidate(storedFileProvider(key));
    await _log('إرفاق ورقة طلب موقعة', r.code);
    return saved;
  }

  /// Records the comparison of the form's signature with a reference
  /// signature: a match makes the request "documented".
  Future<void> verifyHrForm(ItRequest r, {required bool match, String? signer, String notes = ''}) async {
    await _need('requests.approve', 'مطابقة توقيع ورقة الطلب');
    if (r.hrFormKey == null) throw StateError('ارفع ورقة الطلب الموقعة أولاً');
    if (!match && notes.trim().isEmpty) throw StateError('اكتب سبب عدم المطابقة');
    ref
        .read(requestsRepo)
        .save(
          r.copyWith(
            hrVerification: match ? HrVerification.verified : HrVerification.rejected,
            hrSigner: signer,
            hrVerifiedAt: DateTime.now(),
            hrVerificationNotes: notes.trim().isEmpty ? (match ? 'التوقيع مطابق' : null) : notes.trim(),
          ),
        );
    await _log(match ? 'توثيق طلب موظف (توقيع مطابق)' : 'توقيع غير مطابق في طلب موظف', '${r.code}${signer == null ? '' : ' — $signer'}');
  }

  // -------------------------------------------------------------------------
  // Reference signatures (Settings)
  // -------------------------------------------------------------------------

  List<RequestSigner> signers() => RequestSigners.read(ref.read(storeProvider));

  Future<void> saveSigner(RequestSigner s, {String? fileName, Uint8List? bytes}) async {
    await _need('settings.manage', 'إدارة التوقيعات المعتمدة');
    if (s.name.trim().isEmpty) throw StateError('اكتب اسم صاحب التوقيع');
    var signer = s;
    if (bytes != null) {
      final sha = crypto.sha256.convert(bytes).toString();
      final mime = StoredFiles.mimeOf(fileName ?? 'x.png');
      if (mime == 'application/pdf') throw StateError('ارفع صورة التوقيع (PNG أو JPG)');
      final key = 'reference/signers/${s.id}-${sha.substring(0, 12)}.${StoredFiles.extOf(mime)}';
      await ref.read(storedFilesProvider).put(key, bytes, mime);
      signer = RequestSigner(id: s.id, name: s.name.trim(), title: s.title.trim(), signatureKey: key, sha256: sha);
    }
    if (signer.signatureKey == null) throw StateError('ارفع صورة التوقيع');
    final list = [
      for (final x in signers())
        if (x.id != signer.id) x,
      signer,
    ];
    await _saveSigners(list);
    await _log('حفظ توقيع معتمد', '${signer.name}${signer.title.isEmpty ? '' : ' — ${signer.title}'}');
  }

  Future<void> removeSigner(RequestSigner s) async {
    await _need('settings.manage', 'إدارة التوقيعات المعتمدة');
    await _saveSigners([
      for (final x in signers())
        if (x.id != s.id) x,
    ]);
    await _log('حذف توقيع معتمد', s.name);
  }

  Future<void> _saveSigners(List<RequestSigner> list) async {
    final json = [for (final s in list) s.toJson()];
    ref.read(storeProvider).setMeta(RequestSigners.metaKey, jsonEncode(json));
    final c = ref.read(supabaseProvider);
    if (c != null) await c.from('org_settings').update({'request_signers': json}).eq('id', true);
    ref.invalidate(requestSignersProvider);
  }

  Future<void> cancelRequest(ItRequest r, {String reason = ''}) async {
    await _need('requests.write', 'إلغاء طلبات الموظفين');
    if (!r.status.isOpen) throw StateError('الطلب ${r.status.label}');
    ref.read(requestsRepo).save(r.copyWith(status: RequestStatus.cancelled, decisionNotes: reason.trim().isEmpty ? null : reason.trim()));
    await _log('إلغاء طلب موظف', '${r.code}${reason.trim().isEmpty ? '' : ' — $reason'}');
  }

  /// Hands the request over to the employee. With a [device] (usually from
  /// stock), the device is assigned to the employee and the custody log
  /// records the handover.
  /// Purchase (with the chosen registered vendor) or IT action.
  Future<void> classify(ItRequest r, Fulfilment f, {String? vendorId}) async {
    await _need('requests.write', 'تحديد طريقة تنفيذ الطلب');
    if (!r.status.isOpen) throw StateError('الطلب ${r.status.label}');
    if (f == Fulfilment.action && r.purchaseId != null && r.status == RequestStatus.ordered) {
      throw StateError('للطلب أمر شراء قائم: ألغِ أمر الشراء أولاً');
    }
    ref.read(requestsRepo).save(r.copyWith(fulfilment: f, vendorId: f == Fulfilment.purchase ? vendorId : null));
    final v = vendorId == null ? '' : (ref.read(vendorsRepo).byId(vendorId)?.name ?? '');
    await _log('تحديد طريقة تنفيذ طلب', '${r.code} — ${f.label}${v.isEmpty ? '' : ' — $v'}');
  }

  Future<void> fulfil(ItRequest r, {Device? device, String notes = ''}) async {
    await _need('requests.write', 'تسليم طلبات الموظفين');
    if (!r.status.toBuy && r.status != RequestStatus.ready && r.status != RequestStatus.ordered) {
      throw StateError('لا يمكن تسليم طلب حالته: ${r.status.label}');
    }
    if (device != null) {
      if (device.assignedEmployeeId != null && device.assignedEmployeeId != r.employeeId) {
        throw StateError('هذا الجهاز في عهدة موظف آخر');
      }
      await ref.read(deviceActionsProvider).save(device.copyWith(assignedEmployeeId: r.employeeId));
    }
    ref
        .read(requestsRepo)
        .save(
          r.copyWith(
            status: RequestStatus.fulfilled,
            fulfilledAssetId: device?.id,
            fulfilledAt: DateTime.now(),
            fulfilment: r.fulfilment ?? (device != null || r.purchaseId == null ? Fulfilment.action : Fulfilment.purchase),
            actionNotes: notes.trim().isEmpty ? null : notes.trim(),
          ),
        );
    final emp = ref.read(employeesRepo).byId(r.employeeId)?.name ?? '';
    await _log('تسليم طلب موظف', '${r.code} — $emp${device == null ? '' : ' — ${device.label}'}');
  }

  Future<void> deleteRequest(ItRequest r) async {
    await _need('requests.delete', 'حذف طلبات الموظفين');
    ref.read(requestsRepo).delete(r.id);
    await _log('حذف طلب موظف', r.code);
  }

  // -------------------------------------------------------------------------
  // Purchase orders
  // -------------------------------------------------------------------------

  /// A draft order with one line per approved request (not yet saved).
  Purchase draftFromRequests(List<ItRequest> requests, {required String branch, Vendor? vendor}) {
    final names = {for (final e in ref.read(employeesRepo).list()) e.id: e.name};
    final ids = {for (final r in requests) r.vendorId}.whereType<String>();
    vendor ??= ids.length == 1 ? ref.read(vendorsRepo).byId(ids.first) : null;
    return Purchase(
      id: newId(),
      title: requests.length == 1 ? requests.first.title : 'طلبات موظفين (${requests.length})',
      vendor: vendor?.name ?? '',
      vendorId: vendor?.id,
      branch: branch,
      items: [
        for (final r in requests)
          PurchaseItem(
            description: [r.title, if (names[r.employeeId] != null) '— ${names[r.employeeId]}'].join(' '),
            category: r.category,
            quantity: r.quantity,
            requestId: r.id,
          ),
      ],
      createdAt: DateTime.now(),
    );
  }

  /// Creates or edits an order. Only drafts and orders waiting for approval
  /// can be edited; linked requests are marked "ordered".
  Future<Purchase> savePurchase(Purchase p) async {
    await _need('procurement.write', 'إنشاء أو تعديل أوامر الشراء');
    if (p.title.trim().isEmpty) throw StateError('اكتب عنواناً لأمر الشراء');
    if (p.items.isEmpty) throw StateError('أضف بنداً واحداً على الأقل');
    for (final i in p.items) {
      if (i.description.trim().isEmpty) throw StateError('اكتب وصف كل بند');
      if (i.quantity < 1 || i.unitPrice < 0) throw StateError('الكمية والسعر غير صحيحين في: ${i.description}');
    }
    final repo = ref.read(purchasesRepo);
    final before = repo.byId(p.id);
    if (before != null && before.status != PurchaseStatus.draft && before.status != PurchaseStatus.pending) {
      throw StateError('لا يمكن تعديل أمر شراء ${before.status.label}');
    }
    final status = p.status == PurchaseStatus.pending ? PurchaseStatus.pending : PurchaseStatus.draft;
    final saved = p.copyWith(status: status, number: p.number ?? _nextNumber('PO', repo.list().map((x) => x.number)));
    repo.save(saved);
    _linkRequests(saved, before);
    await _log(before == null ? 'إنشاء أمر شراء' : 'تعديل أمر شراء', '${saved.code} — ${saved.title} — ${saved.total.toStringAsFixed(2)}');
    return saved;
  }

  /// Requests on the order move to "ordered"; ones removed from it go back to "approved".
  void _linkRequests(Purchase p, Purchase? before) {
    final repo = ref.read(requestsRepo);
    final now = p.requestIds;
    for (final id in now) {
      final r = repo.byId(id);
      if (r != null && r.status.toBuy) repo.save(r.copyWith(status: RequestStatus.ordered, purchaseId: p.id));
    }
    for (final id in (before?.requestIds ?? const <String>{}).difference(now)) {
      final r = repo.byId(id);
      if (r != null && r.purchaseId == p.id && r.status == RequestStatus.ordered) {
        repo.save(r.copyWith(status: RequestStatus.approved, clearPurchase: true));
      }
    }
  }

  Future<void> submitPurchase(Purchase p) async {
    await _need('procurement.write', 'رفع أوامر الشراء للاعتماد');
    if (p.status != PurchaseStatus.draft) throw StateError('أمر الشراء ${p.status.label}');
    ref.read(purchasesRepo).save(p.copyWith(status: PurchaseStatus.pending));
    await _log('رفع أمر شراء للاعتماد', p.code);
  }

  Future<void> approvePurchase(Purchase p) async {
    await _need('procurement.approve', 'اعتماد أوامر الشراء');
    if (p.status != PurchaseStatus.draft && p.status != PurchaseStatus.pending) throw StateError('أمر الشراء ${p.status.label}');
    ref.read(purchasesRepo).save(p.copyWith(status: PurchaseStatus.approved, approvedAt: DateTime.now()));
    await _log('اعتماد أمر شراء', '${p.code} — ${p.total.toStringAsFixed(2)}');
  }

  /// The order was sent to the vendor.
  Future<void> markOrdered(Purchase p, {DateTime? expected}) async {
    await _need('procurement.write', 'متابعة أوامر الشراء');
    if (p.status != PurchaseStatus.approved) throw StateError('يجب اعتماد أمر الشراء قبل إرساله للمورد');
    ref.read(purchasesRepo).save(p.copyWith(status: PurchaseStatus.ordered, orderDate: DateTime.now(), expectedDate: expected));
    await _log('إرسال أمر شراء للمورد', '${p.code}${p.vendor.isEmpty ? '' : ' — ${p.vendor}'}');
  }

  /// Attaches the vendor's invoice (image or PDF) to the order.
  Future<Purchase> attachInvoice(Purchase p, {required String fileName, required Uint8List bytes}) async {
    await _need('procurement.write', 'رفع فاتورة المورد');
    if (p.status != PurchaseStatus.ordered && p.status != PurchaseStatus.approved) {
      throw StateError('ارفع الفاتورة عند الاستلام (أمر الشراء ${p.status.label})');
    }
    if (bytes.length > 20 * 1024 * 1024) throw StateError('حجم الملف أكبر من 20 ميجابايت');
    final sha = crypto.sha256.convert(bytes).toString();
    final mime = StoredFiles.mimeOf(fileName);
    final key = 'purchases/${p.id}/invoice-${sha.substring(0, 12)}.${StoredFiles.extOf(mime)}';
    await ref.read(storedFilesProvider).put(key, bytes, mime);
    final saved = p.copyWith(invoiceKey: key, invoiceSha256: sha, invoiceMime: mime);
    // A new file needs a new reading.
    ref.read(purchasesRepo).save(saved);
    writeRow(ref.read(storeProvider), 'purchases', {'id': p.id, 'invoice_extracted_json': null});
    ref.invalidate(storedFileProvider(key));
    await _log('رفع فاتورة مورد', '${p.code}${p.vendor.isEmpty ? '' : ' — ${p.vendor}'}');
    return ref.read(purchasesRepo).byId(p.id)!;
  }

  /// Reads the invoice with the server's AI (Edge Function extract-invoice).
  /// Returns null when reading is not available (standalone, or not
  /// configured on the server): the person then types the invoice details.
  Future<Map<String, dynamic>?> readInvoice(Purchase p) async {
    await _need('procurement.write', 'قراءة فاتورة المورد');
    final c = ref.read(supabaseProvider);
    if (c == null || p.invoiceKey == null) return null;
    await ref.read(syncProvider.notifier).syncNow(); // the order and its file must be on the server
    try {
      final r = await c.functions.invoke('extract-invoice', body: {'purchase_id': p.id});
      final data = Map<String, dynamic>.from(r.data as Map);
      final reading = Map<String, dynamic>.from(data['extracted'] as Map);
      ref.read(purchasesRepo).save(p.copyWith(invoiceReading: reading));
      return reading;
    } on FunctionException catch (e) {
      if (e.status == 501) return null;
      final d = e.details;
      throw StateError(d is Map && d['error'] != null ? '${d['error']}' : 'تعذرت قراءة الفاتورة (${e.status})');
    }
  }

  /// Receives the order after the invoice was checked. [receivedQty] and
  /// [serials] are per line (index in [Purchase.items]); missing entries mean
  /// "as ordered" / "no serials". Every line with a device category becomes
  /// that many new devices in stock (condition "new", the line's specs, cost,
  /// serial numbers), and linked requests become "ready to hand over".
  /// Returns the devices created.
  Future<List<Device>> receive(
    Purchase p, {
    String invoiceNumber = '',
    DateTime? invoiceDate,
    double? invoiceTotal,
    Map<int, int> receivedQty = const {},
    Map<int, List<String>> serials = const {},
    String notes = '',
  }) async {
    await _need('procurement.write', 'استلام المشتريات');
    if (p.status != PurchaseStatus.ordered && p.status != PurchaseStatus.approved) {
      throw StateError('لا يمكن استلام أمر شراء ${p.status.label}');
    }
    if (p.invoiceKey == null) throw StateError('ارفع فاتورة المورد أولاً');
    final created = <Device>[];
    final today = DateTime.now();
    final date = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    var seq = DateTime.now().millisecondsSinceEpoch % 100000;
    final items = <PurchaseItem>[];
    for (var li = 0; li < p.items.length; li++) {
      final i = p.items[li];
      final qty = (receivedQty[li] ?? i.quantity).clamp(0, 100000);
      final sn = [
        for (final x in serials[li] ?? const <String>[])
          if (x.trim().isNotEmpty) x.trim(),
      ];
      if (!i.received && i.category != null) {
        for (var n = 0; n < qty; n++) {
          final d = Device(
            id: newId(),
            code: 'DEV-${seq++}',
            category: i.category!,
            model: i.description,
            serial: n < sn.length ? sn[n] : '',
            branch: p.branch,
            status: AssetStatus.inStock,
            condition: 'new',
            hw: DeviceType.ofCategory(i.category!) == DeviceType.computer ? i.hw : const {},
            notes:
                'مستلم من أمر الشراء ${p.code}${p.vendor.isEmpty ? '' : ' — المورد: ${p.vendor}'}'
                '${invoiceNumber.trim().isEmpty ? '' : ' — فاتورة ${invoiceNumber.trim()}'}',
          );
          await ref.read(deviceActionsProvider).save(d);
          writeRow(ref.read(storeProvider), 'assets', {
            'id': d.id,
            'purchase_date': date,
            'purchase_cost': i.unitPrice,
            if (p.vendorId != null) 'vendor_id': p.vendorId,
          });
          created.add(d);
        }
      }
      items.add(i.copyWith(received: true, receivedQty: qty, serials: sn));
    }
    ref
        .read(purchasesRepo)
        .save(
          p.copyWith(
            status: PurchaseStatus.received,
            receivedDate: today,
            invoiceNumber: invoiceNumber.trim().isEmpty ? null : invoiceNumber.trim(),
            invoiceDate: invoiceDate,
            invoiceTotal: invoiceTotal,
            receivedNotes: notes.trim().isEmpty ? null : notes.trim(),
            items: items,
          ),
        );
    final requests = ref.read(requestsRepo);
    for (final id in p.requestIds) {
      final r = requests.byId(id);
      if (r != null && (r.status == RequestStatus.ordered || r.status.toBuy)) {
        requests.save(r.copyWith(status: RequestStatus.ready, purchaseId: p.id));
      }
    }
    await _log(
      'استلام مشتريات',
      '${p.code} — فاتورة ${invoiceNumber.trim().isEmpty ? '-' : invoiceNumber.trim()} — ${created.length} أصل أُضيف للمخزن'
          '${notes.trim().isEmpty ? '' : ' — $notes'}',
    );
    return created;
  }

  // -------------------------------------------------------------------------
  // Talking to vendors over WhatsApp, and the payment request to accounting
  // -------------------------------------------------------------------------

  /// The suggested inquiry text (the person can edit it before sending).
  String inquiryText(ItRequest r, Vendor v) => [
    'السلام عليكم ${v.contactName.isNotEmpty ? v.contactName : v.name}،',
    'نود الاستفسار عن توفر: ${r.title}${r.details.trim().isEmpty ? '' : ' (${r.details.trim()})'}',
    'الكمية: ${r.quantity}',
    'يرجى الرد بالتوفر والسعر ومدة التوريد، وإرسال الفاتورة إن كان متوفراً.',
    'المرجع: ${r.code}',
  ].join('\n');

  /// Sends [text] to the vendor's WhatsApp. With the WhatsApp Business number
  /// set up on the server the message goes out from it and the vendor's reply
  /// comes back into the app by itself; otherwise WhatsApp opens on this
  /// device with the message filled in and the person presses Send.
  Future<VendorInquiry> sendInquiry(ItRequest r, Vendor v, String text) async {
    await _need('procurement.write', 'مراسلة الموردين');
    if (!r.status.toBuy) throw StateError('يُراسل المورد بعد الموافقة على الطلب (الطلب ${r.status.label})');
    final wa = normalizePhone(v.whatsapp.isNotEmpty ? v.whatsapp : v.phone);
    if (wa.isEmpty) throw StateError('لا يوجد رقم واتساب صحيح للمورد ${v.name}: أضفه من تبويب "الموردون"');
    if (text.trim().isEmpty) throw StateError('اكتب نص الرسالة');
    final repo = ref.read(inquiriesRepo);
    var q = VendorInquiry(id: newId(), requestId: r.id, vendorId: v.id, branch: r.branch, message: text.trim(), createdAt: DateTime.now());
    repo.save(q);
    if (r.vendorId != v.id) ref.read(requestsRepo).save(r.copyWith(vendorId: v.id, fulfilment: Fulfilment.purchase));
    final c = ref.read(supabaseProvider);
    if (c != null) {
      await ref.read(syncProvider.notifier).syncNow(); // the inquiry must exist on the server
      try {
        await c.functions.invoke('whatsapp-send', body: {'inquiry_id': q.id});
        await ref.read(syncProvider.notifier).syncNow();
        await _log('استعلام واتساب لمورد', '${r.code} — ${v.name}');
        return repo.byId(q.id) ?? q;
      } on FunctionException catch (e) {
        if (e.status != 501) {
          final d = e.details;
          final why = d is Map && d['error'] != null ? '${d['error']}' : 'خطأ ${e.status}';
          await ref.read(syncProvider.notifier).syncNow();
          throw StateError('تعذر إرسال الرسالة عبر واتساب: $why');
        }
      }
    }
    final opened = await ref.read(urlOpenerProvider)(whatsAppLink(wa, q.message));
    if (!opened) {
      repo.delete(q.id);
      throw StateError('تعذر فتح واتساب على هذا الجهاز');
    }
    q = q.copyWith(status: InquiryStatus.sent, manual: true, sentAt: DateTime.now());
    repo.save(q);
    await _log('استعلام واتساب لمورد', '${r.code} — ${v.name} (من واتساب الجهاز)');
    return q;
  }

  /// Records the vendor's answer when it came outside the app (a call, the
  /// person's own WhatsApp). [outcome] is replied, available or unavailable.
  Future<void> recordReply(VendorInquiry q, InquiryStatus outcome, {String text = ''}) async {
    await _need('procurement.write', 'تسجيل ردود الموردين');
    if (outcome != InquiryStatus.replied && outcome != InquiryStatus.available && outcome != InquiryStatus.unavailable) {
      throw ArgumentError(outcome);
    }
    if (q.status == InquiryStatus.closed) throw StateError('أُرسل طلب الصرف لهذا الاستفسار');
    final keep = q.status == InquiryStatus.invoiced && outcome != InquiryStatus.unavailable;
    ref
        .read(inquiriesRepo)
        .save(
          q.copyWith(
            status: keep ? q.status : outcome,
            replies: [
              ...q.replies,
              if (text.trim().isNotEmpty) InquiryReply(at: DateTime.now(), text: text.trim(), manual: true),
            ],
          ),
        );
    if (outcome != InquiryStatus.unavailable) _startPurchasing(q);
    final v = ref.read(vendorsRepo).byId(q.vendorId)?.name ?? '';
    await _log('رد مورد', '$v — ${outcome.label}${text.trim().isEmpty ? '' : ' — ${text.trim()}'}');
  }

  /// The vendor answered: the request is now "being bought" from that vendor.
  void _startPurchasing(VendorInquiry q) {
    if (q.requestId == null) return;
    final repo = ref.read(requestsRepo);
    final r = repo.byId(q.requestId!);
    if (r != null && r.status == RequestStatus.approved) {
      repo.save(r.copyWith(status: RequestStatus.purchasing, vendorId: q.vendorId, fulfilment: Fulfilment.purchase));
    }
  }

  /// The invoice the vendor sent, when it did not arrive through the
  /// WhatsApp Business number (saved from the person's own WhatsApp).
  Future<void> attachInquiryInvoice(VendorInquiry q, String fileName, Uint8List bytes) async {
    await _need('procurement.write', 'رفع فواتير الموردين');
    if (q.status == InquiryStatus.closed) throw StateError('أُرسل طلب الصرف لهذا الاستفسار');
    final mime = StoredFiles.mimeOf(fileName);
    final key = 'purchases/inquiries/${q.id}/invoice-${DateTime.now().millisecondsSinceEpoch}.${StoredFiles.extOf(mime)}';
    await ref.read(storedFilesProvider).put(key, bytes, mime);
    ref
        .read(inquiriesRepo)
        .save(
          q.copyWith(
            status: InquiryStatus.invoiced,
            invoiceKey: key,
            invoiceMime: mime,
            replies: [
              ...q.replies,
              InquiryReply(at: DateTime.now(), text: 'فاتورة: $fileName', mediaKey: key, mime: mime, manual: true),
            ],
          ),
        );
    _startPurchasing(q);
    await _log('فاتورة مورد', '${ref.read(vendorsRepo).byId(q.vendorId)?.name ?? ''} — $fileName');
  }

  /// Reads the vendor's invoice (server, Claude); null when not available.
  Future<Map<String, dynamic>?> readInquiryInvoice(VendorInquiry q) async {
    await _need('procurement.write', 'قراءة فاتورة المورد');
    final c = ref.read(supabaseProvider);
    if (c == null || q.invoiceKey == null) return null;
    await ref.read(syncProvider.notifier).syncNow();
    try {
      final res = await c.functions.invoke('extract-invoice', body: {'inquiry_id': q.id});
      final reading = Map<String, dynamic>.from((res.data as Map)['extracted'] as Map);
      final now = ref.read(inquiriesRepo).byId(q.id) ?? q;
      final total = (reading['total'] as num?)?.toDouble();
      ref
          .read(inquiriesRepo)
          .save(
            now.copyWith(
              invoiceReading: reading,
              amount: now.amount ?? total,
              currency: now.currency.isEmpty ? '${reading['currency'] ?? ''}' : null,
            ),
          );
      return reading;
    } on FunctionException catch (e) {
      if (e.status == 501) return null;
      final d = e.details;
      throw StateError(d is Map && d['error'] != null ? '${d['error']}' : 'تعذرت قراءة الفاتورة (${e.status})');
    }
  }

  /// What the payment request will say, filled from the request, the vendor
  /// and the invoice reading (shown to the person before it is e-mailed).
  PaymentRequestData paymentRequestFor(
    VendorInquiry q, {
    String number = '—',
    double? amount,
    String? currency,
    String notes = '',
    String? company,
    String? account,
  }) {
    final r = q.requestId == null ? null : ref.read(requestsRepo).byId(q.requestId!);
    final v = ref.read(vendorsRepo).byId(q.vendorId);
    final e = r == null ? null : ref.read(employeesRepo).byId(r.employeeId);
    final reading = q.invoiceReading;
    final lines = <PaymentLine>[
      for (final x in (reading?['lines'] as List?) ?? const [])
        if (x is Map)
          PaymentLine(
            '${x['description'] ?? ''}',
            (x['quantity'] as num?) ?? 1,
            (x['unit_price'] as num?)?.toDouble(),
            (x['line_total'] as num?)?.toDouble(),
          ),
    ];
    final total = amount ?? q.amount ?? (reading?['total'] as num?)?.toDouble() ?? 0;
    if (lines.isEmpty && r != null) lines.add(PaymentLine(r.title, r.quantity, r.quantity > 0 ? total / r.quantity : null, total));
    final items = [for (final l in lines) l.description.trim()].where((x) => x.isNotEmpty).toList();
    final what = items.isEmpty
        ? 'مشتريات'
        : items.length <= 3
        ? items.join('، ')
        : '${items.take(3).join('، ')} وأصناف أخرى';
    final invoiceNo = '${reading?['invoice_number'] ?? ''}'.trim();
    return PaymentRequestData(
      company: paymentCompanyName(company ?? q.paymentCompany ?? v?.paymentCompany),
      beneficiaryAccount: (account ?? q.paymentAccount ?? v?.bankAccount ?? '').trim(),
      statement: 'عبارة عن قيمة $what لقسم تقنية المعلومات${invoiceNo.isEmpty ? '' : ' حسب الفاتورة رقم $invoiceNo'}',
      attachments: ['فاتورة', if (r != null) 'طلب الموظف ${r.code}'],
      number: number,
      date: DateTime.now(),
      branch: r?.branch ?? q.branch,
      vendorName: v?.name ?? '',
      vendorPhone: v == null ? '' : (v.whatsapp.isNotEmpty ? v.whatsapp : v.phone),
      requestCode: r?.code ?? '-',
      employee: e?.name ?? '',
      department: e?.department ?? '',
      lines: lines,
      amount: total,
      currency: currency ?? (q.currency.isNotEmpty ? q.currency : '${reading?['currency'] ?? ''}'),
      invoiceNumber: '${reading?['invoice_number'] ?? ''}',
      invoiceDate: DateTime.tryParse('${reading?['invoice_date'] ?? ''}'),
      notes: notes.trim(),
      preparedBy: ref.read(sessionProvider)?.name ?? '',
    );
  }

  /// Fills in the payment request form, prepares the e-mail to accounting
  /// with the form and the vendor's invoice attached, and opens it in the
  /// person's mail program: they only press Send. Returns the request number.
  Future<String> sendPaymentRequest(
    VendorInquiry q, {
    required double amount,
    String currency = '',
    String notes = '',
    String? company,
    String? account,
    SignatureMark? signature,
  }) async {
    await _need('procurement.write', 'إعداد طلبات الصرف');
    if (q.invoiceKey == null) throw StateError('لم تصل فاتورة المورد بعد');
    if (amount <= 0) throw StateError('اكتب المبلغ المطلوب صرفه');
    final to = PaymentSettings.accountsEmail(ref.read(storeProvider));
    if (to.isEmpty) throw StateError('حدد بريد قسم الحسابات من الإعدادات ← إعدادات الجهة');
    final repo = ref.read(inquiriesRepo);
    var number = q.paymentNumber;
    if (number == null) {
      final c = ref.read(supabaseProvider);
      number = c != null ? '${await c.rpc('next_payment_request_number')}' : _nextNumber('PR', repo.list().map((x) => x.paymentNumber))!;
    }
    final data = paymentRequestFor(q, number: number, amount: amount, currency: currency, notes: notes, company: company, account: account);
    checkFinancialApproval(data);
    final invoice = await ref.read(storedFilesProvider).get(q.invoiceKey!);
    if (invoice == null) throw StateError('تعذر تحميل ملف الفاتورة');
    final isImage = (q.invoiceMime ?? '').startsWith('image/');
    final pdf = await buildFinancialApprovalPdf([FinancialApproval.of(data, signature: signature)], invoices: [isImage ? invoice : null]);
    if (signature != null) await ref.read(eSignaturesProvider).record(signature, docType: 'financial_approval', docRef: number);
    final vendorName = data.vendorName.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '_');
    final draft = paymentRequestEmail(
      data,
      to: to,
      attachments: [
        EmailAttachment('تصديق_مالي_$number.pdf', pdf, 'application/pdf'),
        EmailAttachment(
          'فاتورة_${vendorName}_$number.${StoredFiles.extOf(q.invoiceMime ?? 'image/jpeg')}',
          invoice,
          q.invoiceMime ?? 'image/jpeg',
        ),
      ],
    );
    await ref.read(emailDraftOpenerProvider)(draft);
    repo.save(
      (repo.byId(q.id) ?? q).copyWith(
        status: InquiryStatus.closed,
        paymentNumber: number,
        paymentSentAt: DateTime.now(),
        paymentTo: to,
        amount: amount,
        currency: data.currency,
        paymentCompany: company ?? q.paymentCompany,
        paymentAccount: data.beneficiaryAccount,
      ),
    );
    await rememberPaymentDetails(ref, q.vendorId, company: company, account: data.beneficiaryAccount);
    await _log('طلب صرف للحسابات', '$number — ${data.vendorName} — ${money(amount, data.currency)} — $to');
    return number;
  }

  Future<void> cancelPurchase(Purchase p) async {
    await _need('procurement.write', 'إلغاء أوامر الشراء');
    if (!p.status.isOpen) throw StateError('أمر الشراء ${p.status.label}');
    ref.read(purchasesRepo).save(p.copyWith(status: PurchaseStatus.cancelled));
    final repo = ref.read(requestsRepo);
    for (final id in p.requestIds) {
      final r = repo.byId(id);
      if (r != null && r.purchaseId == p.id && r.status == RequestStatus.ordered) {
        repo.save(r.copyWith(status: RequestStatus.approved, clearPurchase: true));
      }
    }
    await _log('إلغاء أمر شراء', p.code);
  }

  Future<void> deletePurchase(Purchase p) async {
    await _need('procurement.delete', 'حذف أوامر الشراء');
    if (p.status != PurchaseStatus.draft && p.status != PurchaseStatus.cancelled) {
      throw StateError('يمكن حذف المسودات والأوامر الملغاة فقط');
    }
    if (p.status == PurchaseStatus.draft) _linkRequests(p.copyWith(items: const []), p);
    ref.read(purchasesRepo).delete(p.id);
    await _log('حذف أمر شراء', p.code);
  }

  // -------------------------------------------------------------------------
  // Registered vendors
  // -------------------------------------------------------------------------

  Future<void> saveVendor(Vendor v) async {
    await _need('vendors.write', 'إضافة أو تعديل الموردين');
    if (v.name.trim().isEmpty) throw StateError('اكتب اسم المورد');
    final dup = ref.read(vendorsRepo).list().any((x) => x.id != v.id && x.name.trim() == v.name.trim());
    if (dup) throw StateError('يوجد مورد بنفس الاسم');
    if (v.whatsapp.trim().isNotEmpty) {
      final wa = normalizePhone(v.whatsapp);
      if (wa.isEmpty) throw StateError('رقم الواتساب يجب أن يكون بالصيغة الدولية مثل +249912345678');
      v = v.copyWith(whatsapp: wa);
    }
    final isNew = ref.read(vendorsRepo).byId(v.id) == null;
    ref.read(vendorsRepo).save(v);
    await _log(isNew ? 'إضافة مورد' : 'تعديل مورد', v.name);
  }

  Future<void> deleteVendor(Vendor v) async {
    await _need('vendors.delete', 'حذف الموردين');
    final used = ref.read(purchasesRepo).list().any((p) => p.vendorId == v.id && p.status.isOpen);
    if (used) throw StateError('للمورد أوامر شراء مفتوحة');
    ref.read(vendorsRepo).delete(v.id);
    await _log('حذف مورد', v.name);
  }

  /// Stock devices that could fulfil [r] (same category, same branch first).
  List<Device> stockFor(ItRequest r) {
    final emp = ref.read(employeesRepo).byId(r.employeeId);
    final list =
        ref
            .read(devicesRepo)
            .list()
            .where((d) => d.assignedEmployeeId == null && d.status == AssetStatus.inStock)
            .where((d) => r.category == null || d.category == r.category)
            .toList()
          ..sort((a, b) {
            final ab = a.branch == (emp?.branch ?? r.branch) ? 0 : 1;
            final bb = b.branch == (emp?.branch ?? r.branch) ? 0 : 1;
            return ab != bb ? ab.compareTo(bb) : (a.condition == 'new' ? 0 : 1).compareTo(b.condition == 'new' ? 0 : 1);
          });
    return list;
  }
}

final procurementActionsProvider = Provider((ref) => ProcurementActions(ref));

/// Names of employees by id (for lists).
final employeeNamesProvider = Provider<Map<String, Employee>>(
  (ref) => {for (final e in ref.watch(employeesProvider).value ?? const <Employee>[]) e.id: e},
);

/// Reference signatures kept in org_settings.request_signers (synced to meta).
abstract final class RequestSigners {
  static const metaKey = 'cfg.request_signers';
  static List<RequestSigner> read(LocalStore store) {
    final raw = store.meta(metaKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final x in jsonDecode(raw) as List)
          if (x is Map) RequestSigner.fromJson(Map<String, dynamic>.from(x)),
      ];
    } catch (_) {
      return const [];
    }
  }
}

final requestSignersProvider = Provider<List<RequestSigner>>((ref) => RequestSigners.read(ref.watch(storeProvider)));

/// One line of the comparison between the order and the vendor's invoice.
class InvoiceCheck {
  const InvoiceCheck({
    required this.line,
    this.invoiceLine,
    this.description = '',
    this.qty,
    this.unitPrice,
    this.serials = const [],
    this.problems = const [],
  });

  /// Index in [Purchase.items]; null for an invoice line that is not on the order.
  final int? line;
  final int? invoiceLine;
  final String description;
  final int? qty;
  final double? unitPrice;
  final List<String> serials;
  final List<String> problems;

  bool get ok => problems.isEmpty;
}

String _words(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

double _similarity(String a, String b) {
  final x = _words(a).split(' ').where((w) => w.length > 1).toSet();
  final y = _words(b).split(' ').where((w) => w.length > 1).toSet();
  if (x.isEmpty || y.isEmpty) return 0;
  return x.intersection(y).length / (x.length < y.length ? x.length : y.length);
}

num _num(Object? v) => v is num ? v : (num.tryParse('${v ?? ''}'.replaceAll(',', '')) ?? 0);

/// Matches the invoice lines with the order lines (by description, then by
/// position) and lists every difference in quantity, price, missing or
/// extra items, and the total.
({List<InvoiceCheck> lines, List<String> totals}) compareInvoice(Purchase p, Map<String, dynamic>? reading) {
  final inv = [
    for (final x in (reading?['lines'] as List?) ?? const [])
      if (x is Map) Map<String, dynamic>.from(x),
  ];
  final used = <int>{};
  final out = <InvoiceCheck>[];
  for (var li = 0; li < p.items.length; li++) {
    final it = p.items[li];
    var best = -1;
    var score = 0.0;
    for (var k = 0; k < inv.length; k++) {
      if (used.contains(k)) continue;
      final s = _similarity(it.description, '${inv[k]['description'] ?? ''}');
      if (s > score) {
        score = s;
        best = k;
      }
    }
    if (best < 0 || score < 0.3) {
      // Same position, if that invoice line is still free and the counts agree.
      best = (inv.length == p.items.length && !used.contains(li)) ? li : -1;
    }
    if (best < 0) {
      out.add(InvoiceCheck(line: li, description: it.description, problems: const ['غير موجود في الفاتورة']));
      continue;
    }
    used.add(best);
    final x = inv[best];
    final q = _num(x['quantity']).toInt();
    final price = _num(x['unit_price']).toDouble();
    final problems = <String>[
      if (q != it.quantity) 'الكمية في الفاتورة $q والمطلوب ${it.quantity}',
      if (price > 0 && (price - it.unitPrice).abs() > 0.009)
        'السعر في الفاتورة ${price.toStringAsFixed(2)} والمعتمد ${it.unitPrice.toStringAsFixed(2)}',
    ];
    out.add(
      InvoiceCheck(
        line: li,
        invoiceLine: best,
        description: '${x['description'] ?? ''}',
        qty: q,
        unitPrice: price,
        serials: [for (final s in (x['serials'] as List?) ?? const []) '$s'],
        problems: problems,
      ),
    );
  }
  for (var k = 0; k < inv.length; k++) {
    if (used.contains(k)) continue;
    out.add(
      InvoiceCheck(
        line: null,
        invoiceLine: k,
        description: '${inv[k]['description'] ?? ''}',
        qty: _num(inv[k]['quantity']).toInt(),
        unitPrice: _num(inv[k]['unit_price']).toDouble(),
        problems: const ['في الفاتورة وليس في أمر الشراء'],
      ),
    );
  }
  final totals = <String>[];
  final invTotal = _num(reading?['total']).toDouble();
  final invSub = _num(reading?['subtotal']).toDouble();
  final base = invSub > 0 ? invSub : invTotal;
  if (reading != null && base > 0 && (base - p.total).abs() > 0.009) {
    totals.add('إجمالي الفاتورة${invSub > 0 ? ' قبل الضريبة' : ''} ${base.toStringAsFixed(2)} وإجمالي الأمر ${p.total.toStringAsFixed(2)}');
  }
  return (lines: out, totals: totals);
}

/// Remembers the company and beneficiary account typed on a payment request
/// on the vendor, so the next form for it is filled in already.
Future<void> rememberPaymentDetails(Ref ref, String? vendorId, {String? company, String account = ''}) async {
  if (vendorId == null || !(ref.read(sessionProvider)?.canCode('vendors.write') ?? false)) return;
  final repo = ref.read(vendorsRepo);
  final v = repo.byId(vendorId);
  if (v == null) return;
  final next = v.copyWith(
    bankAccount: account.trim().isEmpty ? null : account.trim(),
    paymentCompany: company == null || company.isEmpty ? null : company,
  );
  if (next.bankAccount != v.bankAccount || next.paymentCompany != v.paymentCompany) repo.save(next);
}
