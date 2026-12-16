import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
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

  Future<void> updateAccessories(Employee e, Employee updated) async {
    final u = await requirePermission(ref, Permission.editEmployees, 'تحديث ملحقات العهدة');
    final status = updated.missingAccessories.isEmpty
        ? 'مكتملة'
        : '⚠️ ناقص: ${updated.missingAccessories.join('، ')}';
    ref.read(employeesRepo).save(updated.copyWith(custodyStatus: e.custodyStatus.contains('🚨') ? e.custodyStatus : status));
    await ref.read(auditServiceProvider).log(u, 'تحديث ملحقات العهدة', e.name);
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

  /// Saves a signed clearance / handover form and returns it.
  Future<ClearanceReport> recordClearance(Employee e, Uint8List? signaturePng, String kind) async {
    final u = ref.read(sessionProvider);
    String? path;
    final client = ref.read(supabaseProvider);
    final id = newId();
    if (signaturePng != null && client != null) {
      path = '${e.id}/$id.png';
      try {
        await client.storage.from('signatures').uploadBinary(path, signaturePng);
      } catch (_) {
        path = null; // offline: the PDF still embeds the signature
      }
    }
    final r = ClearanceReport(
      id: id,
      employeeId: e.id,
      kind: kind,
      signaturePath: path,
      snapshot: e.toJson(),
      signedBy: u?.name,
      createdAt: DateTime.now(),
    );
    ref.read(clearanceRepo).save(r);
    await ref.read(auditServiceProvider).log(u, kind == 'clearance' ? 'طباعة تقرير إخلاء طرف' : 'طباعة نموذج استلام عهدة', e.name);
    return r;
  }
}

final employeeActionsProvider = Provider((ref) => EmployeeActions(ref));
