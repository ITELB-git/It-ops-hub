import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../devices/devices_page.dart' show confirmDelete;
import '../devices/domain.dart';
import '../sims/domain.dart';
import '../tickets/domain.dart';
import 'application.dart';
import 'clearance_sheet.dart';
import 'domain.dart';
import 'employees_page.dart';

class EmployeeProfilePage extends ConsumerStatefulWidget {
  const EmployeeProfilePage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<EmployeeProfilePage> createState() => _EmployeeProfilePageState();
}

class _EmployeeProfilePageState extends ConsumerState<EmployeeProfilePage> {
  String? _pass;

  @override
  Widget build(BuildContext context) {
    final employees = ref.watch(employeesProvider).value ?? const <Employee>[];
    final e = employees.where((x) => x.id == widget.id).firstOrNull;
    if (e == null) return const EmptyState('الموظف غير موجود');
    final user = ref.watch(sessionProvider);
    final canEdit = user?.can(Permission.editEmployees) ?? false;
    final devices = (ref.watch(devicesProvider).value ?? const <Device>[]).where((d) => d.assignedEmployeeId == e.id);
    final sims = (ref.watch(simsProvider).value ?? const <Sim>[]).where((s) => s.employeeId == e.id);
    final tickets = (ref.watch(ticketsProvider).value ?? const <Ticket>[]).where((t) => t.employeeId == e.id).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final actions = ref.read(employeeActionsProvider);

    Widget section(String title, IconData icon, List<Widget> children) => Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(icon, color: AppColors.navy, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy))),
              ]),
              const SizedBox(height: 10),
              ...children,
            ]),
          ),
        );

    Widget kv(String k, String v, {bool ltr = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 130, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
            Expanded(
                child: Text(v.isEmpty ? '-' : v,
                    textDirection: ltr ? TextDirection.ltr : null,
                    textAlign: TextAlign.start,
                    style: TextStyle(fontSize: 13, color: color))),
          ]),
        );

    final accessories = [
      ('الشاحن', e.accCharger, (bool v) => e.copyWith(accCharger: v)),
      ('شنطة اللابتوب', e.accBag, (bool v) => e.copyWith(accBag: v)),
      ('كفر الهاتف', e.accCover, (bool v) => e.copyWith(accCover: v)),
      ('كرتونة الهاتف', e.accBox, (bool v) => e.copyWith(accBox: v)),
    ];

    final left = [
      section('الجهاز الرئيسي ونظام التشغيل', Icons.laptop_windows_outlined, [
        kv('الجهاز', e.primaryDevice),
        kv('نظام التشغيل', e.osType, ltr: true),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          const SizedBox(width: 130, child: Text('باسويرد الدخول', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
          Text(_pass ?? '* * * * * * * *',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontWeight: FontWeight.w800, color: _pass != null ? AppColors.rose : AppColors.muted)),
          TextButton(
            onPressed: () async {
              if (_pass != null) return setState(() => _pass = null);
              final v = await runAction(context, () => actions.revealOsPassword(e));
              if (!context.mounted) return;
              if (v == null && (user?.can(Permission.revealSecrets) ?? false)) {
                showToast(context, 'لا توجد كلمة مرور محفوظة');
              }
              setState(() => _pass = v);
            },
            child: Text(user?.can(Permission.revealSecrets) ?? false ? (_pass == null ? 'كشف' : 'إخفاء') : '🔒 IT Manager فقط'),
          ),
        ]),
        if (devices.isNotEmpty) ...[
          const Divider(),
          for (final d in devices) kv(d.type.label, '${d.model} (${d.serial})'),
        ],
      ]),
      section('الشريحة والحسابات والواي فاي', Icons.sim_card_outlined, [
        kv('الشريحة', e.simInfo),
        for (final s in sims) kv(s.provider, '${s.number} — ${s.package} (${s.status.label})', ltr: false),
        kv('واي فاي / ماي فاي', e.mifiInfo),
        kv('الحسابات الرقمية', e.accounts),
      ]),
    ];

    final right = [
      section('الهاتف والملحقات المسلَّمة', Icons.inventory_2_outlined, [
        kv('الهاتف', e.phoneInfo),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (label, has, update) in accessories)
            FilterChip(
              selected: has,
              onSelected: canEdit ? (v) => runAction(context, () => actions.updateAccessories(e, update(v))) : null,
              avatar: Icon(has ? Icons.check_circle : Icons.cancel, size: 18, color: has ? AppColors.emerald : AppColors.rose),
              showCheckmark: false,
              label: Text(label),
            ),
        ]),
        const SizedBox(height: 8),
        Pill(e.custodyStatus.isEmpty ? '-' : e.custodyStatus,
            color: e.custodyStatus.contains('🚨') ? AppColors.rose : (e.custodyComplete ? AppColors.emerald : AppColors.amber)),
      ]),
      section('الثقافة التقنية', Icons.school_outlined, [
        const Text('تقييم استيعاب الموظف للأنظمة لمساعدة فريق الدعم الفني', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 8),
        SegmentedButton<Literacy>(
          segments: [for (final l in Literacy.values) ButtonSegment(value: l, label: Text(l.label))],
          selected: {e.literacy},
          onSelectionChanged: canEdit
              ? (s) => runAction(context, () => actions.updateLiteracy(e, s.first), success: 'تم تحديث الثقافة التقنية')
              : null,
        ),
      ]),
      section('سجل البلاغات (${tickets.length})', Icons.confirmation_number_outlined, [
        if (tickets.isEmpty) const Text('لا توجد بلاغات', style: TextStyle(color: AppColors.muted)),
        for (final t in tickets.take(6))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${t.code} — ${t.category}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(t.description, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Pill(t.status.label, color: t.status.color),
          ),
      ]),
    ];

    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children: [
        IconButton(onPressed: () => context.go('/employees'), icon: const Icon(Icons.arrow_forward)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.navy)),
            Text('${e.code ?? ''} • ${e.department} — ${e.grade} • ${e.branch}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
        ),
        if (canEdit) IconButton(tooltip: 'تعديل', onPressed: () => openEmployeeForm(context, existing: e), icon: const Icon(Icons.edit)),
        if (user?.can(Permission.deleteRecords) ?? false)
          IconButton(
            tooltip: 'حذف',
            icon: const Icon(Icons.delete_outline, color: AppColors.rose),
            onPressed: () async {
              if (await confirmDelete(context, e.name) && context.mounted) {
                await runAction(context, () => actions.delete(e), success: 'تم حذف الموظف');
                if (context.mounted) context.go('/employees');
              }
            },
          ),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _ContactButton('واتساب', Icons.chat, AppColors.emerald, Uri.parse('https://wa.me/${e.phone}')),
        _ContactButton('اتصال ${e.phone}', Icons.call, AppColors.sky, Uri.parse('tel:+${e.phone}')),
        _ContactButton('إيميل', Icons.mail_outline, AppColors.navy, Uri.parse('mailto:${e.email}')),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: AppColors.amber),
          onPressed: () => showClearanceSheet(context, ref, e),
          icon: const Icon(Icons.print_outlined),
          label: const Text('نموذج استلام / إخلاء طرف (A4) مع التوقيع'),
        ),
      ]),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 900) {
          return Column(children: [for (final w in [...left, ...right]) Padding(padding: const EdgeInsets.only(bottom: 12), child: w)]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(children: [for (final w in left) Padding(padding: const EdgeInsets.only(bottom: 12), child: w)])),
          const SizedBox(width: 12),
          Expanded(child: Column(children: [for (final w in right) Padding(padding: const EdgeInsets.only(bottom: 12), child: w)])),
        ]);
      }),
    ]);
  }
}

class _ContactButton extends StatelessWidget {
  const _ContactButton(this.label, this.icon, this.color, this.uri);
  final String label;
  final IconData icon;
  final Color color;
  final Uri uri;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: color),
        onPressed: () => launchUrl(uri, mode: LaunchMode.externalApplication),
        icon: Icon(icon, size: 18),
        label: Text(label),
      );
}
