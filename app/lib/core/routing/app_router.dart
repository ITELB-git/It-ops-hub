import '../../features/staff_app/staff_app_page.dart';
import '../../features/cards/cards_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/audit/audit_page.dart';
import '../../features/auth/login_page.dart';
import '../../features/custody/custody_docs_page.dart';
import '../../features/dashboard/dashboard_page.dart';
import '../../features/devices/devices_page.dart';
import '../../features/employees/employee_profile_page.dart';
import '../../features/employees/employees_page.dart';
import '../../features/licenses/licenses_page.dart';
import '../../features/strategy/strategy_page.dart';
import '../../features/procurement/procurement_page.dart';
import '../../features/reports/reports_page.dart';
import '../../features/settings/settings_page.dart';
import '../../features/sims/sims_page.dart';
import '../../features/team/team_page.dart';
import '../../features/tickets/tickets_page.dart';
import '../di.dart';
import '../layout/adaptive_shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final signedIn = ValueNotifier<bool>(ref.read(sessionProvider) != null);
  ref.listen(sessionProvider, (_, u) => signedIn.value = u != null);
  ref.onDispose(signedIn.dispose);

  NoTransitionPage<void> page(Widget w) => NoTransitionPage(child: w);

  return GoRouter(
    initialLocation: '/dashboard',
    refreshListenable: signedIn,
    redirect: (context, state) {
      final atLogin = state.matchedLocation == '/login';
      if (!signedIn.value) return atLogin ? null : '/login';
      if (atLogin) return '/dashboard';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
      ShellRoute(
        builder: (context, state, child) => AdaptiveShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/dashboard', pageBuilder: (_, _) => page(const DashboardPage())),
          GoRoute(path: '/devices', pageBuilder: (_, _) => page(const DevicesPage())),
          GoRoute(
            path: '/employees',
            pageBuilder: (_, _) => page(const EmployeesPage()),
            routes: [
              GoRoute(
                path: ':id',
                pageBuilder: (_, s) => page(EmployeeProfilePage(id: s.pathParameters['id']!)),
              ),
            ],
          ),
          GoRoute(path: '/custody', pageBuilder: (_, _) => page(const CustodyDocsPage())),
          GoRoute(path: '/cards', pageBuilder: (_, _) => page(const CardsPage())),
          GoRoute(path: '/staff-app', pageBuilder: (_, _) => page(const StaffAppPage())),
          GoRoute(path: '/sims', pageBuilder: (_, _) => page(const SimsPage())),
          GoRoute(path: '/tickets', pageBuilder: (_, _) => page(const TicketsPage())),
          GoRoute(path: '/procurement', pageBuilder: (_, _) => page(const ProcurementPage())),
          GoRoute(path: '/licenses', pageBuilder: (_, _) => page(const LicensesPage())),
          GoRoute(path: '/strategy', pageBuilder: (_, _) => page(const StrategyPage())),
          GoRoute(path: '/reports', pageBuilder: (_, _) => page(const ReportsPage())),
          GoRoute(path: '/audit', pageBuilder: (_, _) => page(const AuditPage())),
          GoRoute(path: '/team', pageBuilder: (_, _) => page(const TeamPage())),
          GoRoute(path: '/settings', pageBuilder: (_, _) => page(const SettingsPage())),
        ],
      ),
    ],
  );
});
