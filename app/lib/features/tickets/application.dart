import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'domain.dart';

class TicketActions {
  TicketActions(this.ref);
  final Ref ref;

  /// Opens a ticket. The number is given by the server (or locally in standalone mode).
  Future<Ticket> open(Employee e, String category, String description,
      {String? assetId, TicketPriority priority = TicketPriority.medium}) async {
    final u = await requirePermission(ref, Permission.workTickets, 'فتح بلاغ');
    final standalone = ref.read(supabaseProvider) == null;
    final nums = ref.read(ticketsRepo).list().map((t) => t.number ?? 0);
    final t = Ticket(
      id: newId(),
      number: standalone ? (nums.isEmpty ? 1 : nums.reduce((a, b) => a > b ? a : b) + 1) : null,
      employeeId: e.id,
      branch: e.branch,
      category: category,
      assetId: assetId,
      priority: priority,
      description: description.isEmpty ? 'بلاغ دعم فني بخصوص ${OrgData.label('ticket_category', category)}' : description,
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
