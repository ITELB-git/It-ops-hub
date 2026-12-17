import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/io/stored_files.dart';
import '../../core/org/org_data.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'domain.dart';
import 'qr_view.dart';
import 'staff_ui.dart';
import '../../core/i18n/text.dart';

/// The manager designs the employees' app (reports, tickets and requests):
/// its name, the company shown, logo, colours and layout, which services it
/// offers, then publishes it and hands it out (link, QR, invitations).
class StaffAppPage extends ConsumerStatefulWidget {
  const StaffAppPage({super.key});
  @override
  ConsumerState<StaffAppPage> createState() => _StaffAppPageState();
}

class _StaffAppPageState extends ConsumerState<StaffAppPage> {
  StaffAppProfile? _p;
  (String, Uint8List)? _logo;
  bool _dirty = false;
  bool _signInPreview = false;
  final _c = <String, TextEditingController>{};

  TextEditingController _ctl(String k, String v) => _c.putIfAbsent(k, () => TextEditingController(text: v));

  void _set(StaffAppProfile p) => setState(() {
    _p = p;
    _dirty = true;
  });

  @override
  Widget build(BuildContext context) {
    ref.watch(staffAppProvider);
    final me = ref.watch(sessionProvider);
    final canEdit = me?.canCode('settings.manage') ?? false;
    final a = ref.read(staffAppActionsProvider);
    final saved = a.current();
    final p = _p ??= saved;
    if (!canEdit) {
      return const EmptyState('تصميم برنامج الموظفين ونشره للمدير فقط');
    }
    final logoBytes = _logo?.$2 ?? (p.logoKey == null ? null : ref.watch(storedFileProvider(p.logoKey!)).value);
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final preview = _Preview(
      config: StaffConfig(a.previewConfig(p)),
      logo: logoBytes,
      signIn: _signInPreview,
      onMode: (v) => setState(() => _signInPreview = v),
    );
    final form = _form(context, p, saved, logoBytes);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'برنامج الموظفين',
          subtitle: 'أنشئ برنامج البلاغات والطلبات لموظفي شركتك: الاسم والتصميم والخدمات، ثم انشره',
          actions: [
            if (!wide)
              OutlinedButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    child: Padding(padding: const EdgeInsets.all(12), child: preview),
                  ),
                ),
                icon: const Icon(Icons.phone_android),
                label: const Text('معاينة'),
              ),
            OutlinedButton.icon(
              onPressed: () => runAction(context, () async {
                final p2 = await a.save(_p!, logo: _logo?.$2, logoName: _logo?.$1 ?? 'logo.png');
                setState(() {
                  _p = p2;
                  _logo = null;
                  _dirty = false;
                });
              }, success: 'حُفظ التصميم (لم يُنشر بعد)'),
              icon: const Icon(Icons.save_outlined),
              label: const Text('حفظ'),
            ),
            FilledButton.icon(
              onPressed: () => runAction(context, () async {
                final p2 = await a.publish(_p!, logo: _logo?.$2, logoName: _logo?.$1 ?? 'logo.png');
                setState(() {
                  _p = p2;
                  _logo = null;
                  _dirty = false;
                });
              }, success: 'نُشر البرنامج. يظهر التصميم الجديد للموظفين عند فتحه'),
              icon: const Icon(Icons.rocket_launch_outlined),
              label: Text(saved.published ? 'نشر التعديلات' : 'نشر البرنامج'),
            ),
          ],
        ),
        _Status(saved: saved, dirty: _dirty),
        const SizedBox(height: 14),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: form),
              const SizedBox(width: 20),
              preview,
            ],
          )
        else
          form,
      ],
    );
  }

  Widget _section(String title, IconData icon, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: AppColors.sky, size: 20),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 15),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    ),
  );

  Widget _colors(String label, String value, ValueChanged<String> onPick) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final c in staffPalette)
            InkWell(
              onTap: () => onPick(c),
              customBorder: const CircleBorder(),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: staffColor(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: value.toUpperCase() == c ? AppColors.sky : AppColors.border,
                    width: value.toUpperCase() == c ? 3 : 1,
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );

  Widget _field(String key, String label, String value, ValueChanged<String> on, {String? hint, int lines = 1, bool ltr = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _ctl(key, value),
          maxLines: lines,
          textDirection: ltr ? TextDirection.ltr : null,
          decoration: InputDecoration(labelText: tr(label), hintText: trn(hint)),
          onChanged: on,
        ),
      );

  Widget _form(BuildContext context, StaffAppProfile p, StaffAppProfile saved, Uint8List? logo) {
    final companies = OrgData.options('company');
    final categories = OrgData.options('ticket_category');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section('هوية البرنامج', Icons.badge_outlined, [
          _field('name', 'اسم البرنامج', p.appName, (v) => _set(_p!.copyWith(appName: v)), hint: 'مثال: خدمات تقنية المعلومات'),
          _field('company', 'اسم الشركة الظاهر', p.companyName, (v) => _set(_p!.copyWith(companyName: v))),
          if (companies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in companies.values)
                    ActionChip(
                      label: Text(c),
                      onPressed: () {
                        _c['company']!.text = c;
                        _set(_p!.copyWith(companyName: c));
                      },
                    ),
                ],
              ),
            ),
          _field('tagline', 'وصف قصير', p.tagline, (v) => _set(_p!.copyWith(tagline: v))),
          Row(
            children: [
              StaffLogo(config: StaffConfig(ref.read(staffAppActionsProvider).previewConfig(p)), logo: logo, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final f = await pickBytes(const ['png', 'jpg', 'jpeg'], title: 'شعار الشركة');
                    if (f != null) {
                      setState(() {
                        _logo = f;
                        _dirty = true;
                      });
                    }
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: Text(logo == null ? 'إضافة شعار الشركة' : 'تغيير الشعار'),
                ),
              ),
            ],
          ),
        ]),
        _section('التصميم', Icons.palette_outlined, [
          _colors('اللون الأساسي', p.primary, (c) => _set(_p!.copyWith(primary: c))),
          const SizedBox(height: 10),
          _colors('اللون الثانوي', p.accent, (c) => _set(_p!.copyWith(accent: c))),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('فاتح'), icon: Icon(Icons.light_mode_outlined)),
                  ButtonSegment(value: true, label: Text('داكن'), icon: Icon(Icons.dark_mode_outlined)),
                ],
                selected: {p.dark},
                onSelectionChanged: (v) => _set(_p!.copyWith(dark: v.first)),
              ),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('مربعات'), icon: Icon(Icons.grid_view_rounded)),
                  ButtonSegment(value: false, label: Text('قائمة'), icon: Icon(Icons.view_list_rounded)),
                ],
                selected: {p.grid},
                onSelectionChanged: (v) => _set(_p!.copyWith(grid: v.first)),
              ),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('حواف دائرية'), icon: Icon(Icons.rounded_corner)),
                  ButtonSegment(value: false, label: Text('حواف حادة'), icon: Icon(Icons.crop_square)),
                ],
                selected: {p.rounded},
                onSelectionChanged: (v) => _set(_p!.copyWith(rounded: v.first)),
              ),
            ],
          ),
        ]),
        _section('الخدمات المتاحة للموظفين', Icons.apps_rounded, [
          for (final s in StaffService.values)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: p.offers(s),
              secondary: Icon(s.icon, color: AppColors.navy2),
              title: Text(s.label, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(s.hint),
              onChanged: (on) => _set(
                _p!.copyWith(
                  services: [
                    for (final x in StaffService.values)
                      if (x == s ? on == true : _p!.offers(x)) x.db,
                  ],
                ),
              ),
            ),
          if (p.offers(StaffService.tickets)) ...[
            const Divider(),
            const Text('أنواع البلاغات (بدون تحديد = كلها)', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in categories.entries)
                  FilterChip(
                    label: Text(e.value),
                    selected: p.ticketCategories.contains(e.key),
                    onSelected: (on) => _set(
                      _p!.copyWith(
                        ticketCategories: [
                          for (final k in categories.keys)
                            if (k == e.key ? on : _p!.ticketCategories.contains(k)) k,
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: p.allowPhoto,
              onChanged: (v) => _set(_p!.copyWith(allowPhoto: v)),
              title: const Text('إرفاق صورة مع البلاغ'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: p.allowRating,
              onChanged: (v) => _set(_p!.copyWith(allowRating: v)),
              title: const Text('تقييم الخدمة بعد حل البلاغ'),
            ),
          ],
          if (p.offers(StaffService.requests)) ...[
            const Divider(),
            const Text('أنواع الطلبات', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in staffRequestTypes.entries)
                  FilterChip(
                    avatar: Icon(e.value.$2, size: 16),
                    label: Text(e.value.$1),
                    selected: p.requestTypes.contains(e.key),
                    onSelected: (on) => _set(
                      _p!.copyWith(
                        requestTypes: [
                          for (final k in staffRequestTypes.keys)
                            if (k == e.key ? on : _p!.requestTypes.contains(k)) k,
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ]),
        _section('الترحيب والتواصل', Icons.chat_bubble_outline, [
          _field('welcome', 'رسالة الترحيب في الرئيسية', p.welcome, (v) => _set(_p!.copyWith(welcome: v)), lines: 2),
          _field('phone', 'هاتف الدعم', p.supportPhone, (v) => _set(_p!.copyWith(supportPhone: v)), ltr: true),
          _field('wa', 'واتساب الدعم', p.supportWhatsapp, (v) => _set(_p!.copyWith(supportWhatsapp: v)), ltr: true, hint: '+249...'),
          _field('email', 'بريد الدعم', p.supportEmail, (v) => _set(_p!.copyWith(supportEmail: v)), ltr: true),
        ]),
        _section('التوزيع على الموظفين', Icons.share_outlined, [
          _field(
            'url',
            'رابط نسخة الويب (بعد رفعها على الخادم)',
            p.publicUrl,
            (v) => _set(_p!.copyWith(publicUrl: v.trim())),
            ltr: true,
            hint: 'https://it.example.com',
          ),
          _Distribute(profile: saved, url: p.publicUrl),
        ]),
      ],
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.saved, required this.dirty});
  final StaffAppProfile saved;
  final bool dirty;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      saved.published
          ? Pill(
              'منشور • إصدار التصميم ${saved.version}${saved.publishedAt == null ? '' : ' • ${intl.DateFormat('yyyy/MM/dd HH:mm').format(saved.publishedAt!)}'}',
              color: AppColors.emerald,
              icon: Icons.cloud_done_outlined,
            )
          : const Pill('غير منشور: الموظفون لا يرونه بعد', color: AppColors.amber, icon: Icons.cloud_off_outlined),
      if (dirty) const Pill('تعديلات غير محفوظة', color: AppColors.rose, icon: Icons.edit_note),
    ],
  );
}

class _Preview extends StatelessWidget {
  const _Preview({required this.config, required this.logo, required this.signIn, required this.onMode});
  final StaffConfig config;
  final Uint8List? logo;
  final bool signIn;
  final ValueChanged<bool> onMode;
  static final _backend = PreviewStaffBackend();

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('الرئيسية')),
          ButtonSegment(value: true, label: Text('شاشة الدخول')),
        ],
        selected: {signIn},
        onSelectionChanged: (v) => onMode(v.first),
      ),
      const SizedBox(height: 10),
      Container(
        width: 340,
        height: 690,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF0B1220),
          borderRadius: BorderRadius.circular(42),
          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 24, offset: Offset(0, 10))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: const Size(320, 670), padding: const EdgeInsets.only(top: 18)),
            child: StaffAppView(
              key: ValueKey(signIn),
              config: config,
              backend: _backend,
              logo: logo,
              home: signIn ? StaffSignIn(config: config, logo: logo, sendCode: (_) async {}, verify: (_, _) async {}) : null,
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      const Text('معاينة حية: جرّب الضغط على الخدمات', style: TextStyle(fontSize: 12, color: AppColors.muted)),
    ],
  );
}

class _Distribute extends ConsumerWidget {
  const _Distribute({required this.profile, required this.url});
  final StaffAppProfile profile;
  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.read(staffAppActionsProvider);
    final server = ref.watch(supabaseProvider) != null;
    final hasUrl = url.startsWith('https://');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasUrl)
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: QrView(url, size: 120),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('يمسح الموظف الرمز أو يفتح الرابط من هاتفه أو حاسوبه', style: TextStyle(fontSize: 12.5)),
                    const SizedBox(height: 4),
                    SelectableText(
                      url,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: url));
                        showToast(context, 'نُسخ الرابط');
                      },
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('نسخ الرابط'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: !server ? null : () => _invite(context, ref),
              icon: const Icon(Icons.forward_to_inbox_outlined),
              label: const Text('دعوة الموظفين ببريدهم'),
            ),
            OutlinedButton.icon(
              onPressed: () => runAction(context, () async {
                final bytes = await a.buildPackage(profile);
                await saveBytes('staff_app.json', bytes, mime: 'application/json');
              }),
              icon: const Icon(Icons.download_outlined),
              label: const Text('ملف بناء التطبيق (أندرويد / ويندوز / آيفون)'),
            ),
            if (profile.published)
              TextButton(
                onPressed: () => runAction(context, () => a.unpublish(profile), success: 'أُوقف البرنامج'),
                child: const Text('إيقاف البرنامج', style: TextStyle(color: AppColors.rose)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          server
              ? 'يدخل الموظف ببريده في الشركة ويصله رمز دخول، بدون كلمة مرور. التصميم يتحدث عند الموظفين بعد النشر دون إعادة تثبيت.'
              : 'برنامج الموظفين يعمل مع الخادم. اربط البرنامج بالخادم من الإعدادات لتفعيل الدعوات والنشر.',
          style: const TextStyle(fontSize: 12, color: AppColors.muted),
        ),
      ],
    );
  }

  Future<void> _invite(BuildContext context, WidgetRef ref) async {
    final a = ref.read(staffAppActionsProvider);
    final all = a.invitable(ref.read(employeesProvider).value ?? const <Employee>[]);
    final picked = <String>{};
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('دعوة الموظفين'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: all.isEmpty
                ? const Center(child: Text('لا يوجد موظفون لديهم بريد في ملفاتهم'))
                : Column(
                    children: [
                      CheckboxListTile(
                        value: picked.length == all.length,
                        onChanged: (v) => set(() => v == true ? picked.addAll(all.map((e) => e.id)) : picked.clear()),
                        title: Text('الكل (${all.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: ListView(
                          children: [
                            for (final e in all)
                              CheckboxListTile(
                                dense: true,
                                value: picked.contains(e.id),
                                onChanged: (v) => set(() => v == true ? picked.add(e.id) : picked.remove(e.id)),
                                title: Text(e.name),
                                subtitle: Text(e.email, textDirection: TextDirection.ltr, textAlign: TextAlign.end),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: picked.isEmpty ? null : () => Navigator.pop(ctx, true), child: Text('إرسال الدعوة (${picked.length})')),
          ],
        ),
      ),
    );
    if (go != true || !context.mounted) return;
    final r = await runAction(context, () => a.invite(all.where((e) => picked.contains(e.id)).toList()));
    if (r == null || !context.mounted) return;
    showToast(
      context,
      r.$2.isEmpty
          ? 'أُرسلت الدعوة إلى ${r.$1} موظف'
          : 'أُرسلت ${r.$1}، ولم تُرسل ${r.$2.length}: ${r.$2.entries.take(3).map((e) => '${e.key} (${e.value})').join('، ')}',
    );
  }
}
