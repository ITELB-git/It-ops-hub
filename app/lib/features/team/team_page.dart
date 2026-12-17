import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/security/permission_catalog.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../settings/settings_page.dart' show NewLocalUserForm;
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

/// The IT manager's screen: team members, their role, branches, account
/// state and personal permissions.
class TeamPage extends ConsumerStatefulWidget {
  const TeamPage({super.key});
  @override
  ConsumerState<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends ConsumerState<TeamPage> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(sessionProvider);
    if (me == null || !me.can(Permission.manageUsers)) {
      return const EmptyState('هذه الشاشة لمدير تقنية المعلومات أو من منحه صلاحية إدارة المستخدمين');
    }
    final store = ref.watch(teamStoreProvider);
    final team = ref.watch(teamProvider);
    final wide = isWide(context);

    final header = PageHeader(
      title: 'فريق تقنية المعلومات والصلاحيات',
      subtitle: store.isRemote
          ? 'الحسابات تُنشأ بدعوة على بريد الجهة فقط، والمدير يحدد صلاحيات كل موظف'
          : 'مستخدمو هذا الجهاز (وضع مستقل)، والمدير يحدد صلاحيات كل موظف',
      actions: [
        FilledButton.icon(
          icon: const Icon(Icons.person_add_alt_1),
          label: Text(store.isRemote ? 'دعوة موظف' : 'إضافة مستخدم'),
          onPressed: () async {
            await showAdaptiveForm(
              context,
              title: store.isRemote ? 'دعوة موظف إلى القسم' : 'إضافة مستخدم',
              builder: (_) => store.isRemote ? const _InviteForm() : const NewLocalUserForm(),
            );
            ref.invalidate(teamProvider);
          },
        ),
      ],
    );

    return team.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ListView(padding: const EdgeInsets.all(20), children: [header, EmptyState('تعذر تحميل الفريق: $e')]),
      data: (members) {
        final selected =
            members.where((m) => m.id == _selected).firstOrNull ??
            (wide ? (members.where((m) => m.id != me.id).firstOrNull ?? members.firstOrNull) : null);
        final list = ListView(
          padding: EdgeInsets.fromLTRB(20, 20, 20, wide ? 20 : 90),
          children: [
            header,
            _Summary(members),
            const SizedBox(height: 12),
            for (final m in members)
              _MemberCard(
                m,
                me: me.id,
                selected: wide && m.id == selected?.id,
                onTap: () {
                  if (wide) return setState(() => _selected = m.id);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: Text(m.name)),
                        body: _MemberDetail(id: m.id),
                      ),
                    ),
                  );
                },
              ),
          ],
        );
        if (!wide) return list;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 420, child: list),
            const VerticalDivider(width: 1),
            Expanded(child: selected == null ? const EmptyState('اختر موظفاً من القائمة') : _MemberDetail(id: selected.id)),
          ],
        );
      },
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary(this.members);
  final List<TeamMember> members;
  @override
  Widget build(BuildContext context) {
    int n(AppRole r) => members.where((m) => m.role == r && m.active).length;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        Pill('${n(AppRole.itManager)} مدير', color: AppColors.navy, icon: Icons.shield_outlined),
        Pill('${n(AppRole.itSpecialist)} أخصائي', color: AppColors.sky, icon: Icons.engineering_outlined),
        Pill('${n(AppRole.helpDesk)} دعم فني', color: AppColors.emerald, icon: Icons.support_agent),
        if (members.any((m) => !m.accepted)) Pill('${members.where((m) => !m.accepted).length} دعوة معلّقة', color: AppColors.amber),
        if (members.any((m) => !m.active)) Pill('${members.where((m) => !m.active).length} موقوف', color: AppColors.rose),
      ],
    );
  }
}

Color _roleColor(AppRole r) => switch (r) {
  AppRole.itManager => AppColors.navy,
  AppRole.itSpecialist => AppColors.sky,
  AppRole.helpDesk => AppColors.emerald,
};

Color _statusColor(TeamMember m) => !m.active ? AppColors.rose : (!m.accepted ? AppColors.amber : AppColors.emerald);

class _MemberCard extends StatelessWidget {
  const _MemberCard(this.m, {required this.me, required this.selected, required this.onTap});
  final TeamMember m;
  final String me;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final initials = m.name.trim().split(RegExp(r'\s+')).take(2).map((w) => w.characters.first).join();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: selected ? AppColors.sky : AppColors.border, width: selected ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: _roleColor(m.role).withValues(alpha: 0.12),
                child: Text(
                  initials,
                  style: TextStyle(fontWeight: FontWeight.w800, color: _roleColor(m.role)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                          ),
                        ),
                        if (m.id == me) ...[const SizedBox(width: 6), const Pill('أنت', color: AppColors.muted)],
                      ],
                    ),
                    if (m.email != null)
                      Text(
                        m.email!,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        Pill(m.role.arabicTitle, color: _roleColor(m.role)),
                        Pill(m.statusLabel, color: _statusColor(m)),
                        Pill(m.sitesLabel, color: AppColors.muted, icon: Icons.place_outlined),
                        if (m.overrides.isNotEmpty) Pill('${m.overrides.length} تعديل شخصي', color: AppColors.amber, icon: Icons.tune),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemberDetail extends ConsumerWidget {
  const _MemberDetail({required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = ref.watch(teamProvider).value ?? const <TeamMember>[];
    final m = team.where((x) => x.id == id).firstOrNull;
    if (m == null) return const EmptyState('لم يعد هذا المستخدم موجوداً');
    final me = ref.watch(sessionProvider)!;
    final actions = ref.read(teamActionsProvider);
    final store = ref.watch(teamStoreProvider);
    final self = m.id == me.id;
    final above = TeamRules.tier(m.role) > TeamRules.tier(me.role);
    final locked = self || above;
    final effective = m.effective;

    Widget card(String title, IconData icon, List<Widget> children) => Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: AppColors.navy),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );

    Future<void> run(Future<void> Function() f, String ok) => runAction(context, f, success: ok);

    final sites = Branches.codes;
    final mySites = m.siteCodes ?? const <String>[];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.name,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                  if (m.email != null)
                    Text(
                      m.email!,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: AppColors.muted),
                    ),
                ],
              ),
            ),
            Pill(m.statusLabel, color: _statusColor(m)),
          ],
        ),
        const SizedBox(height: 12),
        if (locked)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.amber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
            child: Text(
              self ? 'هذا حسابك: لا يمكنك تغيير دورك أو فروعك أو صلاحياتك بنفسك.' : 'هذا المستخدم أعلى منك في الدور، فلا يمكنك تعديله.',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        card('الدور', Icons.badge_outlined, [
          SegmentedButton<AppRole>(
            segments: [
              for (final r in AppRole.values)
                ButtonSegment(
                  value: r,
                  label: Text(r.arabicTitle, style: const TextStyle(fontSize: 12)),
                  enabled: TeamRules.tier(r) <= TeamRules.tier(me.role),
                ),
            ],
            selected: {m.role},
            onSelectionChanged: locked ? null : (s) => run(() => actions.update(m, team, role: s.single), 'تم تغيير الدور'),
          ),
          const SizedBox(height: 8),
          Text(m.role.description, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        ]),
        card('الفروع المسموح العمل بها', Icons.place_outlined, [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilterChip(
                label: const Text('كل الفروع'),
                selected: mySites.isEmpty,
                onSelected: locked ? null : (_) => run(() => actions.update(m, team, setSites: true, siteCodes: null), 'تم تحديث الفروع'),
              ),
              for (final c in sites)
                FilterChip(
                  label: Text(Branches.label(c)),
                  selected: mySites.contains(c),
                  onSelected: locked
                      ? null
                      : (v) {
                          final next = {...mySites};
                          v ? next.add(c) : next.remove(c);
                          run(
                            () => actions.update(m, team, setSites: true, siteCodes: next.isEmpty ? null : next.toList()),
                            'تم تحديث الفروع',
                          );
                        },
                ),
            ],
          ),
        ]),
        card('الحساب', Icons.manage_accounts_outlined, [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('الحساب مفعّل', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('الموقوف لا يستطيع الدخول، وتبقى سجلاته كما هي', style: TextStyle(fontSize: 12)),
            value: m.active,
            onChanged: (v) => run(() => actions.update(m, team, active: v), v ? 'تم تفعيل الحساب' : 'تم إيقاف الحساب'),
          ),
          if (store.isRemote && !m.accepted)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.forward_to_inbox_outlined),
                label: const Text('إعادة إرسال الدعوة'),
                onPressed: () => run(() => actions.resendInvite(m), 'تم إرسال الدعوة مجدداً'),
              ),
            ),
        ]),
        card('الصلاحيات', Icons.admin_panel_settings_outlined, [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Pill('${effective.length} من ${PermissionCatalog.all.length} صلاحية', color: AppColors.navy),
              if (m.overrides.isNotEmpty) Pill('${m.overrides.length} تعديل شخصي على افتراضي الدور', color: AppColors.amber),
              if (m.overrides.isNotEmpty && !locked)
                TextButton.icon(
                  icon: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('إعادة لافتراضي الدور'),
                  onPressed: () => run(() => actions.resetOverrides(m), 'أُعيدت الصلاحيات لافتراضي الدور'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          const Wrap(
            spacing: 12,
            children: [
              _Legend('من الدور', AppColors.muted),
              _Legend('مُنحت شخصياً', AppColors.emerald),
              _Legend('سُحبت شخصياً', AppColors.rose),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 520 ? 2 : 1;
              final w = (c.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final e in PermissionCatalog.byModule.entries)
                    SizedBox(
                      width: w,
                      child: _ModuleBox(
                        title: PermissionCatalog.modules[e.key] ?? e.key,
                        perms: e.value,
                        member: m,
                        enabled: !locked,
                        myCodes: me.effectiveCodes,
                        onToggle: (code, v) => run(() => actions.setOverride(m, code, v), 'تم تحديث الصلاحية'),
                      ),
                    ),
                ],
              );
            },
          ),
        ]),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.text, this.color);
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
    ],
  );
}

class _ModuleBox extends StatelessWidget {
  const _ModuleBox({
    required this.title,
    required this.perms,
    required this.member,
    required this.enabled,
    required this.myCodes,
    required this.onToggle,
  });
  final String title;
  final List<PermissionDef> perms;
  final TeamMember member;
  final bool enabled;
  final Set<String> myCodes;
  final void Function(String code, bool value) onToggle;

  @override
  Widget build(BuildContext context) {
    final eff = member.effective;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.navy),
          ),
          for (final p in perms)
            Builder(
              builder: (context) {
                final on = eff.contains(p.code);
                final o = member.overrides[p.code];
                final color = o == null ? AppColors.muted : (o ? AppColors.emerald : AppColors.rose);
                // A permission the manager does not hold can only be taken away, not given.
                final canChange = enabled && (on || myCodes.contains(p.code));
                return Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.label,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: on ? AppColors.navy : AppColors.muted,
                          fontWeight: o == null ? FontWeight.w500 : FontWeight.w800,
                        ),
                      ),
                    ),
                    canChange
                        ? Transform.scale(
                            scale: 0.8,
                            child: Switch(value: on, onChanged: (v) => onToggle(p.code, v)),
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            child: Icon(
                              on ? Icons.check_circle : Icons.remove_circle_outline,
                              size: 20,
                              color: on ? AppColors.emerald : AppColors.border,
                            ),
                          ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

class _InviteForm extends ConsumerStatefulWidget {
  const _InviteForm();
  @override
  ConsumerState<_InviteForm> createState() => _InviteFormState();
}

class _InviteFormState extends ConsumerState<_InviteForm> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  AppRole _role = AppRole.helpDesk;
  final _sites = <String>{};
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final domains = OrgDomains.read(ref.read(storeProvider).meta(OrgDomains.metaKey));
    final me = ref.read(sessionProvider)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: InputDecoration(labelText: tr('الاسم الكامل')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: tr('بريد الجهة'),
            hintText: domains.isEmpty ? 'name@company.com' : 'name@${domains.first}',
            helperText: tr(
              domains.isEmpty
                  ? 'حدد نطاقات بريد الجهة أولاً من الإعدادات ← إعدادات الجهة'
                  : 'يُقبل فقط: ${domains.map((d) => '@$d').join('، ')}',
            ),
          ),
        ),
        const SizedBox(height: 12),
        Select<AppRole>(
          label: 'الدور',
          width: null,
          value: _role,
          items: {
            for (final r in AppRole.values)
              if (TeamRules.tier(r) <= TeamRules.tier(me.role)) r: '${r.arabicTitle} (${r.title})',
          },
          onChanged: (v) => setState(() => _role = v),
        ),
        const SizedBox(height: 12),
        const Text('الفروع (بدون اختيار = كل الفروع)', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in Branches.codes)
              FilterChip(
                label: Text(Branches.label(c)),
                selected: _sites.contains(c),
                onSelected: (v) => setState(() => v ? _sites.add(c) : _sites.remove(c)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'تصل للموظف رسالة على بريده. عند أول دخول يختار «أول دخول / نسيت كلمة المرور» ليضبط كلمة مروره.',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(Icons.send),
          label: const Padding(padding: EdgeInsets.all(10), child: Text('إرسال الدعوة')),
          onPressed: _busy
              ? null
              : () async {
                  if (_name.text.trim().isEmpty) return showToast(context, 'أدخل الاسم', error: true);
                  setState(() => _busy = true);
                  final ok = await runAction(context, () async {
                    await ref
                        .read(teamActionsProvider)
                        .invite(name: _name.text, email: _email.text, role: _role, siteCodes: _sites.isEmpty ? null : _sites.toList());
                    return true;
                  }, success: 'تم إرسال الدعوة');
                  if (!mounted) return;
                  setState(() => _busy = false);
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
        ),
      ],
    );
  }
}
