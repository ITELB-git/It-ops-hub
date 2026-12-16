import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config/app_config.dart';
import '../config/branches.dart';
import '../di.dart';
import '../security/rbac.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'app_logo.dart';

class Destination {
  const Destination(this.path, this.label, this.icon, {this.badge, this.requires});
  final String path;
  final String label;
  final IconData icon;
  final int Function(WidgetRef ref)? badge;

  /// Hidden from users without this permission.
  final Permission? requires;
}

int _count<T>(AsyncValue<List<T>> v, [bool Function(T)? where]) =>
    v.maybeWhen(data: (l) => where == null ? l.length : l.where(where).length, orElse: () => 0);

final destinations = <Destination>[
  const Destination('/dashboard', 'لوحة القيادة', Icons.space_dashboard_outlined),
  Destination('/devices', 'الأجهزة والشبكات', Icons.dns_outlined, badge: (r) => _count(r.watch(devicesProvider))),
  Destination('/employees', 'الموظفون والعهد', Icons.badge_outlined, badge: (r) => _count(r.watch(employeesProvider))),
  Destination('/sims', 'الشرائح والاتصالات', Icons.sim_card_outlined, badge: (r) => _count(r.watch(simsProvider))),
  Destination(
    '/tickets',
    'بلاغات الدعم الفني',
    Icons.confirmation_number_outlined,
    badge: (r) => _count(r.watch(ticketsProvider), (t) => t.isOpen),
  ),
  Destination(
    '/licenses',
    'التراخيص والتجديدات',
    Icons.verified_outlined,
    badge: (r) => _count(r.watch(licensesProvider), (l) => l.isUrgent),
  ),
  const Destination('/audit', 'سجل التدقيق', Icons.history_edu_outlined),
  const Destination('/team', 'فريق IT والصلاحيات', Icons.admin_panel_settings_outlined, requires: Permission.manageUsers),
  const Destination('/settings', 'الإعدادات', Icons.settings_outlined),
];

/// Sidebar layout on Windows / tablets, drawer + bottom bar on phones.
class AdaptiveShell extends ConsumerWidget {
  const AdaptiveShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  int get _index {
    final i = destinations.indexWhere((d) => location.startsWith(d.path));
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final child = KeyedSubtree(key: ValueKey(ref.watch(orgVersionProvider)), child: this.child);
    if (isWide(context)) {
      return Scaffold(
        body: Column(
          children: [
            const _TopBar(),
            Expanded(
              child: Row(
                children: [
                  _Sidebar(selected: _index),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      );
    }
    const mobileTabs = [0, 1, 2, 4];
    final tabIndex = mobileTabs.indexOf(_index);
    return Scaffold(
      appBar: AppBar(title: Text(destinations[_index].label), actions: const [_SyncIndicator(), _BranchMenu(), SizedBox(width: 4)]),
      drawer: Drawer(
        child: SafeArea(child: _Sidebar(selected: _index, inDrawer: true)),
      ),
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabIndex < 0 ? 0 : tabIndex,
        indicatorColor: AppColors.sky.withValues(alpha: 0.18),
        onDestinationSelected: (i) => context.go(destinations[mobileTabs[i]].path),
        destinations: [
          for (final i in mobileTabs)
            NavigationDestination(icon: _badged(ref, destinations[i]), label: destinations[i].label.split(' ').first),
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
  const _Sidebar({required this.selected, this.inDrawer = false});
  final int selected;
  final bool inDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    return Container(
      width: inDrawer ? null : 250,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: BorderDirectional(end: BorderSide(color: AppColors.border)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (inDrawer) ...[
            const Padding(padding: EdgeInsets.all(8), child: AppLogoTitle(dark: true)),
            if (user != null)
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: Text(user.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(user.role.title),
              ),
            const Divider(),
          ],
          for (var i = 0; i < destinations.length; i++)
            if (destinations[i].requires == null || (user?.can(destinations[i].requires!) ?? false))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: _NavItem(d: destinations[i], selected: i == selected, inDrawer: inDrawer),
              ),
          if (inDrawer) ...[
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout, color: AppColors.rose),
              title: const Text('تسجيل الخروج'),
              onTap: () => ref.read(sessionProvider.notifier).signOut(),
            ),
          ],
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
    final fg = selected ? Colors.white : const Color(0xFF475569);
    return Material(
      color: selected ? AppColors.navy : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (inDrawer) Navigator.pop(context);
          context.go(d.path);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(d.icon, size: 20, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  d.label,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              if (n != null && n > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected ? Colors.white24 : AppColors.sky.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$n',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: selected ? Colors.white : AppColors.sky),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends ConsumerWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    return Container(
      color: AppColors.navy,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const AppLogoTitle(),
          const Spacer(),
          const _SyncIndicator(),
          const SizedBox(width: 8),
          const _BranchMenu(),
          const SizedBox(width: 12),
          if (user != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, color: Colors.lightBlueAccent, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    '${user.name} · ${user.role.title}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                ],
              ),
            ),
          IconButton(
            tooltip: 'تسجيل الخروج',
            onPressed: () => ref.read(sessionProvider.notifier).signOut(),
            icon: const Icon(Icons.logout, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _BranchMenu extends ConsumerWidget {
  const _BranchMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    final current = ref.watch(branchFilterProvider);
    final locked = user?.branch != null; // branch-scoped users can't switch
    return PopupMenuButton<String>(
      enabled: !locked,
      tooltip: 'تصفية حسب الفرع',
      onSelected: (v) => ref.read(branchFilterProvider.notifier).set(v),
      itemBuilder: (_) => [
        for (final c in [Branches.all, ...Branches.codes]) PopupMenuItem(value: c, child: Text(Branches.label(c))),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(12)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_on_outlined, size: 18, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              isWide(context) ? Branches.label(current) : current,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
            ),
            if (!locked) const Icon(Icons.arrow_drop_down, color: Colors.white),
          ],
        ),
      ),
    );
  }
}

class _SyncIndicator extends ConsumerWidget {
  const _SyncIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncProvider);
    final (icon, color, tip) = switch (s.phase) {
      SyncPhase.standalone => (Icons.computer, Colors.white54, 'وضع مستقل — البيانات على هذا الجهاز فقط'),
      SyncPhase.idle => (Icons.cloud_done_outlined, Colors.greenAccent, 'متزامن مع الخادم ${s.message ?? ''}'),
      SyncPhase.syncing => (Icons.cloud_sync_outlined, Colors.lightBlueAccent, 'جارٍ المزامنة...'),
      SyncPhase.error => (Icons.cloud_off_outlined, Colors.orangeAccent, 'تعذر الاتصال بالخادم — يعمل دون اتصال'),
    };
    return IconButton(
      tooltip: tip,
      icon: Icon(icon, color: color),
      onPressed: s.phase == SyncPhase.standalone
          ? () => showToast(context, '${AppConfig.appName}: $tip')
          : () => ref.read(syncProvider.notifier).syncNow(),
    );
  }
}
