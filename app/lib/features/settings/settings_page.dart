import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/security/auth_service.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/seed.dart';
import '../../core/sync/sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final _url = TextEditingController(text: ref.read(storeProvider).meta('cfg.server_url') ?? AppConfig.supabaseUrl);
  late final _key = TextEditingController(text: ref.read(storeProvider).meta('cfg.server_key') ?? AppConfig.supabaseAnonKey);

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider);
    final isManager = user?.can(Permission.manageUsers) ?? false;
    final client = ref.watch(supabaseProvider);
    final sync = ref.watch(syncProvider);
    final store = ref.read(storeProvider);

    Widget section(String title, List<Widget> children) => Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 15)),
              const SizedBox(height: 12),
              ...children,
            ]),
          ),
        );

    return ListView(padding: const EdgeInsets.all(20), children: [
      const PageHeader(title: 'الإعدادات', subtitle: 'الاتصال بالخادم المركزي والمستخدمين والبيانات'),
      section('الخادم المركزي (المزامنة بين الويندوز والهواتف)', [
        Text(
          client == null
              ? 'الوضع الحالي: مستقل — البيانات محفوظة ومشفرة على هذا الجهاز فقط.'
              : 'الوضع الحالي: متصل بالخادم. آخر مزامنة: ${sync.lastSync ?? '-'} ${sync.message ?? ''}',
          style: const TextStyle(fontSize: 13),
        ),
        const SizedBox(height: 12),
        if (isManager) ...[
          TextField(controller: _url, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Server URL (Supabase)')),
          const SizedBox(height: 8),
          TextField(controller: _key, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Anon key')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              icon: const Icon(Icons.save),
              label: const Text('حفظ (يتطلب إعادة تشغيل التطبيق)'),
              onPressed: () {
                store.setMeta('cfg.server_url', _url.text.trim().isEmpty ? null : _url.text.trim());
                store.setMeta('cfg.server_key', _key.text.trim().isEmpty ? null : _key.text.trim());
                showToast(context, 'تم الحفظ. أعد تشغيل التطبيق للاتصال بالخادم.');
              },
            ),
            if (client != null) ...[
              OutlinedButton.icon(
                icon: const Icon(Icons.sync),
                label: const Text('مزامنة الآن'),
                onPressed: () => ref.read(syncProvider.notifier).syncNow(),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('رفع كل البيانات المحلية إلى الخادم'),
                onPressed: () {
                  SyncService(store, client).markAllForUpload();
                  ref.read(syncProvider.notifier).syncNow();
                  showToast(context, 'جارٍ رفع البيانات...');
                },
              ),
            ],
          ]),
        ],
      ]),
      if (client == null && isManager) _LocalUsersSection(section: section),
      if (isManager) _OrgSection(section: section),
      if (isManager && client == null)
        section('البيانات', [
          const Text('بيانات تجريبية بأسماء وهمية للتعرف على البرنامج، أو مسح كل البيانات للبدء ببيانات جهتك.',
              style: TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.science_outlined),
              label: const Text('تحميل بيانات تجريبية'),
              onPressed: () async {
                await Seeder.loadDemo(store);
                ref.read(orgVersionProvider.notifier).bump();
                await ref.read(auditServiceProvider).log(user, 'تحميل بيانات تجريبية');
                if (context.mounted) showToast(context, 'تم تحميل البيانات التجريبية');
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined, color: AppColors.rose),
              label: const Text('مسح كل البيانات'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('مسح كل البيانات'),
                    content: const Text(
                        'سيتم حذف كل الأجهزة والموظفين والشرائح والبلاغات والتراخيص وكلمات المرور من هذا الجهاز. المستخدمون والإعدادات لا يتأثرون.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                      FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: AppColors.rose),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('مسح')),
                    ],
                  ),
                );
                if (ok != true) return;
                Seeder.clearData(store);
                await ref.read(auditServiceProvider).log(user, 'مسح كل البيانات');
                if (context.mounted) showToast(context, 'تم مسح البيانات');
              },
            ),
          ]),
        ]),
      section('حول التطبيق', [
        Text('${AppConfig.appName} — ${AppConfig.tagline}\nيعمل على Windows و Android و iPhone من نفس الكود.',
            style: const TextStyle(fontSize: 13)),
        const SizedBox(height: 6),
        Text('المستخدم الحالي: ${user?.name} (${user?.role.description})', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
      ]),
    ]);
  }
}

class _LocalUsersSection extends ConsumerStatefulWidget {
  const _LocalUsersSection({required this.section});
  final Widget Function(String, List<Widget>) section;
  @override
  ConsumerState<_LocalUsersSection> createState() => _LocalUsersSectionState();
}

class _LocalUsersSectionState extends ConsumerState<_LocalUsersSection> {
  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authServiceProvider) as LocalAuthService;
    final me = ref.watch(sessionProvider);
    return widget.section('مستخدمو هذا الجهاز', [
      for (final u in auth.users)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_outline),
          title: Text(u['name'] as String),
          subtitle: Text('${AppRole.parse(u['role'] as String?).title} • ${Branches.label((u['branch'] ?? 'ALL') as String)}'),
          trailing: u['id'] == me?.id
              ? const Pill('أنت', color: AppColors.emerald)
              : IconButton(
                  icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                  onPressed: () {
                    auth.deleteUser(u['id'] as String);
                    ref.read(auditServiceProvider).log(me, 'حذف مستخدم', u['name'] as String);
                    setState(() {});
                  },
                ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          icon: const Icon(Icons.person_add_alt),
          label: const Text('إضافة مستخدم'),
          onPressed: () async {
            await showAdaptiveForm(context, title: 'إضافة مستخدم', builder: (_) => const NewLocalUserForm());
            setState(() {});
          },
        ),
      ),
    ]);
  }
}

/// Used both by Settings and by the first-run setup screen.
class NewLocalUserForm extends ConsumerStatefulWidget {
  const NewLocalUserForm({super.key, this.forceManager = false, this.onCreated});
  final bool forceManager;
  final VoidCallback? onCreated;
  @override
  ConsumerState<NewLocalUserForm> createState() => _NewLocalUserFormState();
}

class _NewLocalUserFormState extends ConsumerState<NewLocalUserForm> {
  final _name = TextEditingController();
  final _pin = TextEditingController();
  final _pin2 = TextEditingController();
  late AppRole _role = widget.forceManager ? AppRole.itManager : AppRole.helpDesk;
  String _branch = 'ALL';
  bool _busy = false;
  bool _demo = false;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(controller: _name, decoration: const InputDecoration(labelText: 'الاسم')),
      const SizedBox(height: 12),
      if (!widget.forceManager) ...[
        Select<AppRole>(
          label: 'الصلاحية',
          width: null,
          value: _role,
          items: {for (final r in AppRole.values) r: '${r.title} — ${r.description}'},
          onChanged: (v) => setState(() => _role = v),
        ),
        const SizedBox(height: 12),
        Select<String>(
          label: 'الفرع',
          width: null,
          value: _branch,
          items: {for (final c in ['ALL', ...Branches.codes]) c: Branches.label(c)},
          onChanged: (v) => setState(() => _branch = v),
        ),
        const SizedBox(height: 12),
      ],
      TextField(
          controller: _pin,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'الرمز السري (PIN) — 4 أرقام على الأقل')),
      const SizedBox(height: 12),
      TextField(
          controller: _pin2, obscureText: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'تأكيد الرمز')),
      if (widget.forceManager)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _demo,
          onChanged: (v) => setState(() => _demo = v ?? false),
          title: const Text('تحميل بيانات تجريبية للتعرف على البرنامج'),
          subtitle: const Text('أسماء وهمية، ويمكن مسحها لاحقاً من الإعدادات'),
        ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _busy
            ? null
            : () async {
                if (_name.text.trim().isEmpty || _pin.text.length < 4) {
                  return showToast(context, 'أدخل الاسم ورمزاً من 4 أرقام على الأقل', error: true);
                }
                if (_pin.text != _pin2.text) return showToast(context, 'الرمزان غير متطابقين', error: true);
                setState(() => _busy = true);
                final auth = ref.read(authServiceProvider) as LocalAuthService;
                await auth.createUser(
                    name: _name.text.trim(), role: _role, branch: _branch == 'ALL' ? null : _branch, pin: _pin.text);
                if (_demo) await Seeder.loadDemo(ref.read(storeProvider));
                if (!context.mounted) return;
                widget.onCreated?.call();
                if (Navigator.canPop(context) && !widget.forceManager) Navigator.pop(context);
              },
        child: const Padding(padding: EdgeInsets.all(10), child: Text('إنشاء المستخدم')),
      ),
    ]);
  }
}

/// Organization profile: optional name for printed forms, branches,
/// ticket categories and SIM operators.
class _OrgSection extends ConsumerStatefulWidget {
  const _OrgSection({required this.section});
  final Widget Function(String, List<Widget>) section;
  @override
  ConsumerState<_OrgSection> createState() => _OrgSectionState();
}

class _OrgSectionState extends ConsumerState<_OrgSection> {
  late final _name = TextEditingController(text: OrgSettings.orgName);
  late final _branches = TextEditingController(
      text: OrgSettings.branches.entries.map((e) => '${e.key} = ${e.value}').join('\n'));
  late final _cats = TextEditingController(text: OrgSettings.ticketCategories.join('\n'));
  late final _sims = TextEditingController(text: OrgSettings.simProviders.join('\n'));

  List<String> _lines(TextEditingController c) =>
      c.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();

  Future<void> _save() async {
    final branches = <String, String>{};
    for (final l in _lines(_branches)) {
      final parts = l.split('=');
      final code = parts.first.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_]'), '');
      if (code.isEmpty) continue;
      branches[code] = parts.length > 1 ? parts.sublist(1).join('=').trim() : code;
    }
    if (branches.isEmpty) return showToast(context, 'أضف فرعاً واحداً على الأقل', error: true);
    final cats = _lines(_cats);
    final sims = _lines(_sims);
    OrgSettings.orgName = _name.text.trim();
    OrgSettings.branches = branches;
    if (cats.isNotEmpty) OrgSettings.ticketCategories = cats;
    if (sims.isNotEmpty) OrgSettings.simProviders = sims;
    final store = ref.read(storeProvider);
    OrgSettings.save(store);
    final client = ref.read(supabaseProvider);
    if (client != null) {
      try {
        await client.from('branches').upsert([
          for (final e in branches.entries) {'code': e.key, 'name_ar': e.value}
        ]);
      } catch (e) {
        if (mounted) showToast(context, 'تم الحفظ على هذا الجهاز، وتعذر تحديث الفروع على الخادم: $e', error: true);
      }
    }
    await ref.read(auditServiceProvider).log(ref.read(sessionProvider), 'تحديث إعدادات الجهة');
    ref.read(orgVersionProvider.notifier).bump();
    if (mounted) showToast(context, 'تم حفظ إعدادات الجهة');
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return widget.section('إعدادات الجهة', [
      TextField(
        controller: _name,
        decoration: const InputDecoration(
          labelText: 'اسم الجهة (اختياري)',
          helperText: 'يظهر في رأس نماذج الاستلام وإخلاء الطرف المطبوعة فقط',
        ),
      ),
      gap,
      TextField(
        controller: _branches,
        minLines: 3,
        maxLines: 8,
        decoration: const InputDecoration(
          labelText: 'الفروع — سطر لكل فرع بالصيغة: الرمز = الاسم',
          helperText: 'مثال:  HQ = المقر الرئيسي',
        ),
      ),
      gap,
      TextField(
        controller: _cats,
        minLines: 3,
        maxLines: 10,
        decoration: const InputDecoration(labelText: 'تصنيفات البلاغات — سطر لكل تصنيف'),
      ),
      gap,
      TextField(
        controller: _sims,
        minLines: 2,
        maxLines: 6,
        decoration: const InputDecoration(labelText: 'مشغلو الشرائح (شركات الاتصالات) — سطر لكل مشغل'),
      ),
      gap,
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('حفظ إعدادات الجهة')),
      ),
    ]);
  }
}
