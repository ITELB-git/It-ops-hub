import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final user = ref.watch(sessionProvider);
    final all = ref.watch(devicesProvider).value ?? const <Device>[];
    final list = all
        .where((d) => inBranch(branch, d.branch) && (_type == 'ALL' || d.type.db == _type) && (_q.isEmpty || d.matches(_q)))
        .toList()
      ..sort((a, b) => (a.code ?? a.model).compareTo(b.code ?? b.model));

    return ListView(padding: const EdgeInsets.all(20), children: [
      PageHeader(
        title: 'الأجهزة والشبكات',
        subtitle: 'السيرفرات والراوترات والحواسيب والهواتف والطابعات مع خزنة كلمات المرور المشفرة',
        actions: [
          if (user?.can(Permission.editAssets) ?? false)
            FilledButton.icon(onPressed: () => openDeviceForm(context), icon: const Icon(Icons.add), label: const Text('إضافة جهاز')),
        ],
      ),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SearchField(hint: 'بحث بالموديل أو السيريال أو الموقع', onChanged: (v) => setState(() => _q = v)),
        Select<String>(
          value: _type,
          items: {'ALL': 'جميع تصنيفات الأجهزة', for (final t in DeviceType.values) t.db: t.label},
          onChanged: (v) => setState(() => _type = v),
        ),
      ]),
      const SizedBox(height: 16),
      if (list.isEmpty) const EmptyState('لا توجد أجهزة مطابقة'),
      for (final d in list) Padding(padding: const EdgeInsets.only(bottom: 10), child: _DeviceCard(d)),
    ]);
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

  IconData get _icon => switch (widget.d.type) {
        DeviceType.network => Icons.router_outlined,
        DeviceType.computer => Icons.laptop_windows_outlined,
        DeviceType.mobile => Icons.phone_android_outlined,
        DeviceType.printer => Icons.print_outlined,
        DeviceType.other => Icons.devices_other_outlined,
      };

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
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CircleAvatar(
              backgroundColor: (net ? AppColors.sky : AppColors.navy).withValues(alpha: 0.12),
              child: Icon(_icon, color: net ? AppColors.sky : AppColors.navy),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([if (d.brand.isNotEmpty) d.brand, d.model].join(' '), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                Text('${d.code ?? ''}  •  S/N: ${d.serial}', textDirection: TextDirection.ltr,
                    style: const TextStyle(fontSize: 11, color: AppColors.muted)),
              ]),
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
                PopupMenuItem(value: 'delete', child: Text('حذف', style: TextStyle(color: AppColors.rose))),
              ],
            ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: [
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
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 24, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (net) ...[
              _kv('لوحة التحكم', d.adminUrl ?? '-', ltr: true),
              _kv('SSID', d.ssid ?? '-', ltr: true),
            ] else ...[
              _kv('النظام', d.osType ?? '-', ltr: true),
              _kv('المواصفات', d.specs ?? '-'),
            ],
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(net ? 'باسويرد الإدارة: ' : 'باسويرد الدخول: ',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _revealed != null ? const Color(0xFFFFF1F2) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(_revealed ?? '* * * * * * * *',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                        
                        fontWeight: FontWeight.w800,
                        color: _revealed != null ? AppColors.rose : AppColors.muted)),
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
            ]),
          ]),
        ]),
      ),
    );
  }

  Widget _kv(String k, String v, {bool ltr = false}) => Text.rich(TextSpan(children: [
        TextSpan(text: '$k: ', style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: ltr ? '\u200E$v' : v, style: const TextStyle(color: AppColors.sky)),
      ]), style: const TextStyle(fontSize: 12));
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
              child: const Text('حذف')),
        ],
      ),
    ) ??
    false;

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

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final e = widget.existing;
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
      assignedEmployeeId: _employee,
      status: _status,
      notes: e?.notes ?? '',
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
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Select<String>(
          label: 'نوع الجهاز',
          width: null,
          value: _category,
          items: {...OrgData.options('asset_category'), if (!OrgData.options('asset_category').containsKey(_category)) _category: _category},
          onChanged: (v) => setState(() => _category = v),
        ),
        gap,
        TextFormField(controller: _brand, decoration: const InputDecoration(labelText: 'الشركة المصنعة')),
        gap,
        TextFormField(
          controller: _model,
          decoration: const InputDecoration(labelText: 'الموديل / الاسم *'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null,
        ),
        gap,
        TextFormField(controller: _serial, decoration: const InputDecoration(labelText: 'الرقم التسلسلي / IMEI')),
        gap,
        Select<String>(
          label: 'الفرع',
          width: null,
          value: _branch,
          items: {for (final c in Branches.codes) c: Branches.label(c)},
          onChanged: (v) => setState(() => _branch = v),
        ),
        gap,
        TextFormField(controller: _location, decoration: const InputDecoration(labelText: 'الموقع (مكتب / غرفة السيرفرات...)')),
        gap,
        Select<String?>(
          label: 'بعهدة الموظف',
          width: null,
          value: _employee,
          items: {null: '— غير مسلَّم لموظف —', for (final e in employees) e.id: e.name},
          onChanged: (v) => setState(() => _employee = v),
        ),
        gap,
        if (_employee == null) ...[
          Select<AssetStatus>(
            label: 'الحالة',
            width: null,
            value: _status == AssetStatus.assigned ? AssetStatus.inStock : _status,
            items: {for (final s in AssetStatus.values) if (s != AssetStatus.assigned) s: s.label},
            onChanged: (v) => setState(() => _status = v),
          ),
          gap,
        ],
        if (net) ...[
          TextFormField(controller: _ssid, decoration: const InputDecoration(labelText: 'اسم الشبكة SSID')),
          gap,
          TextFormField(controller: _url, decoration: const InputDecoration(labelText: 'رابط لوحة التحكم')),
        ] else ...[
          TextFormField(controller: _os, decoration: const InputDecoration(labelText: 'نظام التشغيل')),
          gap,
          TextFormField(controller: _specs, decoration: const InputDecoration(labelText: 'المواصفات')),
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
        FilledButton(onPressed: _save, child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ'))),
      ]),
    );
  }
}
