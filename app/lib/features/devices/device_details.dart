import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'device_files.dart';
import 'devices_page.dart' show assetStatusColor, deviceIcon, openDeviceForm;
import 'domain.dart';
import '../../core/i18n/text.dart';

final _date = intl.DateFormat('yyyy/MM/dd');
final _dateTime = intl.DateFormat('yyyy/MM/dd HH:mm');

/// "3 أيام", "شهرين"... since [at].
String sinceLabel(DateTime? at) {
  if (at == null) return '-';
  final d = DateTime.now().difference(at).inDays;
  final span = d < 1
      ? 'اليوم'
      : d < 30
      ? 'منذ $d يوم'
      : d < 365
      ? 'منذ ${d ~/ 30} شهر'
      : 'منذ ${(d / 365).toStringAsFixed(1)} سنة';
  return '$span (${_date.format(at)})';
}

Future<void> showDeviceDetails(BuildContext context, String deviceId) => showAdaptiveForm(
  context,
  title: 'تفاصيل الجهاز',
  builder: (_) => DeviceDetails(deviceId: deviceId),
);

/// Everything about one device: what it is, where it is and with whom since
/// when, its network settings, its credentials (manager and registrant only)
/// and its history (moves, handovers, transfers, upgrades).
class DeviceDetails extends ConsumerStatefulWidget {
  const DeviceDetails({super.key, required this.deviceId});
  final String deviceId;
  @override
  ConsumerState<DeviceDetails> createState() => _DeviceDetailsState();
}

class _DeviceDetailsState extends ConsumerState<DeviceDetails> {
  Map<String, String>? _creds;

  @override
  Widget build(BuildContext context) {
    final d = (ref.watch(devicesProvider).value ?? const <Device>[]).where((x) => x.id == widget.deviceId).firstOrNull;
    if (d == null) return const EmptyState('الجهاز غير موجود');
    final me = ref.watch(sessionProvider);
    final events = [...(ref.watch(assetEventsProvider).value ?? const <AssetEvent>[]).where((e) => e.assetId == d.id)]
      ..sort((a, b) => b.at.compareTo(a.at));
    final emps = {for (final e in ref.watch(employeesProvider).value ?? const <Employee>[]) e.id: e};
    final holder = d.assignedEmployeeId == null ? null : emps[d.assignedEmployeeId];
    final store = ref.read(storeProvider);
    final team = {
      for (final u in [...store.all('it_users'), ...store.all('_users')]) '${u['id']}': '${u['full_name'] ?? u['name'] ?? ''}',
    };
    final registrant = d.registeredBy == null ? '' : (team[d.registeredBy] ?? (d.registeredBy == me?.id ? me?.name ?? '' : ''));
    final canReveal = canRevealDevice(me, d);
    final canEdit = me?.can(Permission.editAssets) ?? false;
    final since = deviceSince(d, events);

    Widget kv(String k, String v, {bool ltr = false, Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: SelectableText(
              v.isEmpty ? '-' : (ltr ? '\u2066$v\u2069' : v),
              style: TextStyle(fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
    );
    Widget section(String title, IconData icon, List<Widget> children) => Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AppColors.sky),
              const SizedBox(width: 6),
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: AppColors.sky.withValues(alpha: 0.12),
              child: Icon(deviceIcon(d.type), color: AppColors.sky),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [if (d.brand.isNotEmpty) d.brand, d.model].join(' '),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.navy),
                  ),
                  Text('${d.categoryLabel} • ${d.code ?? ''}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                ],
              ),
            ),
            if (canEdit)
              OutlinedButton.icon(
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('تعديل'),
                onPressed: () {
                  Navigator.pop(context);
                  openDeviceForm(context, existing: d);
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            Pill(d.status.label, color: assetStatusColor(d.status)),
            Pill(
              d.scope.label,
              color: d.shared ? AppColors.cyan : AppColors.violet,
              icon: d.shared ? Icons.groups_2_outlined : Icons.person_outline,
            ),
            Pill(Branches.label(d.branch), color: AppColors.amber, icon: Icons.location_on_outlined),
            Pill(d.conditionLabel, color: AppColors.muted),
          ],
        ),
        section('أين الجهاز الآن', Icons.place_outlined, [
          kv('الموقع', Branches.label(d.branch)),
          kv('المكان داخل الموقع', d.location),
          if (d.shared)
            kv('الاستخدام', 'مشترك لجميع الموظفين')
          else if (holder != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  const SizedBox(
                    width: 150,
                    child: Text('بعهدة', style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
                  ),
                  Flexible(
                    child: InkWell(
                      onTap: () {
                        Navigator.pop(context);
                        context.go('/employees/${holder.id}');
                      },
                      child: Text(
                        [holder.name, if (holder.department.isNotEmpty) holder.department].join(' — '),
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.sky),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            kv('بعهدة', d.inWarehouse ? 'بالمخزن' : 'لا أحد'),
          kv('في هذا المكان / العهدة', sinceLabel(since)),
          kv('سجّله', [registrant, if (d.createdAt != null) _date.format(d.createdAt!)].where((x) => x.isNotEmpty).join(' — ')),
        ]),
        section('المواصفات', Icons.memory_rounded, [
          kv('الشركة والموديل', [d.brand, d.model].where((x) => x.isNotEmpty).join(' ')),
          kv('الرقم التسلسلي / IMEI', d.serial, ltr: true),
          if (d.hwSummary.isNotEmpty) kv('العتاد', d.hwSummary),
          if ((d.osType ?? '').isNotEmpty) kv('نظام التشغيل', d.osType!, ltr: true),
          if ((d.specs ?? '').isNotEmpty) kv('مواصفات وإعدادات أخرى', d.specs!),
          if (d.notes.isNotEmpty) kv('ملاحظات', d.notes),
        ]),
        if ((d.ssid ?? '').isNotEmpty || (d.adminUrl ?? '').isNotEmpty || d.type.credentials.isNotEmpty)
          section('الإعدادات وبيانات الدخول', Icons.settings_ethernet_rounded, [
            if (d.type == DeviceType.network) kv('اسم الواي فاي (SSID)', d.ssid ?? '', ltr: true),
            if ((d.adminUrl ?? '').isNotEmpty) kv('عنوان صفحة الإعدادات', d.adminUrl!, ltr: true, color: AppColors.sky),
            for (final (k, label) in d.type.credentials)
              _creds == null
                  ? kv(label, '••••••••', color: AppColors.muted)
                  : Row(
                      children: [
                        Expanded(
                          child: kv(label, _creds![k] ?? 'غير محفوظ', ltr: _creds![k] != null, color: AppColors.rose),
                        ),
                        if (_creds![k] != null)
                          IconButton(
                            tooltip: tr('نسخ'),
                            icon: const Icon(Icons.copy, size: 17),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: _creds![k]!));
                              showToast(context, 'تم النسخ');
                            },
                          ),
                      ],
                    ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (canReveal)
                  FilledButton.tonalIcon(
                    icon: Icon(_creds == null ? Icons.lock_open_rounded : Icons.lock_rounded, size: 18),
                    label: Text(_creds == null ? 'إظهار بيانات الدخول' : 'إخفاء'),
                    onPressed: () async {
                      if (_creds != null) return setState(() => _creds = null);
                      final v = await runAction(context, () => ref.read(deviceActionsProvider).revealCredentials(d));
                      if (v != null && mounted) setState(() => _creds = v);
                    },
                  ),
                Text(
                  canReveal ? 'مشفّرة، وكل إظهار يُسجَّل في سجل التدقيق' : 'بيانات الدخول تظهر لمدير تقنية المعلومات ولمن سجّل الجهاز فقط',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                ),
              ],
            ),
          ]),
        section('النسخ الاحتياطية وملفات الإعداد', Icons.settings_backup_restore_rounded, [DeviceFilesSection(device: d, team: team)]),
        section('سجل الجهاز', Icons.history_rounded, [
          if (events.isEmpty)
            const Text('لا توجد حركات مسجلة بعد', style: TextStyle(color: AppColors.muted))
          else
            for (final e in events)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(_eventIcon(e.type), size: 18, color: _eventColor(e.type)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.summary, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                          Text(
                            [e.type.label, _dateTime.format(e.at), if (team[e.byItUserId] != null) team[e.byItUserId]!].join(' • '),
                            style: const TextStyle(fontSize: 11, color: AppColors.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        ]),
      ],
    );
  }

  static IconData _eventIcon(AssetEventType t) => switch (t) {
    AssetEventType.registered => Icons.add_circle_outline,
    AssetEventType.moved => Icons.local_shipping_outlined,
    AssetEventType.handover => Icons.person_add_alt_1_outlined,
    AssetEventType.returned => Icons.assignment_return_outlined,
    AssetEventType.transferred => Icons.swap_horiz_rounded,
    AssetEventType.upgraded => Icons.upgrade_rounded,
    AssetEventType.credentials => Icons.key_rounded,
    _ => Icons.info_outline,
  };

  static Color _eventColor(AssetEventType t) => switch (t) {
    AssetEventType.upgraded => AppColors.emerald,
    AssetEventType.transferred || AssetEventType.handover => AppColors.violet,
    AssetEventType.moved => AppColors.amber,
    AssetEventType.credentials => AppColors.rose,
    _ => AppColors.sky,
  };
}
