import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/io/stored_files.dart';
import '../../core/storage/local_store.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../devices/application.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import 'domain.dart';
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
    if (r.status != RequestStatus.approved && r.status != RequestStatus.ready && r.status != RequestStatus.ordered) {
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
      if (r != null && r.status == RequestStatus.approved) repo.save(r.copyWith(status: RequestStatus.ordered, purchaseId: p.id));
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

  /// Receives the order: every line with a device category becomes
  /// [PurchaseItem.quantity] new devices in stock (condition "new", the line's
  /// specs, cost and date), and linked requests become "ready to hand over".
  /// Returns the devices created.
  Future<List<Device>> receive(Purchase p, {String invoiceNumber = ''}) async {
    await _need('procurement.write', 'استلام المشتريات');
    if (p.status != PurchaseStatus.ordered && p.status != PurchaseStatus.approved) {
      throw StateError('لا يمكن استلام أمر شراء ${p.status.label}');
    }
    final created = <Device>[];
    final today = DateTime.now();
    final date = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    var seq = DateTime.now().millisecondsSinceEpoch % 100000;
    for (final i in p.items) {
      if (i.received || i.category == null) continue;
      for (var n = 0; n < i.quantity; n++) {
        final d = Device(
          id: newId(),
          code: 'DEV-${seq++}',
          category: i.category!,
          model: i.description,
          branch: p.branch,
          status: AssetStatus.inStock,
          condition: 'new',
          hw: DeviceType.ofCategory(i.category!) == DeviceType.computer ? i.hw : const {},
          notes: 'مستلم من أمر الشراء ${p.code}${p.vendor.isEmpty ? '' : ' — المورد: ${p.vendor}'}',
        );
        await ref.read(deviceActionsProvider).save(d);
        writeRow(ref.read(storeProvider), 'assets', {'id': d.id, 'purchase_date': date, 'purchase_cost': i.unitPrice});
        created.add(d);
      }
    }
    ref
        .read(purchasesRepo)
        .save(
          p.copyWith(
            status: PurchaseStatus.received,
            receivedDate: today,
            invoiceNumber: invoiceNumber.trim().isEmpty ? null : invoiceNumber.trim(),
            items: [for (final i in p.items) i.copyWith(received: true)],
          ),
        );
    final requests = ref.read(requestsRepo);
    for (final id in p.requestIds) {
      final r = requests.byId(id);
      if (r != null && (r.status == RequestStatus.ordered || r.status == RequestStatus.approved)) {
        requests.save(r.copyWith(status: RequestStatus.ready, purchaseId: p.id));
      }
    }
    await _log('استلام مشتريات', '${p.code} — ${created.length} جهاز أُضيف للمخزن');
    return created;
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
