import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../di.dart';
import '../io/stored_files.dart';
import '../storage/repository.dart';
import '../utils/json.dart';

/// How a signature was placed on a document.
enum SignMethod {
  live('live', 'وُقّع لحظياً على الشاشة'),
  saved('saved', 'توقيع إلكتروني محفوظ');

  const SignMethod(this.db, this.label);
  final String db;
  final String label;
  static SignMethod parse(String? v) => values.firstWhere((x) => x.db == v, orElse: () => live);
}

/// Who signs, as printed under the signature.
enum SignerRole {
  employee('employee', 'الموظف'),
  itStaff('it_staff', 'موظف تقنية المعلومات'),
  requester('requester', 'مقدم الطلب');

  const SignerRole(this.db, this.label);
  final String db;
  final String label;
  static SignerRole parse(String? v) => values.firstWhere((x) => x.db == v, orElse: () => employee);
}

/// A signature captured for a document, before or after it is recorded.
class SignatureMark {
  SignatureMark({required this.png, required this.signer, required this.role, required this.method, DateTime? at})
    : at = at ?? DateTime.now();
  final Uint8List png;
  final String signer;
  final SignerRole role;
  final SignMethod method;
  final DateTime at;

  late final String sha256 = crypto.sha256.convert(png).toString();

  /// The line printed under the signature on the PDF.
  String get stamp => '${method.label} • $signer • ${intl.DateFormat('yyyy/MM/dd HH:mm').format(at)} • بصمة ${sha256.substring(0, 12)}';
}

/// Evidence of a signature placed on a document (server `document_signatures`).
class DocumentSignature implements Entity {
  DocumentSignature({
    required this.id,
    required this.docType,
    required this.docRef,
    required this.role,
    required this.signer,
    this.employeeId,
    this.itUserId,
    required this.method,
    required this.imageKey,
    required this.imageSha256,
    required this.signedAt,
    this.device = '',
  });

  @override
  final String id;
  final String docType; // custody | financial_approval
  final String docRef;
  final SignerRole role;
  final String signer;
  final String? employeeId;
  final String? itUserId;
  final SignMethod method;
  final String imageKey;
  final String imageSha256;
  final DateTime signedAt;
  final String device;

  factory DocumentSignature.fromJson(Map<String, dynamic> j) => DocumentSignature(
    id: s(j, 'id'),
    docType: s(j, 'doc_type'),
    docRef: s(j, 'doc_ref'),
    role: SignerRole.parse(sn(j, 'signer_role')),
    signer: s(j, 'signer_name'),
    employeeId: sn(j, 'employee_id'),
    itUserId: sn(j, 'it_user_id'),
    method: SignMethod.parse(sn(j, 'method')),
    imageKey: s(j, 'image_key'),
    imageSha256: s(j, 'image_sha256'),
    signedAt: dt(j, 'signed_at') ?? DateTime.now(),
    device: s(j, 'device'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'doc_type': docType,
    'doc_ref': docRef,
    'signer_role': role.db,
    'signer_name': signer,
    'employee_id': employeeId,
    'it_user_id': itUserId,
    'method': method.db,
    'image_key': imageKey,
    'image_sha256': imageSha256,
    'signed_at': signedAt.toUtc().toIso8601String(),
    'device': device.isEmpty ? null : device,
  };
}

final documentSignaturesRepo = Provider(
  (ref) => Repository<DocumentSignature>(ref.watch(storeProvider), 'document_signatures', DocumentSignature.fromJson),
);

/// Saved signatures and signatures placed on documents.
class ESignatures {
  ESignatures(this.ref);
  final Ref ref;

  static String _meta(String uid) => 'sig.$uid';

  /// Where the signed-in member's saved signature is kept, if they have one.
  String? myKey() {
    final u = ref.read(sessionProvider);
    if (u == null) return null;
    final store = ref.read(storeProvider);
    final local = store.meta(_meta(u.id));
    if (local != null) return local.isEmpty ? null : local;
    return sn(store.get('it_users', u.id) ?? const {}, 'signature_key');
  }

  Future<Uint8List?> mine() async {
    final k = myKey();
    return k == null ? null : ref.read(storedFilesProvider).get(k);
  }

  /// Saves (or replaces) the signed-in member's own signature image.
  Future<void> saveMine(Uint8List png, {String mime = 'image/png'}) async {
    final u = ref.read(sessionProvider);
    if (u == null) throw StateError('سجّل الدخول أولاً');
    if (png.length > 2 * 1024 * 1024) throw StateError('صورة التوقيع أكبر من 2 ميجابايت');
    final sha = crypto.sha256.convert(png).toString();
    final key = 'signatures/${u.id}/signature-${sha.substring(0, 12)}.${StoredFiles.extOf(mime)}';
    await ref.read(storedFilesProvider).put(key, png, mime);
    await ref.read(supabaseProvider)?.rpc('set_my_signature', params: {'p_key': key, 'p_sha256': sha});
    ref.read(storeProvider).setMeta(_meta(u.id), key);
    ref.invalidate(mySignatureProvider);
    await ref.read(auditServiceProvider).log(u, 'حفظ التوقيع الإلكتروني');
  }

  Future<void> deleteMine() async {
    final u = ref.read(sessionProvider);
    if (u == null) return;
    await ref.read(supabaseProvider)?.rpc('set_my_signature', params: {'p_key': null, 'p_sha256': null});
    ref.read(storeProvider).setMeta(_meta(u.id), '');
    ref.invalidate(mySignatureProvider);
    await ref.read(auditServiceProvider).log(u, 'حذف التوقيع الإلكتروني');
  }

  /// A mark made with the signed-in member's saved signature.
  Future<SignatureMark> savedMark(SignerRole role) async {
    final u = ref.read(sessionProvider);
    final png = await mine();
    if (u == null || png == null) throw StateError('لا يوجد توقيع إلكتروني محفوظ. احفظه من الإعدادات ← توقيعي الإلكتروني');
    return SignatureMark(png: png, signer: u.name, role: role, method: SignMethod.saved);
  }

  /// Keeps [m] as evidence that it was placed on the document.
  Future<DocumentSignature> record(SignatureMark m, {required String docType, required String docRef, String? employeeId}) async {
    final u = ref.read(sessionProvider);
    final id = newId();
    final key = 'signatures/docs/$docType/$id.png';
    await ref.read(storedFilesProvider).put(key, m.png, 'image/png');
    final d = DocumentSignature(
      id: id,
      docType: docType,
      docRef: docRef,
      role: m.role,
      signer: m.signer,
      employeeId: employeeId,
      itUserId: m.role == SignerRole.employee && m.method == SignMethod.live ? null : u?.id,
      method: m.method,
      imageKey: key,
      imageSha256: m.sha256,
      signedAt: m.at,
      device: kIsWeb ? 'web' : defaultTargetPlatform.name,
    );
    ref.read(documentSignaturesRepo).save(d);
    await ref.read(auditServiceProvider).log(u, 'توقيع مستند', '${m.role.label}: ${m.signer} — ${m.method.label} — $docRef');
    return d;
  }

  List<DocumentSignature> forDoc(String docType, String docRef) =>
      ref.read(documentSignaturesRepo).list().where((x) => x.docType == docType && x.docRef == docRef).toList()
        ..sort((a, b) => a.signedAt.compareTo(b.signedAt));

  /// The recorded signature of [role] on a document, ready to print again.
  Future<SignatureMark?> markOf(String docType, String docRef, SignerRole role) async {
    final d = forDoc(docType, docRef).where((x) => x.role == role).lastOrNull;
    if (d == null) return null;
    final png = await ref.read(storedFilesProvider).get(d.imageKey);
    return png == null ? null : SignatureMark(png: png, signer: d.signer, role: d.role, method: d.method, at: d.signedAt.toLocal());
  }
}

final eSignaturesProvider = Provider((ref) => ESignatures(ref));

/// The signed-in member's saved signature image (null when none).
final mySignatureProvider = FutureProvider<Uint8List?>((ref) {
  ref.watch(sessionProvider);
  return ref.read(eSignaturesProvider).mine();
});
