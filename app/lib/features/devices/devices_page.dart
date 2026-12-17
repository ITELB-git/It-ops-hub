import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'domain.dart';

class DevicesPage extends ConsumerStatefulWidget {
  const DevicesPage({super.key});
  @override
  ConsumerState<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends ConsumerState<DevicesPage> {
  String _q = '';
  String _type = 'ALL';
  String _status = 'ALL';
  bool? _table; // null: table on wide screens, cards on phones
  int _sortCol = 0;
  bool _asc = true;

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final user = ref.watch(sessionProvider);
    final all = ref.watch(devicesProvider).value ?? const <Device>[];
    final inScope = all.where((d) => inBranch(branch, d.branch)).toList();
    final list =
        inScope
            .where(
              (d) =>
                  (_type == 'ALL' || d.type.db == _type) && (_status == 'ALL' || d.status.db == _status) && (_q.isEmpty || d.matches(_q)),
            )
            .toList()
          ..sort((a, b) => (a.code ?? a.model).compareTo(b.code ?? b.model));
    final table = _table ?? isWide(context);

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
          subtitle: 'السيرفرات والراوترات والحواسيب والهواتف والطابعات مع خزنة كلمات المرور المشفرة',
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
          ],
        ),
        const SizedBox(height: 16),
        if (list.isEmpty)
          const EmptyState('لا توجد أجهزة مطابقة')
        else if (table)
          _DevicesTable(
            list,
            sortCol: _sortCol,
            asc: _asc,
            onSort: (i, asc) => setState(() {
              _sortCol = i;
              _asc = asc;
            }),
          )
        else
          for (final d in list) Padding(padding: const EdgeInsets.only(bottom: 10), child: _DeviceCard(d)),
      ],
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
    String holder(Device d) => d.assignedEmployeeId == null ? '' : (emps[d.assignedEmployeeId] ?? '-');
    final keys = <Comparable<Object> Function(Device)>[
      (d) => d.code ?? '',
      (d) => '${d.brand} ${d.model}',
      (d) => d.categoryLabel,
      (d) => d.serial,
      (d) => Branches.label(d.branch),
      (d) => d.status.label,
      (d) => holder(d),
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
                col('العهدة'),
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
                            ? const Text('-', style: TextStyle(color: AppColors.muted))
                            : InkWell(
                                onTap: () => context.go('/employees/${d.assignedEmployeeId}'),
                                child: Text(
                                  holder(d),
                                  style: const TextStyle(color: AppColors.sky, fontWeight: FontWeight.w700),
                                ),
                              ),
                      ),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'كلمة المرور',
                              icon: const Icon(Icons.key_rounded, size: 19),
                              onPressed: () => _reveal(context, ref, d),
                            ),
                            if (canEdit)
                              IconButton(
                                tooltip: 'تعديل',
                                icon: const Icon(Icons.edit_outlined, size: 19),
                                onPressed: () => openDeviceForm(context, existing: d),
                              ),
                            if (canDelete)
                              IconButton(
                                tooltip: 'حذف',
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

  Future<void> _reveal(BuildContext context, WidgetRef ref, Device d) async {
    final v = await runAction(context, () => ref.read(deviceActionsProvider).reveal(d));
    if (!context.mounted || v == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('كلمة مرور ${d.model}'),
        content: SelectableText(
          v,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.rose),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('نسخ'),
            onPressed: () => Clipboard.setData(ClipboardData(text: v)),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
        ],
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
  String? _revealed;

  IconData get _icon => deviceIcon(widget.d.type);

  Future<void> _toggleReveal() async {
    if (_revealed != null) return setState(() => _revealed = null);
    final v = await runAction(context, () => ref.read(deviceActionsProvider).reveal(widget.d));
    if (!mounted) return;
    if (v == null) {
      if (ref.read(sessionProvider)?.can(Permission.revealSecrets) ?? false) {
        showToast(context, 'لا توجد كلمة مرور محفوظة لهذا الجهاز');
      }
      return;
    }
    setState(() => _revealed = v);
    showToast(context, '🔓 تم فك التشفير وتسجيل العملية في سجل التدقيق');
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final user = ref.watch(sessionProvider);
    final canReveal = user?.can(Permission.revealSecrets) ?? false;
    final net = d.type == DeviceType.network;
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
                  _kv('لوحة التحكم', d.adminUrl ?? '-', ltr: true),
                  _kv('SSID', d.ssid ?? '-', ltr: true),
                ] else ...[
                  if (d.hwSummary.isNotEmpty) _kv('المواصفات', d.hwSummary),
                  _kv('النظام', d.osType ?? '-', ltr: true),
                  _kv('الحالة', d.conditionLabel),
                  if ((d.specs ?? '').isNotEmpty) _kv('ملاحظات', d.specs!),
                ],
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(net ? 'باسويرد الإدارة: ' : 'باسويرد الدخول: ', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: _revealed != null ? const Color(0xFFFFF1F2) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _revealed ?? '* * * * * * * *',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(fontWeight: FontWeight.w800, color: _revealed != null ? AppColors.rose : AppColors.muted),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (_revealed != null)
                      IconButton(
                        tooltip: 'نسخ',
                        icon: const Icon(Icons.copy, size: 18),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _revealed!));
                          showToast(context, 'تم النسخ');
                        },
                      ),
                    TextButton.icon(
                      onPressed: _toggleReveal,
                      icon: Icon(canReveal ? (_revealed != null ? Icons.visibility_off : Icons.visibility) : Icons.lock, size: 18),
                      label: Text(canReveal ? (_revealed != null ? 'إخفاء' : 'كشف') : 'محظور'),
                    ),
                  ],
                ),
              ],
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
  final _secret = TextEditingController();
  bool _obscure = true;
  late final Map<String, String> _hw = {...?widget.existing?.hw};
  late final _gpuModel = TextEditingController(text: widget.existing?.hw['gpu_model']);
  late String _condition = widget.existing?.condition ?? 'new';
  late _Holder _holder = _employee == null ? _Holder.stock : _Holder.employee;

  static const _cpus = [
    'Core i3',
    'Core i5',
    'Core i7',
    'Core i9',
    'Core Ultra 5',
    'Core Ultra 7',
    'Ryzen 3',
    'Ryzen 5',
    'Ryzen 7',
    'Ryzen 9',
    'Celeron / Pentium',
    'Apple M1',
    'Apple M2',
    'Apple M3',
    'Apple M4',
    'Xeon',
  ];
  static const _rams = ['4GB', '8GB', '12GB', '16GB', '24GB', '32GB', '64GB'];
  static const _storages = ['128GB SSD', '256GB SSD', '512GB SSD', '1TB SSD', '2TB SSD', '500GB HDD', '1TB HDD', '256GB SSD + 1TB HDD'];
  static const _laptopScreens = ['11.6', '13.3', '14', '15.6', '16', '17.3'];
  static const _desktopScreens = ['19.5', '21.5', '23.8', '27', '32'];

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
    if (_holder != _Holder.stock && _employee == null) {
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
      assignedEmployeeId: _holder == _Holder.stock ? null : _employee,
      status: _holder == _Holder.stock && _status == AssetStatus.assigned ? AssetStatus.inStock : _status,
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
      await ref.read(deviceActionsProvider).save(d, secret: _secret.text);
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
            onChanged: (v) => setState(() => _category = v),
          ),
          gap,
          TextFormField(
            controller: _brand,
            decoration: const InputDecoration(labelText: 'الشركة المصنعة'),
          ),
          gap,
          TextFormField(
            controller: _model,
            decoration: const InputDecoration(labelText: 'الموديل / الاسم *'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null,
          ),
          gap,
          TextFormField(
            controller: _serial,
            decoration: const InputDecoration(labelText: 'الرقم التسلسلي / IMEI'),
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
                decoration: const InputDecoration(labelText: 'نوع كرت الشاشة (مثال: RTX 3050 4GB)'),
              ),
            ],
            gap,
          ],
          Select<String>(
            label: 'الفرع',
            width: null,
            value: _branch,
            items: {for (final c in Branches.codes) c: Branches.label(c)},
            onChanged: (v) => setState(() => _branch = v),
          ),
          gap,
          TextFormField(
            controller: _location,
            decoration: const InputDecoration(labelText: 'الموقع (مكتب / غرفة السيرفرات...)'),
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
          if (net) ...[
            TextFormField(
              controller: _ssid,
              decoration: const InputDecoration(labelText: 'اسم الشبكة SSID'),
            ),
            gap,
            TextFormField(
              controller: _url,
              decoration: const InputDecoration(labelText: 'رابط لوحة التحكم'),
            ),
          ] else ...[
            TextFormField(
              controller: _os,
              decoration: const InputDecoration(labelText: 'نظام التشغيل'),
            ),
            gap,
            TextFormField(
              controller: _specs,
              decoration: const InputDecoration(labelText: 'ملاحظات أو مواصفات إضافية'),
            ),
          ],
          gap,
          TextFormField(
            controller: _secret,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: widget.existing == null
                  ? (net ? 'باسويرد لوحة الإدارة' : 'باسويرد الدخول')
                  : 'باسويرد جديد (اتركه فارغاً للإبقاء على الحالي)',
              helperText: 'يُحفظ مشفراً (AES-256) ولا يظهر إلا لمدير تقنية المعلومات',
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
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
