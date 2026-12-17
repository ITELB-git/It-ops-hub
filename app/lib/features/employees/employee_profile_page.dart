import '../cards/cards_page.dart' show openIssueCard;
import 'badge_label.dart';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' as intl;
import 'package:url_launcher/url_launcher.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/config/branches.dart';
import '../devices/application.dart' show deviceSince;
import '../devices/device_details.dart' show showDeviceDetails, sinceLabel;
import '../devices/devices_page.dart' show confirmDelete;
import 'accounts_section.dart';
import '../strategy/training_section.dart';
import '../devices/domain.dart';
import '../sims/domain.dart';
import '../tickets/domain.dart';
import 'application.dart';
import 'custody.dart';
import '../custody/custody_docs_page.dart';
import 'clearance_sheet.dart';
import 'domain.dart';
import 'employees_page.dart';
import '../../core/i18n/text.dart';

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
    final custody = ref.watch(custodyProvider(e.id));
    final canHand = user?.can(Permission.editAssets) ?? false;
    final tickets = (ref.watch(ticketsProvider).value ?? const <Ticket>[]).where((t) => t.employeeId == e.id).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final moves = (ref.watch(movementsProvider).value ?? const <CustodyMovement>[]).where((m) => m.employeeId == e.id).toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final docs = (ref.watch(clearanceDocsProvider).value ?? const <ClearanceDoc>[]).where((d) => d.employeeId == e.id).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final allDevices = ref.watch(devicesProvider).value ?? const <Device>[];
    final allSims = ref.watch(simsProvider).value ?? const <Sim>[];
    final actions = ref.read(employeeActionsProvider);
    final fmt = intl.DateFormat('yyyy/MM/dd');

    Widget section(String title, IconData icon, List<Widget> children, {Widget? action}) => Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppColors.navy, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                ),
                ?action,
              ],
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );

    Widget returnButton(VoidCallback onTap) => canHand
        ? TextButton.icon(onPressed: onTap, icon: const Icon(Icons.assignment_return_outlined, size: 18), label: const Text('استلام'))
        : const SizedBox.shrink();

    DateTime? heldSince(Device d) {
      DateTime? at;
      for (final m in moves) {
        if (m.assetId == d.id && (m.action == 'handover' || m.action == 'transfer') && (at == null || m.at.isAfter(at))) at = m.at;
      }
      return at ?? deviceSince(d, ref.watch(assetEventsProvider).value ?? const <AssetEvent>[]);
    }

    Widget kv(String k, String v, {bool ltr = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: SelectableText(v.isEmpty ? '-' : (ltr ? '\u2066$v\u2069' : v), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    final left = [
      section('البيانات الوظيفية والاتصال', Icons.badge_outlined, [
        if (e.companyLabel.isNotEmpty) kv('الشركة', e.companyLabel),
        kv('القسم', e.department),
        kv('الوظيفة', e.grade),
        kv('الفرع', Branches.label(e.branch)),
        kv('الرقم الوظيفي', e.code ?? '', ltr: true),
        kv('الحالة الوظيفية', e.status.label),
        const Divider(),
        kv(
          'هاتف العمل',
          [e.workPhone, for (final s in custody.sims) '${s.number} (${s.providerLabel})'].where((x) => x.isNotEmpty).join('، '),
        ),
        kv('الهاتف الشخصي', e.personalPhone, ltr: true),
        if (e.phone.isNotEmpty && e.phone != e.workPhone && e.phone != e.personalPhone) kv('هاتف التواصل', e.phone, ltr: true),
        kv('واتساب', e.whatsapp, ltr: true),
        kv('البريد', e.email, ltr: true),
      ]),
      section(
        'الأجهزة المسلَّمة (${custody.devices.length})',
        Icons.laptop_windows_outlined,
        [
          if (custody.devices.isEmpty) const Text('لا توجد أجهزة بعهدته', style: TextStyle(color: AppColors.muted)),
          for (final d in custody.devices)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(d.type == DeviceType.mobile ? Icons.phone_android : Icons.laptop, color: AppColors.navy),
              title: Text(d.label, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      if (d.code != null) d.code!,
                      if (d.hwSummary.isNotEmpty) d.hwSummary,
                      if ((d.osType ?? '').isNotEmpty) d.osType!,
                    ].join(' • '),
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.start,
                  ),
                  Text(
                    'مستلم ${sinceLabel(heldSince(d))}',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.violet, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              onTap: () => showDeviceDetails(context, d.id),
              trailing: returnButton(() => _takeBack(context, e, device: d)),
            ),
          const Divider(),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const SizedBox(
                width: 130,
                child: Text('باسويرد الدخول', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              Text(
                _pass ?? '* * * * * * * *',
                textDirection: TextDirection.ltr,
                style: TextStyle(fontWeight: FontWeight.w800, color: _pass != null ? AppColors.rose : AppColors.muted),
              ),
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
                child: Text(user?.can(Permission.revealSecrets) ?? false ? (_pass == null ? 'كشف' : 'إخفاء') : '🔒 لمن يملك الصلاحية فقط'),
              ),
            ],
          ),
        ],
        action: canHand
            ? TextButton.icon(
                onPressed: () => _pickAndHand(context, e, devices: allDevices.where((d) => d.inWarehouse).toList()),
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('تسليم جهاز'),
              )
            : null,
      ),
      section(
        'الشرائح (${custody.sims.length})',
        Icons.sim_card_outlined,
        [
          if (custody.sims.isEmpty) const Text('لا توجد شرائح بعهدته', style: TextStyle(color: AppColors.muted)),
          for (final s in custody.sims)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${s.providerLabel} — ${s.number}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${s.package} (${s.status.label})'),
              trailing: returnButton(() => _takeBack(context, e, sim: s)),
            ),
        ],
        action: canHand
            ? TextButton.icon(
                onPressed: () => _pickAndHand(context, e, sims: allSims.where((s) => s.employeeId == null).toList()),
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('تسليم شريحة'),
              )
            : null,
      ),
      EmployeeAccountsSection(employee: e, section: section),
      if (e.notes.isNotEmpty) section('ملاحظات', Icons.notes_rounded, [Text(e.notes, style: const TextStyle(fontSize: 13))]),
    ];

    final right = [
      section('الملحقات المسلَّمة', Icons.inventory_2_outlined, [
        if (custody.accessories.isEmpty) const Text('لا توجد ملحقات مسجلة', style: TextStyle(color: AppColors.muted)),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final a in custody.accessories)
              FilterChip(
                selected: a.isPresent,
                onSelected: canEdit ? (v) => runAction(context, () => actions.setAccessory(e, a, v)) : null,
                avatar: Icon(
                  a.isPresent ? Icons.check_circle : Icons.cancel,
                  size: 18,
                  color: a.isPresent ? AppColors.emerald : AppColors.rose,
                ),
                showCheckmark: false,
                label: Text('${a.label} — ${custody.devices.where((d) => d.id == a.assetId).firstOrNull?.model ?? ''}'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Pill(
          'العهدة: ${custody.statusText}',
          color: custody.isEmpty ? AppColors.muted : (custody.complete ? AppColors.emerald : AppColors.amber),
        ),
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
        ...trainingSection(context, ref, e),
      ]),
      section('سجل العهدة والنماذج', Icons.history_edu_outlined, [
        if (moves.isEmpty && docs.isEmpty) const Text('لا توجد حركات بعد', style: TextStyle(color: AppColors.muted)),
        for (final d in docs.take(5))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined, color: AppColors.navy),
            title: Text('${d.kind.label} ${d.number ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(fmt.format(d.createdAt)),
            onTap: () => d.hasSignedFile ? showCustodyReview(context, d.id) : uploadAndReview(context, ref, doc: d),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!d.hasSignedFile && d.isOpen)
                  TextButton.icon(
                    onPressed: () => uploadAndReview(context, ref, doc: d),
                    icon: const Icon(Icons.upload_file, size: 18),
                    label: const Text('رفع الموقّع'),
                  ),
                Pill(d.status.label, color: d.status.color),
              ],
            ),
          ),
        for (final m in moves.take(8))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              m.action == 'handover' ? Icons.call_made : Icons.call_received,
              color: m.action == 'handover' ? AppColors.sky : AppColors.emerald,
            ),
            title: Text(
              '${m.actionLabel}: ${allDevices.where((d) => d.id == m.assetId).firstOrNull?.label ?? allSims.where((s) => s.id == m.simId).map((s) => '${s.providerLabel} ${s.number}').firstOrNull ?? '-'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text([fmt.format(m.at), if (m.missing.isNotEmpty) 'نواقص: ${m.missing}'].join(' • ')),
          ),
      ]),
      section('سجل البلاغات (${tickets.length})', Icons.confirmation_number_outlined, [
        if (tickets.isEmpty) const Text('لا توجد بلاغات', style: TextStyle(color: AppColors.muted)),
        for (final t in tickets.take(6))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${t.code} — ${t.categoryLabel}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(t.description, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Pill(t.status.label, color: t.status.color),
          ),
      ]),
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            IconButton(onPressed: () => context.go('/employees'), icon: const Icon(Icons.arrow_back)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.name,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                  Text(
                    [
                      if (e.code != null) e.code!,
                      [e.department, e.grade].where((x) => x.isNotEmpty).join(' — '),
                      e.branch,
                      if (e.status != EmploymentStatus.active) e.status.label,
                    ].where((x) => x.isNotEmpty).join(' • '),
                    style: const TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (canEdit)
              IconButton(
                tooltip: tr('تعديل'),
                onPressed: () => openEmployeeForm(context, existing: e),
                icon: const Icon(Icons.edit),
              ),
            if (user?.can(Permission.deleteRecords) ?? false)
              IconButton(
                tooltip: tr('حذف'),
                icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                onPressed: () async {
                  if (await confirmDelete(context, e.name) && context.mounted) {
                    await runAction(context, () => actions.delete(e), success: 'تم حذف الموظف');
                    if (context.mounted) context.go('/employees');
                  }
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (e.dialDigits.isNotEmpty) ...[
              _ContactButton('واتساب', Icons.chat, AppColors.emerald, Uri.parse('https://wa.me/${e.dialDigits}')),
              _ContactButton(
                'اتصال ${e.phone.isEmpty ? e.whatsapp : e.phone}',
                Icons.call,
                AppColors.sky,
                Uri.parse('tel:+${e.dialDigits}'),
              ),
            ],
            if (e.email.isNotEmpty) _ContactButton('إيميل', Icons.mail_outline, AppColors.navy, Uri.parse('mailto:${e.email}')),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.amber),
              onPressed: () => showClearanceSheet(context, ref, e),
              icon: const Icon(Icons.print_outlined),
              label: const Text('نموذج استلام / إخلاء طرف (A4) مع التوقيع'),
            ),
            OutlinedButton.icon(
              onPressed: () => openIssueCard(context, employee: e),
              icon: const Icon(Icons.add_card),
              label: const Text('إصدار بطاقة'),
            ),
            OutlinedButton.icon(
              onPressed: () => showEmployeeLabel(context, e),
              icon: const Icon(Icons.qr_code_2),
              label: const Text('ملصق باركود'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) {
            if (c.maxWidth < 900) {
              return Column(
                children: [
                  for (final w in [...left, ...right]) Padding(padding: const EdgeInsets.only(bottom: 12), child: w),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [for (final w in left) Padding(padding: const EdgeInsets.only(bottom: 12), child: w)],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    children: [for (final w in right) Padding(padding: const EdgeInsets.only(bottom: 12), child: w)],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Hand a device or SIM from stock to the employee.
Future<void> _pickAndHand(BuildContext context, Employee e, {List<Device>? devices, List<Sim>? sims}) async {
  final items = <String, String>{
    for (final d in devices ?? const <Device>[]) 'd:${d.id}': '${d.label} — ${d.branch}',
    for (final s in sims ?? const <Sim>[]) 's:${s.id}': '${s.providerLabel} ${s.number} — ${s.package}',
  };
  if (items.isEmpty) {
    showToast(context, devices != null ? 'لا توجد أجهزة بالمخزن. أضف جهازاً أو اجعل حالته "بالمخزن".' : 'لا توجد شرائح متاحة');
    return;
  }
  final picked = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(devices != null ? 'تسليم جهاز إلى ${e.name}' : 'تسليم شريحة إلى ${e.name}'),
      children: [for (final it in items.entries) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, it.key), child: Text(it.value))],
    ),
  );
  if (picked == null || !context.mounted) return;
  final container = ProviderScope.containerOf(context);
  final actions = container.read(employeeActionsProvider);
  final id = picked.substring(2);
  await runAction(
    context,
    () => picked.startsWith('d:')
        ? actions.handover(e, device: devices!.firstWhere((d) => d.id == id))
        : actions.handover(e, sim: sims!.firstWhere((s) => s.id == id)),
    success: 'تم التسليم وتسجيل الحركة',
  );
}

/// Take a device or SIM back to stock, noting anything missing.
Future<void> _takeBack(BuildContext context, Employee e, {Device? device, Sim? sim}) async {
  final missing = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('استلام ${device?.label ?? '${sim?.providerLabel} ${sim?.number}'}'),
      content: TextField(
        controller: missing,
        decoration: InputDecoration(labelText: tr('نواقص أو ملاحظات (اختياري)')),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('استلام وإرجاع للمخزن')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final actions = ProviderScope.containerOf(context).read(employeeActionsProvider);
  await runAction(
    context,
    () => actions.takeBack(e, device: device, sim: sim, missing: missing.text.trim()),
    success: 'تم الاستلام وتسجيل الحركة',
  );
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
