import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/security/auth_service.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'domain.dart';

/// An IT team member a ticket can be assigned to.
class Technician {
  const Technician(this.id, this.name);
  final String id;
  final String name;
}

/// Server mode: `it_users` pulled by sync. Standalone: the device's users.
final techniciansProvider = Provider<List<Technician>>((ref) {
  ref.watch(ticketsProvider);
  final store = ref.watch(storeProvider);
  final remote = ref.watch(supabaseProvider) != null;
  final rows = remote
      ? store
            .all('it_users')
            .where((r) => r['deleted_at'] == null && r['is_active'] != false)
            .map((r) => Technician(r['id'] as String, '${r['full_name']}'))
      : store.all(LocalAuthService.table).where((r) => r['active'] != false).map((r) => Technician(r['id'] as String, '${r['name']}'));
  return rows.toList()..sort((a, b) => a.name.compareTo(b.name));
});

String technicianName(Ref ref, String? id) =>
    id == null ? '' : ref.read(techniciansProvider).where((t) => t.id == id).firstOrNull?.name ?? '';

class TicketActions {
  TicketActions(this.ref);
  final Ref ref;

  /// Opens a ticket. The number is given by the server (or locally in standalone mode).
  Future<Ticket> open(
    Employee e,
    String category,
    String description, {
    String? assetId,
    TicketPriority priority = TicketPriority.medium,
    String? assignedTo,
  }) async {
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
      assignedTo: assignedTo,
      description: description.isEmpty ? 'بلاغ دعم فني بخصوص ${OrgData.label('ticket_category', category)}' : description,
      createdAt: DateTime.now(),
    );
    ref.read(ticketsRepo).save(t);
    await ref.read(auditServiceProvider).log(u, 'فتح بلاغ دعم فني', '${t.code} — ${e.name}');
    return t;
  }

  Ticket _with(Ticket t, Map<String, dynamic> patch) => Ticket.fromJson({...t.toJson(), ...patch});

  /// Edits the details of an open ticket.
  Future<void> edit(
    Ticket t, {
    required String category,
    required String description,
    required TicketPriority priority,
    String? assetId,
    String? employeeId,
  }) async {
    final u = await requirePermission(ref, Permission.workTickets, 'تعديل بلاغ');
    final e = employeeId == null ? null : ref.read(employeesRepo).byId(employeeId);
    ref
        .read(ticketsRepo)
        .save(
          _with(t, {
            'category': category,
            'description': description,
            'priority': priority.db,
            'asset_id': assetId,
            if (e != null) 'employee_id': e.id,
            if (e != null) 'site_id': OrgData.siteIdOf(e.branch),
          }),
        );
    await ref.read(auditServiceProvider).log(u, 'تعديل بلاغ', t.code);
  }

  Future<void> assign(Ticket t, String? technicianId) async {
    final u = await requirePermission(ref, Permission.workTickets, 'إسناد بلاغ');
    ref
        .read(ticketsRepo)
        .save(
          _with(t, {
            'assigned_it_user_id': technicianId,
            if (technicianId != null && t.status == TicketStatus.received) 'status': TicketStatus.inProgress.db,
          }),
        );
    final name = technicianName(ref, technicianId);
    await ref.read(auditServiceProvider).log(u, 'إسناد بلاغ', '${t.code} ← ${name.isEmpty ? 'بدون فني' : name}');
  }

  Future<void> setStatus(Ticket t, TicketStatus st, {String? notes}) async {
    final u = await requirePermission(ref, Permission.workTickets, 'تحديث البلاغات');
    var next = t.withStatus(st);
    if (notes != null && notes.trim().isNotEmpty) next = _with(next, {'resolution_notes': notes.trim()});
    ref.read(ticketsRepo).save(next);
    await ref
        .read(auditServiceProvider)
        .log(u, st == TicketStatus.resolved ? 'إغلاق بلاغ دعم فني' : 'تحديث حالة بلاغ', '${t.code} ← ${st.label}');
  }
}

final ticketActionsProvider = Provider((ref) => TicketActions(ref));
