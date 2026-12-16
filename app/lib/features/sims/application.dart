import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import 'domain.dart';

class SimActions {
  SimActions(this.ref);
  final Ref ref;

  Future<void> save(Sim s) async {
    final u = await requirePermission(ref, Permission.editAssets, 'إضافة الشرائح');
    ref.read(simsRepo).save(s);
    await ref.read(auditServiceProvider).log(u, 'حفظ شريحة', '${s.providerLabel} ${s.number}');
  }

  Future<void> toggle(Sim s) async {
    final u = await requirePermission(ref, Permission.toggleSimStatus, 'تغيير حالة الشريحة');
    final t = s.toggled();
    ref.read(simsRepo).save(t);
    await ref.read(auditServiceProvider).log(u, 'تحديث حالة شريحة', '${s.number} ← ${t.status.label}');
  }

  Future<void> delete(Sim s) async {
    final u = await requirePermission(ref, Permission.deleteRecords, 'حذف الشرائح');
    ref.read(simsRepo).delete(s.id);
    await ref.read(auditServiceProvider).log(u, 'حذف شريحة', s.number);
  }
}

final simActionsProvider = Provider((ref) => SimActions(ref));
