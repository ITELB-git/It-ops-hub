import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/signing/e_signature.dart';
import '../../core/storage/repository.dart';
import '../devices/domain.dart';
import '../employees/application.dart';
import '../employees/clearance_sheet.dart' show buildClearancePdf;
import '../employees/custody.dart';
import '../employees/domain.dart';

/// One difference between what was printed on a custody form and what was
/// read from the signed copy.
class CustodyMismatch {
  const CustodyMismatch(this.field, this.label, this.expected, this.found, {this.blocking = false});

  final String field; // e.g. assets[SN123].serial
  final String label;
  final String expected;
  final String found;

  /// A blocking difference must be fixed (or the form rejected) before approval.
  final bool blocking;

  Map<String, dynamic> toJson() => {'field': field, 'label': label, 'expected': expected, 'found': found, 'blocking': blocking};
}

String _norm(Object? v) => (v ?? '').toString().toUpperCase().replaceAll(RegExp(r'[\s\-_/.]'), '');
String _digits(Object? v) => (v ?? '').toString().replaceAll(RegExp(r'\D'), '');

List<Map<String, dynamic>> _list(Map<String, dynamic>? m, String k) => [
  for (final x in (m?[k] as List?) ?? const [])
    if (x is Map) Map<String, dynamic>.from(x),
];

/// Compares the printed snapshot with the reading of the signed copy.
List<CustodyMismatch> compareCustody(Map<String, dynamic> expected, Map<String, dynamic>? found) {
  if (found == null) return const [CustodyMismatch('form', 'بيانات النموذج', 'مقروءة', 'لم تُقرأ بعد', blocking: true)];
  final out = <CustodyMismatch>[];

  if (found['signature_present'] != true) {
    out.add(const CustodyMismatch('signature', 'توقيع الموظف', 'موجود', 'غير ظاهر', blocking: true));
  }

  final ee = Map<String, dynamic>.from((expected['employee'] as Map?) ?? const {});
  final fe = Map<String, dynamic>.from((found['employee'] as Map?) ?? const {});
  final en = (ee['name'] ?? '').toString().trim();
  final fn = (fe['name'] ?? '').toString().trim();
  if (en.isNotEmpty && fn.isNotEmpty && !_norm(en).contains(_norm(fn)) && !_norm(fn).contains(_norm(en))) {
    out.add(CustodyMismatch('employee.name', 'اسم الموظف', en, fn, blocking: true));
  }
  final ec = _norm(ee['code']);
  final fc = _norm(fe['code']);
  if (ec.isNotEmpty && fc.isNotEmpty && ec != fc) {
    out.add(CustodyMismatch('employee.code', 'الرقم الوظيفي', '${ee['code']}', '${fe['code']}', blocking: true));
  }

  // Assets: matched by serial, then by tag.
  final fa = _list(found, 'assets');
  final used = <int>{};
  for (final a in _list(expected, 'assets')) {
    final serial = _norm(a['serial']);
    final tag = _norm(a['tag']);
    var i = fa.indexWhere((x) => serial.isNotEmpty && _norm(x['serial']) == serial);
    if (i < 0) i = fa.indexWhere((x) => tag.isNotEmpty && _norm(x['tag']) == tag);
    final name = [a['model'], a['tag']].where((x) => x != null && '$x'.isNotEmpty).join(' · ');
    if (i < 0) {
      out.add(
        CustodyMismatch(
          'assets[${a['id']}]',
          'جهاز في العهدة',
          '$name ${a['serial'] ?? ''}'.trim(),
          'غير موجود في النموذج الموقّع',
          blocking: true,
        ),
      );
      continue;
    }
    used.add(i);
    final fs = _norm(fa[i]['serial']);
    if (serial.isNotEmpty && fs.isNotEmpty && fs != serial) {
      out.add(
        CustodyMismatch('assets[${a['id']}].serial', 'الرقم التسلسلي — $name', '${a['serial']}', '${fa[i]['serial']}', blocking: true),
      );
    }
  }
  for (var i = 0; i < fa.length; i++) {
    if (used.contains(i)) continue;
    final x = fa[i];
    out.add(
      CustodyMismatch(
        'assets[+$i]',
        'جهاز في النموذج غير مسجل',
        '—',
        [x['category'], x['model'], x['serial']].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
      ),
    );
  }

  // SIM cards: matched by the last 9 digits of the number, or the ICCID.
  final fsims = _list(found, 'sims');
  for (final sim in _list(expected, 'sims')) {
    final n = _digits(sim['number']);
    final key = n.length > 9 ? n.substring(n.length - 9) : n;
    final ok = fsims.any((x) {
      final d = _digits(x['number']);
      return (key.isNotEmpty && d.endsWith(key)) || (_norm(sim['iccid']).isNotEmpty && _norm(x['iccid']) == _norm(sim['iccid']));
    });
    if (!ok) out.add(CustodyMismatch('sims[${sim['id']}]', 'شريحة في العهدة', '${sim['number']}', 'غير موجودة في النموذج الموقّع'));
  }

  // Accessories marked missing on the signed copy.
  for (final x in _list(found, 'accessories')) {
    if (x['present'] == false) {
      out.add(CustodyMismatch('accessories[${x['asset_tag']}:${x['type']}]', 'ملحق ناقص', 'موجود', '${x['type']} (${x['asset_tag']})'));
    }
  }
  return out;
}

class CustodyDocActions {
  CustodyDocActions(this.ref);
  final Ref ref;

  SupabaseClient? get _client => ref.read(supabaseProvider);

  static String mimeFor(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.pdf')) return 'application/pdf';
    if (n.endsWith('.png')) return 'image/png';
    return 'image/jpeg';
  }

  Future<void> _need(String code, String what) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode(code)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
      throw AccessDenied('لا تملك صلاحية $what');
    }
  }

  /// Attaches the signed scan (image or PDF) to [doc], or to a new form for
  /// [employee] when [doc] is null. The file's SHA-256 is kept so any later
  /// change to the stored copy can be detected.
  Future<ClearanceDoc> uploadSigned({
    ClearanceDoc? doc,
    Employee? employee,
    ClearanceKind kind = ClearanceKind.handover,
    required String fileName,
    required Uint8List bytes,
  }) async {
    await _need('custody.write', 'رفع نموذج عهدة موقّع');
    if (bytes.length > 20 * 1024 * 1024) throw StateError('حجم الملف أكبر من 20 ميجابايت');
    if (doc != null && !doc.isOpen) throw StateError('هذا النموذج ${doc.status.label} ولا يمكن تغييره');
    final sha = crypto.sha256.convert(bytes).toString();
    final mime = mimeFor(fileName);
    final id = doc?.id ?? newId();
    final ext = mime == 'application/pdf' ? 'pdf' : (mime == 'image/png' ? 'png' : 'jpg');
    final key = 'clearance_docs/$id/signed-${sha.substring(0, 12)}.$ext';
    final c = _client;
    if (c != null) {
      await c.storage.from('signed-forms').uploadBinary(key, bytes, fileOptions: FileOptions(contentType: mime, upsert: true));
    } else {
      // Standalone: keep the file on this device.
      ref.read(storeProvider).setMeta('file:$key', base64Encode(bytes));
    }
    final base =
        doc ??
        ClearanceDoc(
          id: id,
          employeeId: employee!.id,
          kind: kind,
          expected: {...ref.read(custodyProvider(employee.id)).snapshot(employee), 'by': ref.read(sessionProvider)?.name},
          createdAt: DateTime.now(),
        );
    final d = base.copyWith(
      status: ClearanceStatus.uploaded,
      signedFileKey: key,
      signedFileSha256: sha,
      signedFileMime: mime,
      uploadedAt: DateTime.now(),
    );
    ref.read(clearanceRepo).save(d);
    final name = ref.read(employeesRepo).byId(d.employeeId)?.name ?? '';
    await ref.read(auditServiceProvider).log(ref.read(sessionProvider), 'رفع نموذج عهدة موقّع', '${d.kind.label} — $name');
    return d;
  }

  /// Reads the signed copy with the server's AI extraction. Returns false
  /// when extraction is not available (standalone mode or not configured on
  /// the server): the technician then enters the reading by hand.
  Future<bool> extract(ClearanceDoc doc) async {
    await _need('custody.write', 'قراءة نموذج عهدة');
    final c = _client;
    if (c == null) return false;
    await ref.read(syncProvider.notifier).syncNow(); // the form must exist on the server
    try {
      final r = await c.functions.invoke('extract-custody', body: {'doc_id': doc.id});
      final data = Map<String, dynamic>.from(r.data as Map);
      final extracted = Map<String, dynamic>.from(data['extracted'] as Map);
      ref
          .read(clearanceRepo)
          .save(
            doc.copyWith(
              status: ClearanceStatus.extracted,
              extracted: extracted,
              confidence: data['confidence'] is Map ? Map<String, dynamic>.from(data['confidence'] as Map) : null,
              signatureDetected: data['signature_detected'] == true,
            ),
          );
      return true;
    } on FunctionException catch (e) {
      if (e.status == 501) return false;
      final d = e.details;
      throw StateError(d is Map && d['error'] != null ? '${d['error']}' : 'تعذرت قراءة النموذج (${e.status})');
    }
  }

  /// Stores a reading typed or corrected by the technician.
  Future<ClearanceDoc> saveReading(ClearanceDoc doc, Map<String, dynamic> reading, {required String provider}) async {
    await _need('custody.write', 'إدخال بيانات نموذج عهدة');
    final d = doc.copyWith(
      status: ClearanceStatus.extracted,
      extracted: reading,
      extractionProvider: provider,
      signatureDetected: reading['signature_present'] == true,
    );
    ref.read(clearanceRepo).save(d);
    return d;
  }

  /// The technician confirms the reading matches the paper (or accepts the
  /// listed non-blocking differences).
  Future<ClearanceDoc> verify(ClearanceDoc doc) async {
    await _need('custody.verify', 'التحقق من نماذج العهد');
    if (!doc.hasSignedFile) throw StateError('لم يُرفع الملف الموقّع بعد');
    final diffs = compareCustody(doc.expected, doc.extracted);
    final blocking = diffs.where((m) => m.blocking).toList();
    if (blocking.isNotEmpty) {
      throw StateError('لا يمكن التحقق: ${blocking.map((m) => m.label).join('، ')}');
    }
    final d = doc.copyWith(status: ClearanceStatus.verified, mismatches: [for (final m in diffs) m.toJson()], verifiedAt: DateTime.now());
    ref.read(clearanceRepo).save(d);
    await ref.read(auditServiceProvider).log(ref.read(sessionProvider), 'تحقق من نموذج عهدة', doc.number ?? doc.id.substring(0, 8));
    return d;
  }

  /// Approves the form and applies the signed data to the employee file:
  /// accessories marked missing, returned devices and SIMs back to stock.
  Future<ClearanceDoc> approve(ClearanceDoc doc) async {
    await _need('custody.approve', 'اعتماد نماذج العهد');
    if (doc.status != ClearanceStatus.verified) throw StateError('يجب التحقق من النموذج قبل اعتماده');
    final u = ref.read(sessionProvider)!;
    final e = ref.read(employeesRepo).byId(doc.employeeId);
    final found = doc.extracted ?? const <String, dynamic>{};
    final devices = (ref.read(devicesRepo).list()).where((d) => d.assignedEmployeeId == doc.employeeId).toList();
    final sims = ref.read(simsRepo).list().where((s) => s.employeeId == doc.employeeId).toList();
    final accessories = ref.read(accessoriesRepo).list();

    Device? deviceFor(Map<String, dynamic> x) {
      final s = _norm(x['serial'] ?? x['asset_tag']);
      final t = _norm(x['tag'] ?? x['asset_tag']);
      return devices
          .where(
            (d) => (x['id'] != null && x['id'] == d.id) || (s.isNotEmpty && _norm(d.serial) == s) || (t.isNotEmpty && _norm(d.code) == t),
          )
          .firstOrNull;
    }

    // Accessories: the signed copy is the reference.
    for (final x in _list(found, 'accessories')) {
      final d = deviceFor(x);
      if (d == null) continue;
      final type = _norm(x['type']);
      for (final a in accessories.where((a) => a.assetId == d.id && (_norm(a.type) == type || _norm(a.label) == type))) {
        final present = x['present'] != false;
        if (a.isPresent != present) {
          ref.read(accessoriesRepo).save(AssetAccessory(id: a.id, assetId: a.assetId, type: a.type, isPresent: present, notes: a.notes));
        }
      }
    }

    // Returns: devices marked returned (all of them for a final clearance).
    final returning = doc.kind == ClearanceKind.returned || doc.kind == ClearanceKind.clearance;
    if (returning && e != null) {
      final actions = ref.read(employeeActionsProvider);
      // A return form returns the devices printed on it, unless the signed
      // copy says a device was kept (returned: false).
      final printed = {for (final a in _list(doc.expected, 'assets')) ?deviceFor(a)?.id};
      for (final d in devices) {
        final x = _list(found, 'assets').where((a) => deviceFor(a)?.id == d.id).firstOrNull;
        final back = switch (doc.kind) {
          ClearanceKind.clearance => true,
          _ => x?['returned'] == true || (x?['returned'] != false && (x != null || printed.contains(d.id))),
        };
        if (back) {
          final condition = '${x?['condition'] ?? ''}'.trim();
          await actions.takeBack(
            e,
            device: d,
            missing: '${found['missing_items_notes'] ?? ''}',
            details: ['بنموذج ${doc.number ?? doc.kind.label}', if (condition.isNotEmpty) 'الحالة عند الاستلام: $condition'].join(' • '),
          );
        }
      }
      if (doc.kind == ClearanceKind.clearance) {
        for (final s in sims) {
          await actions.takeBack(e, sim: s);
        }
      }
    }

    ref
        .read(movementsRepo)
        .save(
          CustodyMovement(
            id: newId(),
            employeeId: doc.employeeId,
            docId: doc.id,
            action: doc.kind == ClearanceKind.clearance ? 'clearance' : (returning ? 'return' : 'handover'),
            missing: '${found['missing_items_notes'] ?? ''}',
            byItUserId: u.id,
            at: DateTime.now(),
          ),
        );

    final notes = '${found['missing_items_notes'] ?? ''}'.trim();
    final d = doc.copyWith(status: ClearanceStatus.approved, approvedAt: DateTime.now(), missingNotes: notes.isEmpty ? null : notes);
    ref.read(clearanceRepo).save(d);
    await ref.read(auditServiceProvider).log(u, 'اعتماد نموذج عهدة', '${doc.kind.label} — ${e?.name ?? ''}');
    return d;
  }

  Future<ClearanceDoc> reject(ClearanceDoc doc, String reason) async {
    await _need('custody.approve', 'رفض نماذج العهد');
    if (reason.trim().isEmpty) throw StateError('اكتب سبب الرفض');
    final d = doc.copyWith(status: ClearanceStatus.rejected, rejectionReason: reason.trim());
    ref.read(clearanceRepo).save(d);
    await ref.read(auditServiceProvider).log(ref.read(sessionProvider), 'رفض نموذج عهدة', reason.trim());
    return d;
  }

  /// Bytes of the signed copy, for preview.
  /// Signs a custody form on the spot: the employee signs on the screen and
  /// the IT member live or with their saved signature. The signed PDF becomes
  /// the form's signed copy, each signature is kept as evidence, and the
  /// reading is the printed snapshot itself, so the form goes straight to
  /// verification and approval. A printed [doc] waiting for its signature can
  /// be signed this way instead of on paper.
  Future<ClearanceDoc> signOnScreen({
    ClearanceDoc? doc,
    required Employee e,
    ClearanceKind kind = ClearanceKind.handover,
    required SignatureMark employee,
    SignatureMark? it,
  }) async {
    await _need('custody.write', 'توقيع نماذج العهد');
    if (doc != null && !doc.isOpen) throw StateError('هذا النموذج ${doc.status.label} ولا يمكن تغييره');
    var d = doc ?? await ref.read(employeeActionsProvider).recordClearance(e, kind);
    final pdf = await buildClearancePdf(e, ref.read(custodyProvider(e.id)), d.kind, employee: employee, it: it, docNumber: d.number);
    d = await uploadSigned(doc: d, fileName: 'signed-on-screen.pdf', bytes: pdf);
    final sig = ref.read(eSignaturesProvider);
    await sig.record(employee, docType: 'custody', docRef: d.id, employeeId: e.id);
    if (it != null) await sig.record(it, docType: 'custody', docRef: d.id);
    return saveReading(d, readingFromSnapshot(d, signed: true), provider: 'on_screen');
  }

  Future<Uint8List?> signedFile(ClearanceDoc doc) async {
    final key = doc.signedFileKey;
    if (key == null) return null;
    final c = _client;
    if (c != null) return c.storage.from('signed-forms').download(key);
    final raw = ref.read(storeProvider).meta('file:$key');
    if (raw == null || raw.isEmpty) return null;
    return base64Decode(raw);
  }
}

final custodyDocActionsProvider = Provider((ref) => CustodyDocActions(ref));

/// The reading of a form that matches what was printed on it: a return or
/// clearance returns every printed device unless unticked later.
Map<String, dynamic> readingFromSnapshot(ClearanceDoc d, {bool signed = false}) {
  final exp = d.expected;
  String tagOf(Object? assetId) {
    for (final a in (exp['assets'] as List?) ?? const []) {
      if ((a as Map)['id'] == assetId) return '${a['serial'] ?? a['tag'] ?? ''}';
    }
    return '';
  }

  return {
    'employee': Map<String, dynamic>.from((exp['employee'] as Map?) ?? const {}),
    'assets': [
      for (final a in (exp['assets'] as List?) ?? const [])
        {
          'id': (a as Map)['id'],
          'tag': a['tag'] ?? '',
          'category': a['category'] ?? '',
          'model': a['model'] ?? '',
          'serial': a['serial'] ?? '',
          'returned': d.kind == ClearanceKind.returned || d.kind == ClearanceKind.clearance,
        },
    ],
    'sims': [
      for (final s in (exp['sims'] as List?) ?? const [])
        {'provider': (s as Map)['provider'] ?? '', 'number': s['number'] ?? '', 'iccid': s['iccid'] ?? ''},
    ],
    'accessories': [
      for (final x in (exp['accessories'] as List?) ?? const [])
        {'asset_tag': tagOf((x as Map)['asset_id']), 'type': x['type'] ?? '', 'present': x['present'] != false},
    ],
    'signature_present': signed,
    'missing_items_notes': '',
  };
}
