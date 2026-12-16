import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../devices/domain.dart';
import '../sims/domain.dart';
import 'custody.dart';
import 'domain.dart';

class EmployeeActions {
  EmployeeActions(this.ref);
  final Ref ref;

  Future<void> save(Employee e, {String? osPassword}) async {
    final u = await requirePermission(ref, Permission.editEmployees, 'إضافة أو تعديل الموظفين');
    final isNew = ref.read(employeesRepo).byId(e.id) == null;
    ref.read(employeesRepo).save(e);
    if (osPassword != null && osPassword.isNotEmpty) {
      await ref.read(vaultProvider).put('employees', e.id, 'os_password', osPassword);
    }
    await ref.read(auditServiceProvider).log(u, isNew ? 'إضافة موظف' : 'تعديل بيانات موظف', e.name);
  }

  Future<void> updateLiteracy(Employee e, Literacy l) async {
    final u = await requirePermission(ref, Permission.editEmployees, 'تحديث الثقافة التقنية');
    ref.read(employeesRepo).save(e.copyWith(literacy: l));
    await ref.read(auditServiceProvider).log(u, 'تحديث الثقافة التقنية', '${e.name}: ${l.label}');
  }

  Future<void> setAccessory(Employee e, AssetAccessory a, bool present) async {
    final u = await requirePermission(ref, Permission.editEmployees, 'تحديث ملحقات العهدة');
    ref.read(accessoriesRepo).save(AssetAccessory(id: a.id, assetId: a.assetId, type: a.type, isPresent: present, notes: a.notes));
    await ref.read(auditServiceProvider).log(u, 'تحديث ملحقات العهدة', '${e.name}: ${a.label} ${present ? '✓' : '✗'}');
  }

  /// Hands an asset or SIM to the employee and records the movement.
  Future<void> handover(Employee e, {Device? device, Sim? sim}) async {
    final u = await requirePermission(ref, Permission.editAssets, 'تسليم عهدة');
    if (device != null) ref.read(devicesRepo).save(device.copyWith(assignedEmployeeId: e.id));
    if (sim != null) ref.read(simsRepo).save(sim.copyWith(employeeId: e.id, status: SimStatus.active));
    _movement(e, 'handover', device: device, sim: sim, by: u.id);
    await ref.read(auditServiceProvider).log(u, 'تسليم عهدة', '${e.name}: ${device?.label ?? '${sim?.providerLabel} ${sim?.number}'}');
  }

  /// Takes an asset or SIM back to stock and records the movement with the accessories state.
  Future<void> takeBack(Employee e, {Device? device, Sim? sim, String missing = ''}) async {
    final u = await requirePermission(ref, Permission.editAssets, 'استلام عهدة');
    if (device != null) ref.read(devicesRepo).save(device.copyWith(clearEmployee: true, status: AssetStatus.inStock));
    if (sim != null) ref.read(simsRepo).save(sim.copyWith(clearEmployee: true, status: SimStatus.inactive));
    _movement(e, 'return', device: device, sim: sim, by: u.id, missing: missing);
    await ref.read(auditServiceProvider).log(u, 'استلام عهدة', '${e.name}: ${device?.label ?? '${sim?.providerLabel} ${sim?.number}'}');
  }

  void _movement(Employee e, String action, {Device? device, Sim? sim, required String by, String missing = ''}) {
    final acc = device == null
        ? const <String, dynamic>{}
        : {
            for (final a in (ref.read(accessoriesProvider).value ?? const <AssetAccessory>[]).where((a) => a.assetId == device.id))
              a.type: a.isPresent,
          };
    ref
        .read(movementsRepo)
        .save(
          CustodyMovement(
            id: newId(),
            employeeId: e.id,
            assetId: device?.id,
            simId: sim?.id,
            action: action,
            accessories: acc,
            missing: missing,
            byItUserId: by,
            at: DateTime.now(),
          ),
        );
  }

  Future<void> delete(Employee e) async {
    final u = await requirePermission(ref, Permission.deleteRecords, 'حذف الموظفين');
    ref.read(employeesRepo).delete(e.id);
    await ref.read(auditServiceProvider).log(u, 'حذف موظف', e.name);
  }

  Future<String?> revealOsPassword(Employee e) async {
    final u = await requirePermission(ref, Permission.revealSecrets, 'كشف باسويرد جهاز ${e.name}');
    final v = await ref.read(vaultProvider).reveal('employees', e.id, 'os_password');
    await ref.read(auditServiceProvider).log(u, 'كشف باسويرد من الخزنة', 'جهاز الموظف ${e.name}');
    return v;
  }

  /// Records a custody form signed on screen. The signature image is stored
  /// with its SHA-256 so any later change to the file can be detected. The
  /// form then waits for approval (status "uploaded").
  Future<ClearanceDoc> recordClearance(Employee e, Uint8List? signaturePng, ClearanceKind kind) async {
    final u = ref.read(sessionProvider);
    final client = ref.read(supabaseProvider);
    final id = newId();
    String? key;
    String? sha;
    if (signaturePng != null) {
      sha = crypto.sha256.convert(signaturePng).toString();
      key = 'clearance_docs/$id/signature.png';
      if (client != null) {
        try {
          await client.storage.from('signed-forms').uploadBinary(key, signaturePng);
        } catch (_) {
          // offline: the PDF still embeds the signature; the hash is kept for later upload
        }
      }
    }
    final custody = ref.read(custodyProvider(e.id));
    final d = ClearanceDoc(
      id: id,
      employeeId: e.id,
      kind: kind,
      status: signaturePng == null ? ClearanceStatus.printed : ClearanceStatus.uploaded,
      expected: {...custody.snapshot(e), 'signed_on_screen': signaturePng != null, 'by': u?.name},
      signedFileKey: key,
      signedFileSha256: sha,
      signedFileMime: signaturePng == null ? null : 'image/png',
      signatureDetected: signaturePng == null ? null : true,
      createdAt: DateTime.now(),
    );
    ref.read(clearanceRepo).save(d);
    await ref.read(auditServiceProvider).log(u, 'طباعة ${kind.label}', e.name);
    return d;
  }
}

final employeeActionsProvider = Provider((ref) => EmployeeActions(ref));
