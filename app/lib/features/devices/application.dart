import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import 'domain.dart';

/// Use cases for devices: every action checks the role and writes the audit trail.
class DeviceActions {
  DeviceActions(this.ref);
  final Ref ref;

  Future<void> save(Device d, {String? secret}) async {
    final u = await requirePermission(ref, Permission.editAssets, 'إضافة أو تعديل الأجهزة');
    final isNew = ref.read(devicesRepo).byId(d.id) == null;
    ref.read(devicesRepo).save(d);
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
