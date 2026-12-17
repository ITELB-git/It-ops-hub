import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/signing/signature_field.dart';
import '../../core/config/app_config.dart';
import '../../core/config/branches.dart';
import 'branches_manager.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/security/auth_service.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/seed.dart';
import '../../core/sync/sync_api.dart';
import '../../core/sync/sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../procurement/payment_request.dart' show PaymentSettings;
import '../procurement/signers.dart';
import '../procurement/vendor.dart' show normalizePhone;
import '../team/application.dart' show OrgDomains;
import '../../core/i18n/text.dart';
import '../../core/i18n/language.dart';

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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 15),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const PageHeader(title: 'الإعدادات', subtitle: 'الاتصال بالخادم المركزي والمستخدمين والبيانات'),
        section('اللغة / Language', [const LanguageSetting()]),
        section('توقيعي الإلكتروني', [const MySignatureCard()]),
        section('الخادم المركزي (المزامنة بين الويندوز والهواتف)', [
          Text(
            client == null
                ? 'الوضع الحالي: مستقل — البيانات محفوظة ومشفرة على هذا الجهاز فقط.'
                : 'الوضع الحالي: متصل بالخادم. آخر مزامنة: ${sync.lastSync ?? '-'} ${sync.message ?? ''}',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          if (isManager) ...[
            TextField(
              controller: _url,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('Server URL (Supabase)')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _key,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('Anon key')),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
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
                      SyncService(store, SupabaseSyncApi(client)).markAllForUpload();
                      ref.read(syncProvider.notifier).syncNow();
                      showToast(context, 'جارٍ رفع البيانات...');
                    },
                  ),
                ],
              ],
            ),
          ],
        ]),
        if (isManager)
          section('المستخدمون والصلاحيات', [
            const Text('إضافة موظفي القسم وتحديد دور وصلاحيات كل واحد منهم.', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.admin_panel_settings_outlined),
                label: const Text('فتح شاشة فريق IT والصلاحيات'),
                onPressed: () => context.go('/team'),
              ),
            ),
          ]),
        if (isManager) _OrgSection(section: section),
        if (isManager && client == null)
          section('البيانات', [
            const Text('مسح كل البيانات المسجلة على هذا الجهاز للبدء من جديد.', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined, color: AppColors.rose),
                  label: const Text('مسح كل البيانات'),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('مسح كل البيانات'),
                        content: const Text(
                          'سيتم حذف كل الأجهزة والموظفين والشرائح والبلاغات والتراخيص وكلمات المرور من هذا الجهاز. المستخدمون والإعدادات لا يتأثرون.',
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: AppColors.rose),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('مسح'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    Seeder.clearData(store);
                    await ref.read(auditServiceProvider).log(user, 'مسح كل البيانات');
                    if (context.mounted) showToast(context, 'تم مسح البيانات');
                  },
                ),
              ],
            ),
          ]),
        section('حول التطبيق', [
          Text(
            '${AppConfig.appName} — ${AppConfig.tagline}\nيعمل على Windows و Android و iPhone من نفس الكود.',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 6),
          Text(
            'الإصدار ${AppConfig.version} • تصميم وتطوير: ${AppConfig.developer} (${AppConfig.developerEn})\n${AppConfig.copyright}',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.navy),
          ),
          const SizedBox(height: 6),
          Text('المستخدم الحالي: ${user?.name} (${user?.role.description})', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        ]),
      ],
    );
  }
}

/// Used by the team screen (standalone mode) and by the first-run setup screen.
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: InputDecoration(labelText: tr('الاسم')),
        ),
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
            items: {
              for (final c in ['ALL', ...Branches.codes]) c: Branches.label(c),
            },
            onChanged: (v) => setState(() => _branch = v),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _pin,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: tr('الرمز السري (PIN) — 4 أرقام على الأقل')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pin2,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: tr('تأكيد الرمز')),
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
                  await auth.createUser(name: _name.text.trim(), role: _role, branch: _branch == 'ALL' ? null : _branch, pin: _pin.text);
                  if (!context.mounted) return;
                  widget.onCreated?.call();
                  if (Navigator.canPop(context) && !widget.forceManager) Navigator.pop(context);
                },
          child: const Padding(padding: EdgeInsets.all(10), child: Text('إنشاء المستخدم')),
        ),
      ],
    );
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
  late final _cats = TextEditingController(text: OrgSettings.ticketCategories.values.join('\n'));
  late final _sims = TextEditingController(text: OrgSettings.simProviders.values.join('\n'));
  late final _systems = TextEditingController(text: OrgData.options('business_system').values.join('\n'));
  late final _companies = TextEditingController(text: OrgData.options('company').values.join('\n'));
  late final _domains = TextEditingController(text: OrgDomains.read(ref.read(storeProvider).meta(OrgDomains.metaKey)).join('\n'));
  late final _accounts = TextEditingController(text: ref.read(storeProvider).meta(PaymentSettings.accountsKey) ?? '');
  late final _wa = TextEditingController(text: ref.read(storeProvider).meta(PaymentSettings.whatsappKey) ?? '');

  List<String> _lines(TextEditingController c) => c.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();

  Future<void> _save() async {
    final cats = _lines(_cats);
    final sims = _lines(_sims);
    final domains = OrgDomains.read(_domains.text);
    final accounts = _accounts.text.trim();
    if (accounts.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(accounts)) {
      return showToast(context, 'بريد قسم الحسابات غير صحيح', error: true);
    }
    final wa = _wa.text.trim().isEmpty ? '' : normalizePhone(_wa.text);
    if (_wa.text.trim().isNotEmpty && wa.isEmpty) {
      return showToast(context, 'رقم واتساب الجهة يجب أن يكون بالصيغة الدولية مثل +249912345678', error: true);
    }
    OrgSettings.orgName = _name.text.trim();
    final store = ref.read(storeProvider);
    OrgSettings.save(store);
    store.setMeta(OrgDomains.metaKey, jsonEncode(domains));
    store.setMeta(PaymentSettings.accountsKey, accounts);
    store.setMeta(PaymentSettings.whatsappKey, wa);
    if (cats.isNotEmpty) OrgData.saveLookupLabels('ticket_category', cats);
    if (sims.isNotEmpty) OrgData.saveLookupLabels('sim_provider', sims);
    final systems = _lines(_systems);
    if (systems.isNotEmpty) OrgData.saveLookupLabels('business_system', systems);
    OrgData.saveLookupLabels('company', _lines(_companies));
    final client = ref.read(supabaseProvider);
    if (client != null) {
      try {
        await client
            .from('org_settings')
            .update({
              'org_name': OrgSettings.orgName,
              'allowed_email_domains': domains,
              'accounts_email': accounts.isEmpty ? null : accounts,
              'whatsapp_number': wa.isEmpty ? null : wa,
            })
            .eq('id', true);
        await client.from('lookups').upsert([
          for (final r in [
            ...OrgData.lookups('ticket_category', activeOnly: false),
            ...OrgData.lookups('sim_provider', activeOnly: false),
            ...OrgData.lookups('business_system', activeOnly: false),
            ...OrgData.lookups('company', activeOnly: false),
          ])
            {
              for (final k in const ['list_code', 'code', 'label_ar', 'label_en', 'sort_order', 'is_active']) k: r[k],
            },
        ]);
        for (final r in store.dirtyRows('lookups')) {
          store.markClean('lookups', [r['id'] as String]);
        }
        ref.read(syncProvider.notifier).syncNow();
      } catch (e) {
        if (mounted) showToast(context, 'تم الحفظ على هذا الجهاز، وتعذر تحديث الخادم: $e', error: true);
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
        decoration: InputDecoration(
          labelText: tr('اسم الجهة (اختياري)'),
          helperText: tr('يظهر في رأس نماذج الاستلام وإخلاء الطرف المطبوعة فقط'),
        ),
      ),
      gap,
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            const Icon(Icons.location_on_outlined, color: AppColors.sky),
            const SizedBox(width: 8),
            Expanded(
              child: Text('الفروع: ${OrgSettings.branches.values.join('، ')}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            FilledButton.tonalIcon(
              onPressed: () async {
                await showBranchesManager(context, ref);
                if (mounted) setState(() {});
              },
              icon: const Icon(Icons.edit_location_alt_outlined),
              label: const Text('إضافة / تعديل الفروع'),
            ),
          ],
        ),
      ),
      gap,
      TextField(
        controller: _cats,
        minLines: 3,
        maxLines: 10,
        decoration: InputDecoration(labelText: tr('تصنيفات البلاغات — سطر لكل تصنيف')),
      ),
      gap,
      TextField(
        controller: _sims,
        minLines: 2,
        maxLines: 6,
        decoration: InputDecoration(labelText: tr('مشغلو الشرائح (شركات الاتصالات) — سطر لكل مشغل')),
      ),
      gap,
      TextField(
        controller: _systems,
        minLines: 2,
        maxLines: 6,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: tr('الأنظمة التي تُطلب لها حسابات مستخدمين — سطر لكل نظام'),
          helperText: tr('مثال: Odoo، SAP — تظهر في طلبات الموظفين عند اختيار "حساب مستخدم في نظام"'),
        ),
      ),
      gap,
      TextField(
        controller: _companies,
        minLines: 1,
        maxLines: 6,
        decoration: InputDecoration(
          labelText: tr('شركات المجموعة — سطر لكل شركة (اتركه فارغاً إن كانت جهة واحدة)'),
          helperText: tr('يُحدد في ملف كل موظف الشركة التي يعمل تحتها'),
        ),
      ),
      gap,
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            const Icon(Icons.draw_outlined, color: AppColors.sky),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'التوقيعات المعتمدة لطلبات الموظفين (مثل توقيع مدير الموارد البشرية)',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () => showRequestSigners(context),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('إدارة التوقيعات'),
            ),
          ],
        ),
      ),
      gap,
      TextField(
        controller: _accounts,
        keyboardType: TextInputType.emailAddress,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: tr('بريد قسم الحسابات'),
          helperText: tr('تُجهَّز إليه طلبات الصرف تلقائياً مع فاتورة المورد'),
          prefixIcon: Icon(Icons.account_balance_outlined),
        ),
      ),
      gap,
      TextField(
        controller: _wa,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: tr('رقم واتساب الجهة (WhatsApp Business)'),
          helperText: tr('الرقم الذي تُرسل منه استفسارات الموردين وتصل إليه ردودهم — يُربط بالخادم (انظر دليل التفعيل)'),
          prefixIcon: Icon(Icons.chat_outlined),
        ),
      ),
      gap,
      TextField(
        controller: _domains,
        minLines: 1,
        maxLines: 4,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: tr('نطاقات بريد الجهة — سطر لكل نطاق'),
          helperText: tr('مثال: company.com — لا تُنشأ حسابات إلا لبريد من هذه النطاقات'),
        ),
      ),
      gap,
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('حفظ إعدادات الجهة')),
      ),
    ]);
  }
}
