import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'domain.dart';

class TicketActions {
  TicketActions(this.ref);
  final Ref ref;

  String _nextCode() {
    final nums = ref.read(ticketsRepo).list().map((t) => int.tryParse((t.code ?? '').replaceAll(RegExp(r'\D'), '')) ?? 0);
    final max = nums.isEmpty ? 2040 : nums.reduce((a, b) => a > b ? a : b);
    return 'TCK-${max + 1}';
  }

  Future<Ticket> open(Employee e, String category, String description) async {
    final u = await requirePermission(ref, Permission.workTickets, 'فتح بلاغ');
    final t = Ticket(
      id: newId(),
      code: _nextCode(),
      employeeId: e.id,
      employeeName: e.name,
      branch: e.branch,
      category: category,
      device: e.primaryDevice,
      description: description.isEmpty ? 'بلاغ دعم فني بخصوص $category' : description,
      createdAt: DateTime.now(),
    );
    ref.read(ticketsRepo).save(t);
    await ref.read(auditServiceProvider).log(u, 'فتح بلاغ دعم فني', '${t.code} — ${e.name}');
    return t;
  }

  Future<void> setStatus(Ticket t, TicketStatus st) async {
    final u = await requirePermission(ref, Permission.workTickets, 'تحديث البلاغات');
    ref.read(ticketsRepo).save(t.withStatus(st));
    await ref.read(auditServiceProvider).log(u, st == TicketStatus.resolved ? 'إغلاق بلاغ دعم فني' : 'تحديث حالة بلاغ', '${t.code} ← ${st.label}');
  }
}

final ticketActionsProvider = Provider((ref) => TicketActions(ref));
