import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/config/branches.dart';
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
      if (isManager && client == null)
        section('البيانات', [
          const Text('استعادة بيانات البداية لشركة البربري قروب (بدون كلمات المرور).', style: TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.restore, color: AppColors.rose),
              label: const Text('استعادة البيانات الافتراضية'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('استعادة البيانات الافتراضية'),
                    content: const Text('سيتم استبدال كل الأجهزة والموظفين والشرائح والبلاغات على هذا الجهاز. المستخدمون لا يتأثرون.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('استعادة')),
                    ],
                  ),
                );
                if (ok != true) return;
                for (final t in [...SyncService.tables, 'audit_logs']) {
                  for (final r in store.all(t)) {
                    store.hardDelete(t, r['id'].toString());
                  }
                }
                await Seeder.seedIfEmpty(store, force: true);
                await ref.read(auditServiceProvider).log(user, 'استعادة البيانات الافتراضية');
                if (context.mounted) showToast(context, '🔄 تمت استعادة البيانات الافتراضية');
              },
            ),
          ),
        ]),
      section('حول التطبيق', [
        Text('${AppConfig.appName} — ${AppConfig.companyName}\nيعمل على Windows و Android و iPhone من نفس الكود.',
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
                if (!context.mounted) return;
                widget.onCreated?.call();
                if (Navigator.canPop(context) && !widget.forceManager) Navigator.pop(context);
              },
        child: const Padding(padding: EdgeInsets.all(10), child: Text('إنشاء المستخدم')),
      ),
    ]);
  }
}
