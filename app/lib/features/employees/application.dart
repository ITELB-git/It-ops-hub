import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../devices/domain.dart';
import '../sims/domain.dart';
import 'custody.dart';
import 'domain.dart';

/// Where returned devices go: the IT department's store at the device's branch.
const itStoreLocation = 'مخزن قسم التقنية';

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
  /// Takes a device or SIM back from [e]. A device goes back to the IT
  /// department's store at the branch where it is, and its history records
  /// who received it, from whom, and what was missing ([details]).
  Future<void> takeBack(Employee e, {Device? device, Sim? sim, String missing = '', String details = ''}) async {
    final u = await requirePermission(ref, Permission.editAssets, 'استلام عهدة');
    if (device != null) {
      ref.read(devicesRepo).save(device.copyWith(clearEmployee: true, status: AssetStatus.inStock, location: itStoreLocation));
      final extra = [
        if (missing.trim().isNotEmpty) 'النواقص: ${missing.trim()}',
        if (details.trim().isNotEmpty) details.trim(),
      ].join(' • ');
      ref
          .read(assetEventsRepo)
          .save(
            AssetEvent(
              id: newId(),
              assetId: device.id,
              type: AssetEventType.returned,
              summary:
                  'استُلم من ${e.name} وأُعيد إلى $itStoreLocation في ${Branches.label(device.branch)}${extra.isEmpty ? '' : ' — $extra'}',
              details: {'from_employee': e.id, 'missing': missing.trim(), 'location_before': device.location},
              branch: device.branch,
              employeeId: e.id,
              byItUserId: u.id,
              at: DateTime.now(),
            ),
          );
    }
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

  /// Records an e-mail or a system user name (Odoo, SAP...) for the employee;
  /// [password] is encrypted in the vault.
  Future<EmployeeAccount> saveAccount(EmployeeAccount a, {String password = ''}) async {
    final u = await requirePermission(ref, Permission.editEmployees, 'تسجيل حسابات الموظفين');
    if (a.identifier.trim().isEmpty) throw StateError(a.isEmail ? 'اكتب عنوان البريد' : 'اكتب اسم المستخدم');
    final repo = ref.read(accountsRepo);
    final before = repo.byId(a.id);
    final saved = EmployeeAccount(
      id: a.id,
      employeeId: a.employeeId,
      system: a.system,
      identifier: a.identifier.trim(),
      status: a.status,
      since: a.since ?? before?.since ?? DateTime.now(),
      revokedAt: a.status == 'revoked' ? (a.revokedAt ?? DateTime.now()) : null,
      notes: a.notes,
      createdBy: before?.createdBy ?? a.createdBy ?? u.id,
    );
    repo.save(saved);
    if (password.trim().isNotEmpty) await ref.read(vaultProvider).put('employees', a.employeeId, saved.vaultKind, password.trim());
    final emp = ref.read(employeesRepo).byId(a.employeeId);
    if (saved.isEmail && emp != null && emp.email.isEmpty) {
      ref.read(employeesRepo).save(Employee.fromJson({...emp.toJson(), 'email': saved.identifier}));
    }
    await ref
        .read(auditServiceProvider)
        .log(u, before == null ? 'إضافة حساب موظف' : 'تعديل حساب موظف', '${emp?.name ?? ''}: ${saved.systemLabel} ${saved.identifier}');
    return saved;
  }

  Future<void> deleteAccount(EmployeeAccount a) async {
    final u = await requirePermission(ref, Permission.deleteRecords, 'حذف حسابات الموظفين');
    ref.read(accountsRepo).delete(a.id);
    await ref.read(auditServiceProvider).log(u, 'حذف حساب موظف', '${a.systemLabel} ${a.identifier}');
  }

  /// The manager and the IT member who recorded the account.
  bool canRevealAccount(EmployeeAccount a) {
    final u = ref.read(sessionProvider);
    return u != null && (u.can(Permission.revealSecrets) || (a.createdBy != null && a.createdBy == u.id));
  }

  Future<String?> revealAccountPassword(EmployeeAccount a) async {
    final u = ref.read(sessionProvider);
    if (!canRevealAccount(a)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', 'كشف كلمة مرور ${a.systemLabel} ${a.identifier}');
      throw AccessDenied('⛔ كلمة المرور تظهر لمدير تقنية المعلومات ولمن سجّل الحساب فقط');
    }
    final v = await ref.read(vaultProvider).reveal('employees', a.employeeId, a.vaultKind);
    await ref.read(auditServiceProvider).log(u, 'كشف كلمة مرور حساب من الخزنة', '${a.systemLabel} ${a.identifier}');
    return v;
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
