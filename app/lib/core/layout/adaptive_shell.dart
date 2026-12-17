import '../../features/employees/badge_label.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/alerts/alerts.dart';
import '../../features/procurement/domain.dart';
import '../config/app_config.dart';
import '../config/branches.dart';
import '../di.dart';
import '../security/rbac.dart';
import '../../features/settings/branches_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'app_logo.dart';
import '../i18n/text.dart';
import '../i18n/language.dart';

class Destination {
  const Destination(this.path, this.label, this.icon, {this.badge, this.requires, this.requiresAny, this.group = 'التشغيل', this.short});
  final String path;
  final String label;
  final IconData icon;
  final int Function(WidgetRef ref)? badge;
  final String group;
  final String? short;

  /// Hidden from users without this permission.
  final Permission? requires;

  /// Hidden unless the user has at least one of these permission codes.
  final List<String>? requiresAny;
}

int _count<T>(AsyncValue<List<T>> v, [bool Function(T)? where]) =>
    v.maybeWhen(data: (l) => where == null ? l.length : l.where(where).length, orElse: () => 0);

final destinations = <Destination>[
  const Destination('/dashboard', 'لوحة القيادة', Icons.space_dashboard_rounded, short: 'الرئيسية'),
  Destination('/devices', 'الأجهزة والشبكات', Icons.dns_rounded, badge: (r) => _count(r.watch(devicesProvider)), short: 'الأجهزة'),
  Destination('/employees', 'الموظفون والعهد', Icons.badge_rounded, badge: (r) => _count(r.watch(employeesProvider)), short: 'الموظفون'),
  const Destination('/custody', 'نماذج العهد الموقعة', Icons.verified_user_rounded),
  const Destination('/cards', 'البطاقات', Icons.contact_mail_rounded, requiresAny: ['employees.read']),
  Destination('/sims', 'الشرائح والاتصالات', Icons.sim_card_rounded, badge: (r) => _count(r.watch(simsProvider))),
  Destination(
    '/tickets',
    'بلاغات الدعم الفني',
    Icons.confirmation_number_rounded,
    badge: (r) => _count(r.watch(ticketsProvider), (t) => t.isOpen),
    short: 'البلاغات',
  ),
  Destination(
    '/procurement',
    'المشتريات والطلبات',
    Icons.shopping_cart_rounded,
    requiresAny: const ['requests.read', 'procurement.read'],
    badge: (r) =>
        _count(r.watch(requestsProvider), (x) => x.status == RequestStatus.submitted || x.status == RequestStatus.ready) +
        _count(r.watch(purchasesProvider), (p) => p.status == PurchaseStatus.pending || p.isLate),
    short: 'المشتريات',
  ),
  Destination(
    '/licenses',
    'التراخيص والتجديدات',
    Icons.workspace_premium_rounded,
    badge: (r) => _count(r.watch(licensesProvider), (l) => l.isUrgent),
  ),
  const Destination('/strategy', 'استراتيجية القسم', Icons.flag_rounded, requiresAny: ['strategy.read'], group: 'الإدارة'),
  const Destination('/staff-app', 'برنامج الموظفين', Icons.app_shortcut_rounded, requiresAny: ['settings.manage'], group: 'الإدارة'),
  const Destination('/reports', 'التقارير والاستيراد', Icons.summarize_rounded, group: 'الإدارة'),
  const Destination('/audit', 'سجل التدقيق', Icons.history_edu_rounded, group: 'الإدارة'),
  const Destination('/team', 'فريق IT والصلاحيات', Icons.admin_panel_settings_rounded, requires: Permission.manageUsers, group: 'الإدارة'),
  const Destination('/settings', 'الإعدادات', Icons.tune_rounded, group: 'الإدارة'),
];

Destination destinationFor(String location) => destinations.where((d) => location.startsWith(d.path)).firstOrNull ?? destinations.first;

/// Dark "operations" sidebar on Windows / tablets; drawer + bottom bar on phones.
class AdaptiveShell extends ConsumerWidget {
  const AdaptiveShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final child = KeyedSubtree(key: ValueKey(ref.watch(orgVersionProvider)), child: this.child);
    final current = destinationFor(location);
    if (isWide(context)) {
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(current: current),
            Expanded(
              child: Column(
                children: [
                  _TopBar(current: current, location: location),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      );
    }
    const mobileTabs = ['/dashboard', '/devices', '/employees', '/tickets'];
    final tabIndex = mobileTabs.indexOf(current.path);
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: const DecoratedBox(decoration: BoxDecoration(gradient: AppColors.darkGradient)),
        title: Text(current.label),
        actions: [
          IconButton(
            tooltip: tr('قراءة باركود'),
            onPressed: () => showScanEmployee(context),
            icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
          ),
          const LanguageToggle(light: true, compact: true),
          const AlertsBell(light: true),
          const _SyncIndicator(light: true),
          const _BranchMenu(light: true),
          const SizedBox(width: 4),
        ],
      ),
      drawer: Drawer(
        backgroundColor: AppColors.ink,
        child: _Sidebar(current: current, inDrawer: true),
      ),
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabIndex < 0 ? 0 : tabIndex,
        backgroundColor: Colors.white,
        indicatorColor: AppColors.sky.withValues(alpha: 0.16),
        onDestinationSelected: (i) => context.go(mobileTabs[i]),
        destinations: [
          for (final p in mobileTabs)
            Builder(
              builder: (_) {
                final d = destinations.firstWhere((x) => x.path == p);
                return NavigationDestination(icon: _badged(ref, d), label: tr(d.short ?? d.label));
              },
            ),
        ],
      ),
    );
  }

  Widget _badged(WidgetRef ref, Destination d) {
    final n = d.badge?.call(ref) ?? 0;
    return n > 0 ? Badge(label: Text('$n'), child: Icon(d.icon)) : Icon(d.icon);
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.current, this.inDrawer = false});
  final Destination current;
  final bool inDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    final visible = destinations
        .where((d) => d.requires == null || (user?.can(d.requires!) ?? false))
        .where((d) => d.requiresAny == null || d.requiresAny!.any((c) => user?.canCode(c) ?? false))
        .toList();
    final groups = <String>{for (final d in visible) d.group};
    return Container(
      width: inDrawer ? null : 268,
      decoration: const BoxDecoration(gradient: AppColors.darkGradient),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _MeshPainter())),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 12),
                  child: Row(
                    children: [
                      const AppLogo(size: 42),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppConfig.appName,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 20, letterSpacing: 1),
                            ),
                            Text(AppConfig.tagline, style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 11)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final g in groups) ...[
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(12, 14, 12, 6),
                          child: Text(
                            g,
                            style: const TextStyle(color: Color(0x80FFFFFF), fontSize: 11, fontWeight: FontWeight.w800),
                          ),
                        ),
                        for (final d in visible.where((d) => d.group == g))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: _NavItem(d: d, selected: d.path == current.path, inDrawer: inDrawer),
                          ),
                      ],
                    ],
                  ),
                ),
                if (user != null)
                  Container(
                    margin: const EdgeInsets.all(12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0x14FFFFFF),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0x1FFFFFFF)),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: AppColors.cyan.withValues(alpha: 0.2),
                          child: Text(
                            user.name.characters.first,
                            style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w800),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                              ),
                              Text(user.role.arabicTitle, style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 11)),
                            ],
                          ),
                        ),
                        const LanguageToggle(light: true, compact: true),
                        IconButton(
                          tooltip: tr('تسجيل الخروج'),
                          onPressed: () => ref.read(sessionProvider.notifier).signOut(),
                          icon: const Icon(Icons.logout_rounded, color: Color(0xB3FFFFFF), size: 20),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends ConsumerWidget {
  const _NavItem({required this.d, required this.selected, required this.inDrawer});
  final Destination d;
  final bool selected;
  final bool inDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = d.badge?.call(ref);
    final fg = selected ? Colors.white : const Color(0xB3FFFFFF);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: selected
            ? const LinearGradient(
                colors: [Color(0x5538BDF8), Color(0x1038BDF8)],
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
              )
            : null,
        border: Border.all(color: selected ? const Color(0x6638BDF8) : Colors.transparent),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: const Color(0x14FFFFFF),
          onTap: () {
            if (inDrawer) Navigator.pop(context);
            context.go(d.path);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(d.icon, size: 20, color: selected ? AppColors.cyan : fg),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    d.label,
                    style: TextStyle(color: fg, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, fontSize: 13),
                  ),
                ),
                if (n != null && n > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.cyan : const Color(0x26FFFFFF),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$n',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: selected ? AppColors.ink : Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Faint network mesh behind the sidebar (static, cheap).
class _MeshPainter extends CustomPainter {
  const _MeshPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(7);
    final pts = [for (var i = 0; i < 26; i++) Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height)];
    final line = Paint()
      ..color = const Color(0x1438BDF8)
      ..strokeWidth = 1;
    final dot = Paint()..color = const Color(0x3338BDF8);
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        if ((pts[i] - pts[j]).distance < 140) canvas.drawLine(pts[i], pts[j], line);
      }
      canvas.drawCircle(pts[i], 2, dot);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.current, required this.location});
  final Destination current;
  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sub = location != current.path && location.startsWith(current.path);
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE6ECF3))),
      ),
      child: Row(
        children: [
          Icon(current.icon, color: AppColors.sky, size: 22),
          const SizedBox(width: 10),
          InkWell(
            onTap: sub ? () => context.go(current.path) : null,
            child: Text(
              current.label,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.navy),
            ),
          ),
          if (sub) ...[
            const Icon(Icons.chevron_right, color: AppColors.muted),
            const Text(
              'التفاصيل',
              style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700),
            ),
          ],
          const Spacer(),
          const _BranchMenu(),
          const SizedBox(width: 4),
          const _SyncIndicator(),
          const AlertsBell(),
        ],
      ),
    );
  }
}

const _manage = '__manage_branches';

class _BranchMenu extends ConsumerWidget {
  const _BranchMenu({this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    final current = ref.watch(branchFilterProvider);
    final locked = user?.branch != null; // branch-scoped users can't switch
    final fg = light ? Colors.white : AppColors.navy;
    return PopupMenuButton<String>(
      enabled: !locked,
      tooltip: tr('تصفية حسب الفرع'),
      onSelected: (v) => v == _manage ? showBranchesManager(context, ref) : ref.read(branchFilterProvider.notifier).set(v),
      itemBuilder: (_) => [
        for (final c in [Branches.all, ...Branches.codes]) PopupMenuItem(value: c, child: Text(Branches.label(c))),
        if (user?.canCode('settings.manage') ?? false) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: _manage,
            child: Row(
              children: [
                Icon(Icons.add_location_alt_outlined, size: 18, color: AppColors.sky),
                SizedBox(width: 8),
                Text(
                  'إضافة / تعديل الفروع',
                  style: TextStyle(color: AppColors.sky, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: light ? Colors.white10 : const Color(0xFFF1F5FA),
          borderRadius: BorderRadius.circular(12),
          border: light ? null : Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.location_on_outlined, size: 18, color: light ? Colors.white : AppColors.sky),
            const SizedBox(width: 4),
            Text(
              isWide(context) ? Branches.label(current) : current,
              style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12),
            ),
            if (!locked) Icon(Icons.arrow_drop_down, color: fg),
          ],
        ),
      ),
    );
  }
}

class _SyncIndicator extends ConsumerWidget {
  const _SyncIndicator({this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncProvider);
    final (icon, color, tip) = switch (s.phase) {
      SyncPhase.standalone => (Icons.computer_rounded, light ? Colors.white54 : AppColors.muted, 'وضع مستقل: البيانات على هذا الجهاز فقط'),
      SyncPhase.idle => (Icons.cloud_done_rounded, AppColors.emerald, 'متزامن مع الخادم ${s.message ?? ''}'),
      SyncPhase.syncing => (Icons.cloud_sync_rounded, AppColors.sky, 'جارٍ المزامنة...'),
      SyncPhase.error => (Icons.cloud_off_rounded, AppColors.amber, 'تعذر الاتصال بالخادم، يعمل دون اتصال'),
    };
    return IconButton(
      tooltip: tr(tip),
      icon: Icon(icon, color: color),
      onPressed: s.phase == SyncPhase.standalone
          ? () => showToast(context, '${AppConfig.appName}: $tip')
          : () => ref.read(syncProvider.notifier).syncNow(),
    );
  }
}
