import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/audit/domain.dart';
import '../features/devices/domain.dart';
import '../features/employees/domain.dart';
import '../features/licenses/domain.dart';
import '../features/procurement/domain.dart';
import '../features/procurement/vendor.dart';
import '../features/procurement/inquiry.dart';
import '../features/sims/domain.dart';
import '../features/tickets/domain.dart';
import 'config/branches.dart';
import 'security/app_user.dart';
import 'security/auth_service.dart';
import 'security/rbac.dart';
import 'security/secret_vault.dart';
import 'storage/local_store.dart';
import 'storage/repository.dart';
import 'sync/audit_service.dart';
import 'sync/sync_api.dart';
import 'sync/sync_service.dart';
import 'i18n/i18n.dart';

// ---------------------------------------------------------------------------
// Infrastructure (overridden in main.dart once opened)
// ---------------------------------------------------------------------------
final storeProvider = Provider<LocalStore>((ref) => throw UnimplementedError('storeProvider'));
final supabaseProvider = Provider<SupabaseClient?>((ref) => null);

final authServiceProvider = Provider<AuthService>((ref) {
  final c = ref.watch(supabaseProvider);
  return c == null ? LocalAuthService(ref.watch(storeProvider)) : RemoteAuthService(c);
});

final vaultProvider = Provider<SecretVault>((ref) {
  final c = ref.watch(supabaseProvider);
  return c == null ? LocalSecretVault(ref.watch(storeProvider)) : RemoteSecretVault(c);
});

final auditServiceProvider = Provider<AuditService>((ref) => AuditService(ref.watch(storeProvider), ref.watch(supabaseProvider)));

// ---------------------------------------------------------------------------
// Session & global filters
// ---------------------------------------------------------------------------
class SessionController extends Notifier<AppUser?> {
  @override
  AppUser? build() => null;

  Future<void> restore() async => state = await ref.read(authServiceProvider).restore();

  Future<void> signIn(String login, String secret) async {
    final u = await ref.read(authServiceProvider).signIn(login, secret);
    state = u;
    await ref.read(auditServiceProvider).log(u, 'تسجيل دخول', u.role.title);
  }

  Future<void> signOut() async {
    await ref.read(auditServiceProvider).log(state, 'تسجيل خروج');
    await ref.read(authServiceProvider).signOut();
    state = null;
  }
}

final sessionProvider = NotifierProvider<SessionController, AppUser?>(SessionController.new);

/// Throws [AccessDenied] (and audits the attempt) if the user lacks [p].
Future<AppUser> requirePermission(Ref ref, Permission p, String what) async {
  final u = ref.read(sessionProvider);
  if (u == null || !u.can(p)) {
    await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
    throw AccessDenied('⛔ صلاحية "${u?.role.title ?? '-'}" لا تسمح بـ: $what');
  }
  return u;
}

class BranchFilter extends Notifier<String> {
  @override
  String build() => ref.watch(sessionProvider)?.branch ?? Branches.all;
  void set(String v) => state = v;
}

final branchFilterProvider = NotifierProvider<BranchFilter, String>(BranchFilter.new);

bool inBranch(String filter, String branch) => filter == Branches.all || filter == branch;

/// Bumped when organization settings change so every screen rebuilds.
class OrgVersion extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final orgVersionProvider = NotifierProvider<OrgVersion, int>(OrgVersion.new);

// ---------------------------------------------------------------------------
// Repositories & live lists
// ---------------------------------------------------------------------------
final devicesRepo = Provider((ref) => Repository<Device>(ref.watch(storeProvider), 'assets', Device.fromJson));
final accessoriesRepo = Provider(
  (ref) => Repository<AssetAccessory>(ref.watch(storeProvider), 'asset_accessories', AssetAccessory.fromJson),
);
final employeesRepo = Provider((ref) => Repository<Employee>(ref.watch(storeProvider), 'employees', Employee.fromJson));
final simsRepo = Provider((ref) => Repository<Sim>(ref.watch(storeProvider), 'sim_cards', Sim.fromJson));
final ticketsRepo = Provider((ref) => Repository<Ticket>(ref.watch(storeProvider), 'tickets', Ticket.fromJson));
final licensesRepo = Provider((ref) => Repository<License>(ref.watch(storeProvider), 'licenses_contracts', License.fromJson));
final clearanceRepo = Provider((ref) => Repository<ClearanceDoc>(ref.watch(storeProvider), 'clearance_docs', ClearanceDoc.fromJson));
final movementsRepo = Provider(
  (ref) => Repository<CustodyMovement>(ref.watch(storeProvider), 'custody_movements', CustodyMovement.fromJson),
);
final accountsRepo = Provider(
  (ref) => Repository<EmployeeAccount>(ref.watch(storeProvider), 'employee_accounts', EmployeeAccount.fromJson),
);
final assetEventsRepo = Provider((ref) => Repository<AssetEvent>(ref.watch(storeProvider), 'asset_events', AssetEvent.fromJson));
final vendorsRepo = Provider((ref) => Repository<Vendor>(ref.watch(storeProvider), 'vendors', Vendor.fromJson));
final requestsRepo = Provider((ref) => Repository<ItRequest>(ref.watch(storeProvider), 'it_requests', ItRequest.fromJson));
final purchasesRepo = Provider((ref) => Repository<Purchase>(ref.watch(storeProvider), 'purchases', Purchase.fromJson));
final inquiriesRepo = Provider((ref) => Repository<VendorInquiry>(ref.watch(storeProvider), 'vendor_inquiries', VendorInquiry.fromJson));
final auditRepo = Provider((ref) => Repository<AuditEntry>(ref.watch(storeProvider), AuditService.table, AuditEntry.fromJson));

final devicesProvider = StreamProvider((ref) => ref.watch(devicesRepo).watch());
final employeesProvider = StreamProvider((ref) => ref.watch(employeesRepo).watch());
final simsProvider = StreamProvider((ref) => ref.watch(simsRepo).watch());
final ticketsProvider = StreamProvider((ref) => ref.watch(ticketsRepo).watch());
final licensesProvider = StreamProvider((ref) => ref.watch(licensesRepo).watch());
final accountsProvider = StreamProvider((ref) => ref.watch(accountsRepo).watch());
final assetEventsProvider = StreamProvider((ref) => ref.watch(assetEventsRepo).watch());
final vendorsProvider = StreamProvider((ref) => ref.watch(vendorsRepo).watch());
final requestsProvider = StreamProvider((ref) => ref.watch(requestsRepo).watch());
final purchasesProvider = StreamProvider((ref) => ref.watch(purchasesRepo).watch());
final inquiriesProvider = StreamProvider((ref) => ref.watch(inquiriesRepo).watch());
final auditProvider = StreamProvider((ref) => ref.watch(auditRepo).watch());

// ---------------------------------------------------------------------------
// Sync
// ---------------------------------------------------------------------------
enum SyncPhase { standalone, idle, syncing, error }

class SyncState {
  const SyncState(this.phase, {this.message, this.lastSync});
  final SyncPhase phase;
  final String? message;
  final DateTime? lastSync;
}

class SyncController extends Notifier<SyncState> {
  Timer? _timer;

  @override
  SyncState build() {
    final c = ref.watch(supabaseProvider);
    ref.onDispose(() => _timer?.cancel());
    if (c == null) return const SyncState(SyncPhase.standalone);
    return const SyncState(SyncPhase.idle);
  }

  void start(Duration every) {
    if (ref.read(supabaseProvider) == null) return;
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => syncNow());
    syncNow();
  }

  Future<void> syncNow() async {
    final c = ref.read(supabaseProvider);
    if (c == null || state.phase == SyncPhase.syncing) return;
    state = SyncState(SyncPhase.syncing, lastSync: state.lastSync);
    try {
      final r = await SyncService(ref.read(storeProvider), SupabaseSyncApi(c)).run();
      ref.read(orgVersionProvider.notifier).bump();
      state = SyncState(
        r.errors.isEmpty ? SyncPhase.idle : SyncPhase.error,
        message: tr(r.errors.isEmpty ? '↑${r.pushed} ↓${r.pulled}' : 'تعذر رفع ${r.errors.length} سجل: ${r.errors.first}'),
        lastSync: DateTime.now(),
      );
    } catch (e) {
      state = SyncState(SyncPhase.error, message: e.toString(), lastSync: state.lastSync);
    }
  }
}

final syncProvider = NotifierProvider<SyncController, SyncState>(SyncController.new);
