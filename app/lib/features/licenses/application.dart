import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import 'domain.dart';

class LicenseActions {
  LicenseActions(this.ref);
  final Ref ref;

  Future<void> save(License l) async {
    final u = await requirePermission(ref, Permission.manageLicenses, 'إضافة التراخيص');
    ref.read(licensesRepo).save(l);
    await ref.read(auditServiceProvider).log(u, 'إضافة ترخيص', l.title);
  }

  Future<void> renew(License l, [int days = 365]) async {
    final u = await requirePermission(ref, Permission.manageLicenses, 'تجديد التراخيص');
    ref.read(licensesRepo).save(l.renewed(days));
    await ref.read(auditServiceProvider).log(u, 'تجديد ترخيص', '${l.title} (+$days يوم)');
  }

  Future<void> delete(License l) async {
    final u = await requirePermission(ref, Permission.manageLicenses, 'حذف التراخيص');
    ref.read(licensesRepo).delete(l.id);
    await ref.read(auditServiceProvider).log(u, 'حذف ترخيص', l.title);
  }
}

final licenseActionsProvider = Provider((ref) => LicenseActions(ref));
