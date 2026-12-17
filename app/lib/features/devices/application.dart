import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'domain.dart';

/// Use cases for devices: every action checks the role and writes the audit trail.
class DeviceActions {
  DeviceActions(this.ref);
  final Ref ref;

  Future<void> save(Device d, {String? secret}) async {
    final u = await requirePermission(ref, Permission.editAssets, 'إضافة أو تعديل الأجهزة');
    final before = ref.read(devicesRepo).byId(d.id);
    final isNew = before == null;
    ref.read(devicesRepo).save(d);
    _recordCustody(before?.assignedEmployeeId, d, u.id);
    if (isNew) _addDefaultAccessories(d);
    if (secret != null && secret.isNotEmpty) {
      await ref.read(vaultProvider).put('devices', d.id, d.type.secretKind, secret);
    }
    await ref
        .read(auditServiceProvider)
        .log(
          u,
          isNew ? 'إضافة جهاز جديد' : 'تعديل جهاز',
          '${d.model} — ${d.branch}${secret != null && secret.isNotEmpty ? ' (تم تشفير كلمة المرور)' : ''}',
        );
  }

  /// Custody log for a change of holder made from the device form:
  /// stock → employee = handover, employee → stock = return,
  /// employee A → employee B = return from A + transfer to B.
  void _recordCustody(String? from, Device d, String by) {
    final to = d.assignedEmployeeId;
    if (from == to) return;
    final acc = {for (final a in ref.read(accessoriesRepo).list().where((a) => a.assetId == d.id)) a.type: a.isPresent};
    void add(String emp, String action, {String missing = ''}) => ref
        .read(movementsRepo)
        .save(
          CustodyMovement(
            id: newId(),
            employeeId: emp,
            assetId: d.id,
            action: action,
            accessories: acc,
            missing: missing,
            byItUserId: by,
            at: DateTime.now(),
          ),
        );
    if (from != null) {
      final toName = to == null ? '' : (ref.read(employeesRepo).byId(to)?.name ?? '');
      add(from, 'return', missing: toName.isEmpty ? '' : 'محوّل إلى $toName');
    }
    if (to != null) add(to, from == null ? 'handover' : 'transfer');
  }

  void _addDefaultAccessories(Device d) {
    final repo = ref.read(accessoriesRepo);
    for (final t in AssetAccessory.defaultsFor(d.category)) {
      repo.save(AssetAccessory(id: newId(), assetId: d.id, type: t));
    }
  }

  Future<void> delete(Device d) async {
    final u = await requirePermission(ref, Permission.deleteRecords, 'حذف الأصول');
    ref.read(devicesRepo).delete(d.id);
    await ref.read(auditServiceProvider).log(u, 'حذف جهاز', d.model);
  }

  Future<String?> reveal(Device d) async {
    final u = await requirePermission(ref, Permission.revealSecrets, 'كشف كلمة مرور ${d.model}');
    final v = await ref.read(vaultProvider).reveal('devices', d.id, d.type.secretKind);
    await ref.read(auditServiceProvider).log(u, 'كشف باسويرد من الخزنة', d.model);
    return v;
  }
}

final deviceActionsProvider = Provider((ref) => DeviceActions(ref));
