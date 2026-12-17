import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/org/org_data.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'device_details.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

class DevicesPage extends ConsumerStatefulWidget {
  const DevicesPage({super.key});
  @override
  ConsumerState<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends ConsumerState<DevicesPage> {
  String _q = '';
  String _type = 'ALL';
  String _status = 'ALL';
  String _site = 'ALL';
  String _scope = 'ALL';
  bool? _table; // null: table on wide screens, cards on phones
  int _sortCol = 0;
  bool _asc = true;

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final user = ref.watch(sessionProvider);
    final all = ref.watch(devicesProvider).value ?? const <Device>[];
    final table = _table ?? isWide(context);
    final inBranchScope = all.where((d) => inBranch(branch, d.branch)).toList();
    final sites = [
      for (final c in Branches.codes)
        if (inBranchScope.any((d) => d.branch == c)) c,
      for (final c in {...inBranchScope.map((d) => d.branch)})
        if (!Branches.codes.contains(c)) c,
    ];
    if (_site != 'ALL' && !sites.contains(_site)) _site = 'ALL';
    final inScope = inBranchScope.where((d) => _site == 'ALL' || d.branch == _site).toList();
    final list =
        inScope
            .where(
              (d) =>
                  (_type == 'ALL' || d.type.db == _type) &&
                  (_status == 'ALL' || d.status.db == _status) &&
                  (_scope == 'ALL' || d.scope.db == _scope) &&
                  (_q.isEmpty || d.matches(_q)),
            )
            .toList()
          ..sort((a, b) => (a.code ?? a.model).compareTo(b.code ?? b.model));
    final groups = <String, List<Device>>{
      for (final s in sites)
        if (list.any((d) => d.branch == s)) s: list.where((d) => d.branch == s).toList(),
    };
    Widget body(List<Device> l) => table
        ? _DevicesTable(
            l,
            sortCol: _sortCol,
            asc: _asc,
            onSort: (i, asc) => setState(() {
              _sortCol = i;
              _asc = asc;
            }),
          )
        : Column(
            children: [for (final d in l) Padding(padding: const EdgeInsets.only(bottom: 10), child: _DeviceCard(d))],
          );

    int n(bool Function(Device) f) => inScope.where(f).length;
    final kpis = [
      KpiCard(
        label: 'كل الأجهزة',
        value: '${inScope.length}',
        icon: Icons.devices_rounded,
        color: AppColors.navy2,
        onTap: () => setState(() => _status = 'ALL'),
      ),
      KpiCard(
        label: 'مسلَّمة لموظفين',
        value: '${n((d) => d.status == AssetStatus.assigned)}',
        icon: Icons.person_pin_rounded,
        color: AppColors.violet,
        onTap: () => setState(() => _status = AssetStatus.assigned.db),
      ),
      KpiCard(
        label: 'بالمخزن',
        value: '${n((d) => d.inWarehouse)}',
        icon: Icons.inventory_2_rounded,
        color: AppColors.emerald,
        onTap: () => setState(() => _status = AssetStatus.inStock.db),
      ),
      KpiCard(
        label: 'في الصيانة',
        value: '${n((d) => d.status == AssetStatus.maintenance)}',
        icon: Icons.build_circle_rounded,
        color: AppColors.amber,
        onTap: () => setState(() => _status = AssetStatus.maintenance.db),
      ),
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'الأجهزة والشبكات',
          subtitle: 'كل جهاز: موقعه، عند أي موظف، حالته ومنذ متى، مواصفاته وإعداداته وسجل نقله وترقيته',
          actions: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, icon: Icon(Icons.table_rows_rounded, size: 18), label: Text('جدول')),
                ButtonSegment(value: false, icon: Icon(Icons.grid_view_rounded, size: 18), label: Text('بطاقات')),
              ],
              selected: {table},
              onSelectionChanged: (v) => setState(() => _table = v.single),
            ),
            if (user?.can(Permission.editAssets) ?? false)
              FilledButton.icon(onPressed: () => openDeviceForm(context), icon: const Icon(Icons.add), label: const Text('إضافة جهاز')),
          ],
        ),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 1000 ? 4 : 2;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final k in kpis) SizedBox(width: (c.maxWidth - 12 * (cols - 1)) / cols, child: k)],
            );
          },
        ),
        if (sites.length > 1) ...[
          const SizedBox(height: 16),
          const Text(
            'حسب الموقع',
            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _SiteChip(label: 'كل المواقع', devices: inBranchScope, selected: _site == 'ALL', onTap: () => setState(() => _site = 'ALL')),
              for (final s in sites)
                _SiteChip(
                  label: Branches.label(s),
                  devices: inBranchScope.where((d) => d.branch == s).toList(),
                  selected: _site == s,
                  onTap: () => setState(() => _site = _site == s ? 'ALL' : s),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SearchField(hint: 'بحث بالموديل أو السيريال أو الموقع', onChanged: (v) => setState(() => _q = v)),
            Select<String>(
              value: _type,
              items: {'ALL': 'جميع تصنيفات الأجهزة', for (final t in DeviceType.values) t.db: t.label},
              onChanged: (v) => setState(() => _type = v),
            ),
            Select<String>(
              value: _status,
              width: 200,
              items: {'ALL': 'كل الحالات', for (final st in AssetStatus.values) st.db: st.label},
              onChanged: (v) => setState(() => _status = v),
            ),
            Select<String>(
              value: _scope,
              width: 200,
              items: {'ALL': 'شخصية ومشتركة', for (final s in DeviceScope.values) s.db: s.label},
              onChanged: (v) => setState(() => _scope = v),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (list.isEmpty)
          const EmptyState('لا توجد أجهزة مطابقة')
        else if (groups.length <= 1)
          body(list)
        else
          for (final g in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.location_on_rounded, color: AppColors.amber, size: 20),
                  const SizedBox(width: 6),
                  Text(
                    Branches.label(g.key),
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.navy),
                  ),
                  const SizedBox(width: 8),
                  Pill('${g.value.length} جهاز', color: AppColors.muted),
                ],
              ),
            ),
            body(g.value),
            const SizedBox(height: 16),
          ],
      ],
    );
  }
}

/// A site with how many devices it has, in custody, shared and in stock.
class _SiteChip extends StatelessWidget {
  const _SiteChip({required this.label, required this.devices, required this.selected, required this.onTap});
  final String label;
  final List<Device> devices;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    int n(bool Function(Device) f) => devices.where(f).length;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 210,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? AppColors.sky.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? AppColors.sky : AppColors.border, width: selected ? 1.6 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.location_on_outlined, size: 17, color: AppColors.amber),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${devices.length}',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: AppColors.navy),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${n((d) => d.assignedEmployeeId != null)} بعهدة • ${n((d) => d.shared)} مشترك • ${n((d) => d.inWarehouse)} بالمخزن',
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

Color assetStatusColor(AssetStatus s) => switch (s) {
  AssetStatus.inStock => AppColors.emerald,
  AssetStatus.deployed => AppColors.sky,
  AssetStatus.assigned => AppColors.violet,
  AssetStatus.maintenance => AppColors.amber,
  AssetStatus.lostStolen => AppColors.rose,
  AssetStatus.retired => AppColors.muted,
};

IconData deviceIcon(DeviceType t) => switch (t) {
  DeviceType.network => Icons.router_rounded,
  DeviceType.computer => Icons.laptop_windows_rounded,
  DeviceType.mobile => Icons.phone_android_rounded,
  DeviceType.printer => Icons.print_rounded,
  DeviceType.other => Icons.devices_other_rounded,
};

/// Sortable table for Windows / wide screens.
class _DevicesTable extends ConsumerWidget {
  const _DevicesTable(this.list, {required this.sortCol, required this.asc, required this.onSort});
  final List<Device> list;
  final int sortCol;
  final bool asc;
  final void Function(int, bool) onSort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    final canEdit = user?.can(Permission.editAssets) ?? false;
    final canDelete = user?.can(Permission.deleteRecords) ?? false;
    final emps = {for (final e in ref.watch(employeesProvider).value ?? const <Employee>[]) e.id: e.name};
    final events = ref.watch(assetEventsProvider).value ?? const <AssetEvent>[];
    String holder(Device d) => d.assignedEmployeeId == null ? '' : (emps[d.assignedEmployeeId] ?? '-');
    final since = {for (final d in list) d.id: deviceSince(d, events)};
    final keys = <Comparable<Object> Function(Device)>[
      (d) => d.code ?? '',
      (d) => '${d.brand} ${d.model}',
      (d) => d.categoryLabel,
      (d) => d.serial,
      (d) => Branches.label(d.branch),
      (d) => d.status.label,
      (d) => holder(d),
      (d) => since[d.id] ?? DateTime(1970),
    ];
    final rows = [...list]
      ..sort((a, b) => asc ? keys[sortCol](a).compareTo(keys[sortCol](b)) : keys[sortCol](b).compareTo(keys[sortCol](a)));

    DataColumn col(String t) => DataColumn(label: Text(t), onSort: onSort);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: c.maxWidth),
            child: DataTable(
              sortColumnIndex: sortCol,
              sortAscending: asc,
              headingRowHeight: 46,
              dataRowMinHeight: 54,
              dataRowMaxHeight: 62,
              horizontalMargin: 16,
              columnSpacing: 22,
              columns: [
                col('الرمز'),
                col('الجهاز'),
                col('التصنيف'),
                col('السيريال'),
                col('الفرع / الموقع'),
                col('الحالة'),
                col('العهدة / الاستخدام'),
                col('منذ'),
                const DataColumn(label: Text('إجراءات')),
              ],
              rows: [
                for (final d in rows)
                  DataRow(
                    cells: [
                      DataCell(
                        Text(
                          d.code ?? '-',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      DataCell(
                        onTap: () => showDeviceDetails(context, d.id),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: AppColors.sky.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(deviceIcon(d.type), size: 18, color: AppColors.sky),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  [if (d.brand.isNotEmpty) d.brand, d.model].join(' '),
                                  style: const TextStyle(fontWeight: FontWeight.w800),
                                ),
                                if (d.hwSummary.isNotEmpty || (d.osType ?? d.adminUrl) != null)
                                  Text(
                                    d.hwSummary.isNotEmpty ? d.hwSummary : (d.osType ?? d.adminUrl!),
                                    style: const TextStyle(fontSize: 11, color: AppColors.muted),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      DataCell(Text(d.categoryLabel)),
                      DataCell(Text(d.serial.isEmpty ? '-' : d.serial, textDirection: TextDirection.ltr)),
                      DataCell(Text([Branches.label(d.branch), if (d.location.isNotEmpty) d.location].join(' • '))),
                      DataCell(Pill(d.status.label, color: assetStatusColor(d.status))),
                      DataCell(
                        holder(d).isEmpty
                            ? Text(
                                d.shared ? 'مشترك لجميع الموظفين' : (d.inWarehouse ? 'بالمخزن' : '-'),
                                style: TextStyle(color: d.shared ? AppColors.cyan : AppColors.muted, fontWeight: FontWeight.w700),
                              )
                            : InkWell(
                                onTap: () => context.go('/employees/${d.assignedEmployeeId}'),
                                child: Text(
                                  holder(d),
                                  style: const TextStyle(color: AppColors.sky, fontWeight: FontWeight.w700),
                                ),
                              ),
                      ),
                      DataCell(
                        Text(since[d.id] == null ? '-' : sinceLabel(since[d.id]).split(' (').first, style: const TextStyle(fontSize: 12)),
                      ),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: tr('التفاصيل والإعدادات وبيانات الدخول'),
                              icon: const Icon(Icons.info_outline_rounded, size: 19),
                              onPressed: () => showDeviceDetails(context, d.id),
                            ),
                            if (canEdit)
                              IconButton(
                                tooltip: tr('تعديل'),
                                icon: const Icon(Icons.edit_outlined, size: 19),
                                onPressed: () => openDeviceForm(context, existing: d),
                              ),
                            if (canDelete)
                              IconButton(
                                tooltip: tr('حذف'),
                                icon: const Icon(Icons.delete_outline, size: 19, color: AppColors.rose),
                                onPressed: () async {
                                  if (await confirmDelete(context, d.model) && context.mounted) {
                                    await runAction(context, () => ref.read(deviceActionsProvider).delete(d), success: 'تم حذف الجهاز');
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceCard extends ConsumerStatefulWidget {
  const _DeviceCard(this.d);
  final Device d;
  @override
  ConsumerState<_DeviceCard> createState() => _DeviceCardState();
}

class _DeviceCardState extends ConsumerState<_DeviceCard> {
  IconData get _icon => deviceIcon(widget.d.type);

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final net = d.type == DeviceType.network;
    final since = deviceSince(d, ref.watch(assetEventsProvider).value ?? const <AssetEvent>[]);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: (net ? AppColors.sky : AppColors.navy).withValues(alpha: 0.12),
                  child: Icon(_icon, color: net ? AppColors.sky : AppColors.navy),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [if (d.brand.isNotEmpty) d.brand, d.model].join(' '),
                        style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                      ),
                      Text(
                        '${d.code ?? ''}  •  S/N: ${d.serial}',
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontSize: 11, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'edit') openDeviceForm(context, existing: d);
                    if (v == 'delete') {
                      final ok = await confirmDelete(context, d.model);
                      if (ok && context.mounted) {
                        await runAction(context, () => ref.read(deviceActionsProvider).delete(d), success: 'تم حذف الجهاز');
                      }
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('تعديل')),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('حذف', style: TextStyle(color: AppColors.rose)),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Pill(d.categoryLabel, color: net ? AppColors.sky : AppColors.navy),
                Pill(Branches.label(d.branch), color: AppColors.amber, icon: Icons.location_on_outlined),
                if (d.location.isNotEmpty) Pill(d.location, color: AppColors.muted),
                if (d.shared) const Pill('مشترك لجميع الموظفين', color: AppColors.cyan, icon: Icons.groups_2_outlined),
                Pill(
                  d.assignedEmployeeId != null
                      ? 'بعهدة: ${ref.watch(employeesProvider).value?.where((e) => e.id == d.assignedEmployeeId).firstOrNull?.name ?? '-'}'
                      : d.status.label,
                  color: d.inWarehouse ? AppColors.emerald : (d.assignedEmployeeId != null ? AppColors.navy : AppColors.muted),
                  icon: d.inWarehouse ? Icons.inventory_2_outlined : Icons.person_outline,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 24,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (net) ...[
                  _kv('صفحة الإعدادات', d.adminUrl ?? '-', ltr: true),
                  _kv('SSID', d.ssid ?? '-', ltr: true),
                ] else ...[
                  if (d.hwSummary.isNotEmpty) _kv('المواصفات', d.hwSummary),
                  _kv('النظام', d.osType ?? '-', ltr: true),
                  _kv('الحالة', d.conditionLabel),
                  if ((d.specs ?? '').isNotEmpty) _kv('ملاحظات', d.specs!),
                ],
                _kv('منذ', sinceLabel(since)),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => showDeviceDetails(context, d.id),
                icon: const Icon(Icons.info_outline_rounded, size: 18),
                label: const Text('التفاصيل والإعدادات والسجل'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v, {bool ltr = false}) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$k: ',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        TextSpan(
          text: ltr ? '\u200E$v' : v,
          style: const TextStyle(color: AppColors.sky),
        ),
      ],
    ),
    style: const TextStyle(fontSize: 12),
  );
}

Future<bool> confirmDelete(BuildContext context, String what) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: Text('هل تريد حذف "$what"؟ سيتم تسجيل العملية في سجل التدقيق.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.rose),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    ) ??
    false;

enum _Holder { stock, employee, transfer }

void openDeviceForm(BuildContext context, {Device? existing}) {
  showAdaptiveForm(
    context,
    title: existing == null ? 'إضافة جهاز جديد' : 'تعديل الجهاز',
    builder: (_) => _DeviceForm(existing: existing),
  );
}

class _DeviceForm extends ConsumerStatefulWidget {
  const _DeviceForm({this.existing});
  final Device? existing;
  @override
  ConsumerState<_DeviceForm> createState() => _DeviceFormState();
}

class _DeviceFormState extends ConsumerState<_DeviceForm> {
  final _form = GlobalKey<FormState>();
  late String _category = widget.existing?.category ?? 'laptop';
  late String _branch = widget.existing?.branch ?? Branches.first;
  late AssetStatus _status = widget.existing?.status ?? AssetStatus.inStock;
  late String? _employee = widget.existing?.assignedEmployeeId;
  late final _brand = TextEditingController(text: widget.existing?.brand);
  late final _model = TextEditingController(text: widget.existing?.model);
  late final _serial = TextEditingController(text: widget.existing?.serial);
  late final _location = TextEditingController(text: widget.existing?.location);
  late final _specs = TextEditingController(text: widget.existing?.specs);
  late final _os = TextEditingController(text: widget.existing?.osType);
  late final _ssid = TextEditingController(text: widget.existing?.ssid);
  late final _url = TextEditingController(text: widget.existing?.adminUrl);
  final _creds = <String, TextEditingController>{};
  final _show = <String>{};
  late DeviceScope _scope =
      widget.existing?.scope ?? (DeviceType.ofCategory(_category).usuallyShared ? DeviceScope.shared : DeviceScope.employee);
  late final Map<String, String> _hw = {...?widget.existing?.hw};
  late final _gpuModel = TextEditingController(text: widget.existing?.hw['gpu_model']);
  late String _condition = widget.existing?.condition ?? 'new';
  late _Holder _holder = _employee == null ? _Holder.stock : _Holder.employee;

  static const _cpus = HwOptions.cpus;
  static const _rams = HwOptions.rams;
  static const _storages = HwOptions.storages;
  static const _laptopScreens = HwOptions.laptopScreens;
  static const _desktopScreens = HwOptions.desktopScreens;

  /// Dropdown with the common values, keeping any other value already stored.
  Widget _pick(String key, String label, List<String> options, {String Function(String)? show}) {
    final v = _hw[key];
    return Select<String?>(
      label: label,
      width: null,
      value: v,
      items: {null: '—', for (final o in options) o: show?.call(o) ?? o, if (v != null && !options.contains(v)) v: show?.call(v) ?? v},
      onChanged: (x) => setState(() => x == null ? _hw.remove(key) : _hw[key] = x),
    );
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final e = widget.existing;
    final shared = _scope == DeviceScope.shared;
    if (!shared && _holder != _Holder.stock && _employee == null) {
      showToast(context, 'اختر الموظف المستلم', error: true);
      return;
    }
    if (_holder == _Holder.transfer && _employee == e?.assignedEmployeeId) {
      showToast(context, 'اختر موظفاً غير الحامل الحالي للجهاز', error: true);
      return;
    }
    final d = Device(
      id: e?.id ?? newId(),
      code: e?.code ?? 'DEV-${DateTime.now().millisecondsSinceEpoch % 100000}',
      category: _category,
      brand: _brand.text.trim(),
      model: _model.text.trim(),
      serial: _serial.text.trim(),
      branch: _branch,
      location: _location.text.trim(),
      specs: _specs.text.trim(),
      osType: _os.text.trim(),
      ssid: _ssid.text.trim(),
      adminUrl: _url.text.trim(),
      assignedEmployeeId: shared || _holder == _Holder.stock ? null : _employee,
      status: shared
          ? (_status == AssetStatus.assigned || _status == AssetStatus.inStock ? AssetStatus.deployed : _status)
          : (_holder == _Holder.stock && _status == AssetStatus.assigned ? AssetStatus.inStock : _status),
      scope: _scope,
      registeredBy: e?.registeredBy,
      createdAt: e?.createdAt,
      notes: e?.notes ?? '',
      hw: DeviceType.ofCategory(_category) == DeviceType.computer
          ? {
              ..._hw..remove('gpu_model'),
              if (_hw['gpu'] == 'dedicated' && _gpuModel.text.trim().isNotEmpty) 'gpu_model': _gpuModel.text.trim(),
            }
          : const {},
      condition: _condition,
    );
    final ok = await runAction(context, () async {
      await ref.read(deviceActionsProvider).save(d, credentials: {for (final c in _creds.entries) c.key: c.value.text});
      return true;
    }, success: 'تم حفظ الجهاز وتشفير بيانات الدخول');
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final net = DeviceType.ofCategory(_category) == DeviceType.network;
    final employees = [...(ref.watch(employeesProvider).value ?? const <Employee>[])]..sort((a, b) => a.name.compareTo(b.name));
    const gap = SizedBox(height: 12);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Select<String>(
            label: 'نوع الجهاز',
            width: null,
            value: _category,
            items: {
              ...OrgData.options('asset_category'),
              if (!OrgData.options('asset_category').containsKey(_category)) _category: _category,
            },
            onChanged: (v) => setState(() {
              _category = v;
              if (widget.existing == null) {
                _scope = DeviceType.ofCategory(v).usuallyShared ? DeviceScope.shared : DeviceScope.employee;
              }
            }),
          ),
          gap,
          const Text(
            'الجهاز مخصص',
            style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
          ),
          const SizedBox(height: 6),
          SegmentedButton<DeviceScope>(
            segments: const [
              ButtonSegment(value: DeviceScope.employee, label: Text('لموظف'), icon: Icon(Icons.person_outline)),
              ButtonSegment(value: DeviceScope.shared, label: Text('لجميع الموظفين'), icon: Icon(Icons.groups_2_outlined)),
            ],
            selected: {_scope},
            onSelectionChanged: (x) => setState(() => _scope = x.first),
          ),
          const SizedBox(height: 4),
          Text(
            _scope == DeviceScope.shared
                ? 'جهاز مشترك (راوتر، نقطة وصول، طابعة...): لا يكون بعهدة موظف، ويُحدد موقعه ومكانه.'
                : 'جهاز شخصي: يكون بعهدة موظف أو بالمخزن.',
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
          gap,
          TextFormField(
            controller: _brand,
            decoration: InputDecoration(labelText: tr('الشركة المصنعة')),
          ),
          gap,
          TextFormField(
            controller: _model,
            decoration: InputDecoration(labelText: tr('الموديل / الاسم *')),
            validator: (v) => (v ?? '').trim().isEmpty ? tr('مطلوب') : null,
          ),
          gap,
          TextFormField(
            controller: _serial,
            decoration: InputDecoration(labelText: tr('الرقم التسلسلي / IMEI')),
          ),
          gap,
          if (DeviceType.ofCategory(_category) == DeviceType.computer) ...[
            const Text(
              'مواصفات الجهاز',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
            ),
            const SizedBox(height: 8),
            _pick('cpu', 'المعالج', _cpus),
            gap,
            Row(
              children: [
                Expanded(child: _pick('ram', 'الرام', _rams)),
                const SizedBox(width: 8),
                Expanded(child: _pick('storage', 'التخزين', _storages)),
              ],
            ),
            gap,
            Row(
              children: [
                Expanded(
                  child: _pick('gpu', 'كرت الشاشة', const [
                    'integrated',
                    'dedicated',
                  ], show: (v) => v == 'dedicated' ? 'يوجد كرت شاشة منفصل' : 'مدمج فقط (بدون كرت)'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _pick(
                    'screen',
                    _category == 'desktop' ? 'مقاس الشاشة (بوصة)' : 'حجم الشاشة (بوصة)',
                    _category == 'desktop' ? _desktopScreens : _laptopScreens,
                  ),
                ),
              ],
            ),
            if (_hw['gpu'] == 'dedicated') ...[
              gap,
              TextFormField(
                controller: _gpuModel,
                decoration: InputDecoration(labelText: tr('نوع كرت الشاشة (مثال: RTX 3050 4GB)')),
              ),
            ],
            gap,
          ],
          Select<String>(
            label: 'الموقع (الفرع)',
            width: null,
            value: _branch,
            items: {for (final c in Branches.codes) c: Branches.label(c)},
            onChanged: (v) => setState(() => _branch = v),
          ),
          gap,
          TextFormField(
            controller: _location,
            decoration: InputDecoration(labelText: tr('المكان داخل الموقع (مكتب / غرفة السيرفرات / الطابق...)')),
          ),
          gap,
          Select<String>(
            label: 'حالة الجهاز',
            width: null,
            value: _condition,
            items: Device.conditions,
            onChanged: (v) => setState(() => _condition = v),
          ),
          gap,
          if (_scope == DeviceScope.shared) ...[
            Select<AssetStatus>(
              label: 'الوضع التشغيلي',
              width: null,
              value: _status == AssetStatus.assigned || _status == AssetStatus.inStock ? AssetStatus.deployed : _status,
              items: {
                for (final s in AssetStatus.values)
                  if (s != AssetStatus.assigned && s != AssetStatus.inStock) s: s.label,
              },
              onChanged: (v) => setState(() => _status = v),
            ),
            gap,
          ] else ...[
            const Text(
              'مكان الجهاز الآن',
              style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
            ),
            const SizedBox(height: 6),
            SegmentedButton<_Holder>(
              segments: [
                const ButtonSegment(value: _Holder.stock, label: Text('بالمخزن'), icon: Icon(Icons.inventory_2_outlined)),
                const ButtonSegment(value: _Holder.employee, label: Text('بعهدة موظف'), icon: Icon(Icons.person_outline)),
                if (widget.existing?.assignedEmployeeId != null)
                  const ButtonSegment(value: _Holder.transfer, label: Text('تحويل لموظف آخر'), icon: Icon(Icons.swap_horiz)),
              ],
              selected: {_holder},
              onSelectionChanged: (x) => setState(() {
                _holder = x.first;
                if (_holder == _Holder.stock) {
                  _employee = null;
                } else if (_holder == _Holder.employee) {
                  _employee = widget.existing?.assignedEmployeeId ?? _employee;
                } else {
                  _employee = null;
                }
              }),
            ),
            gap,
            if (_holder == _Holder.transfer && widget.existing?.assignedEmployeeId != null) ...[
              Text(
                'من: ${employees.where((x) => x.id == widget.existing!.assignedEmployeeId).firstOrNull?.name ?? '-'}',
                style: const TextStyle(color: AppColors.muted),
              ),
              const SizedBox(height: 6),
            ],
            if (_holder != _Holder.stock) ...[
              Select<String?>(
                label: _holder == _Holder.transfer ? 'إلى الموظف' : 'الموظف المستلم',
                width: null,
                value: _employee,
                items: {
                  null: '— اختر الموظف —',
                  for (final e in employees)
                    if (_holder != _Holder.transfer || e.id != widget.existing?.assignedEmployeeId) e.id: e.name,
                },
                onChanged: (v) => setState(() => _employee = v),
              ),
              gap,
            ] else ...[
              Select<AssetStatus>(
                label: 'الوضع التشغيلي',
                width: null,
                value: _status == AssetStatus.assigned ? AssetStatus.inStock : _status,
                items: {
                  for (final s in AssetStatus.values)
                    if (s != AssetStatus.assigned) s: s.label,
                },
                onChanged: (v) => setState(() => _status = v),
              ),
              gap,
            ],
          ],
          const Text(
            'الإعدادات وبيانات الدخول',
            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          const SizedBox(height: 8),
          if (net) ...[
            TextFormField(
              controller: _ssid,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('اسم الواي فاي (SSID) الذي أُنشئ')),
            ),
            gap,
          ],
          if (DeviceType.ofCategory(_category) != DeviceType.computer && DeviceType.ofCategory(_category) != DeviceType.mobile) ...[
            TextFormField(
              controller: _url,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('عنوان الدخول لصفحة الإعدادات'), hintText: tr('http://192.168.1.1')),
            ),
            gap,
          ] else ...[
            TextFormField(
              controller: _os,
              decoration: InputDecoration(labelText: tr('نظام التشغيل')),
            ),
            gap,
          ],
          for (final (kind, label) in DeviceType.ofCategory(_category).credentials) ...[
            TextFormField(
              controller: _creds.putIfAbsent(kind, TextEditingController.new),
              obscureText: kind.endsWith('password') && !_show.contains(kind),
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: tr(widget.existing == null ? label : '$label (اتركه فارغاً للإبقاء على المحفوظ)'),
                suffixIcon: kind.endsWith('password')
                    ? IconButton(
                        icon: Icon(_show.contains(kind) ? Icons.visibility_off : Icons.visibility),
                        onPressed: () => setState(() => _show.contains(kind) ? _show.remove(kind) : _show.add(kind)),
                      )
                    : null,
              ),
            ),
            gap,
          ],
          const Text(
            'تُحفظ مشفّرة (AES-256)، ولا تظهر إلا لمدير تقنية المعلومات ولمن سجّل الجهاز.',
            style: TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
          gap,
          TextFormField(
            controller: _specs,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: tr('مواصفات وإعدادات إضافية'),
              hintText: tr('مثال: IP ثابت 192.168.1.10، المنفذ 8080، القناة 6، VLAN 20'),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _save,
            child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
          ),
        ],
      ),
    );
  }
}
