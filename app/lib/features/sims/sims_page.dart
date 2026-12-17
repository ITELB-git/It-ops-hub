import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'bills_tab.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

class SimsPage extends ConsumerStatefulWidget {
  const SimsPage({super.key});
  @override
  ConsumerState<SimsPage> createState() => _SimsPageState();
}

class _SimsPageState extends ConsumerState<SimsPage> {
  String _q = '';
  String _prov = 'ALL';
  String _status = 'ALL';
  String _type = 'ALL';
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final user = ref.watch(sessionProvider);
    final all = ref.watch(simsProvider).value ?? const <Sim>[];
    final list =
        all
            .where(
              (s) =>
                  inBranch(branch, s.branch) &&
                  (_prov == 'ALL' || s.provider == _prov) &&
                  (_status == 'ALL' || s.status.db == _status) &&
                  (_type == 'ALL' || s.type.db == _type) &&
                  (_q.isEmpty || s.matches(_q)),
            )
            .toList()
          ..sort((a, b) => a.number.compareTo(b.number));
    final canToggle = user?.can(Permission.toggleSimStatus) ?? false;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'الشرائح والاتصالات',
          subtitle: 'الشرائح: النوع (مكالمات / بيانات / GPS)، شركة الاتصالات، الباقة وتكلفتها، المالك والحالة',
          actions: [
            if (_tab == 0 && (user?.can(Permission.editAssets) ?? false))
              FilledButton.icon(onPressed: () => _openForm(context), icon: const Icon(Icons.add), label: const Text('إضافة شريحة')),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, icon: Icon(Icons.sim_card_outlined), label: Text('الشرائح')),
              ButtonSegment(value: 1, icon: Icon(Icons.receipt_long_outlined), label: Text('الفواتير الشهرية')),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
        ),
        const SizedBox(height: 16),
        if (_tab == 1) const BillsView(),
        if (_tab == 0) ...[
          KpiRow([
            KpiCard(
              label: 'كل الشرائح',
              value: '${all.length}',
              icon: Icons.sim_card_outlined,
              color: AppColors.navy,
              onTap: () => setState(() => _status = 'ALL'),
            ),
            KpiCard(
              label: 'نشطة',
              value: '${all.where((s) => s.status == SimStatus.active).length}',
              icon: Icons.signal_cellular_alt,
              color: AppColors.emerald,
              onTap: () => setState(() => _status = SimStatus.active.db),
            ),
            KpiCard(
              label: 'احتياط بالمخزن',
              value: '${all.where((s) => s.status == SimStatus.inactive).length}',
              icon: Icons.inventory_2_outlined,
              color: AppColors.sky,
              onTap: () => setState(() => _status = SimStatus.inactive.db),
            ),
            KpiCard(
              label: 'موقوفة أو مفقودة',
              value: '${all.where((s) => s.status == SimStatus.suspended || s.status == SimStatus.lost).length}',
              icon: Icons.signal_cellular_off,
              color: AppColors.rose,
            ),
          ]),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SearchField(hint: 'بحث بالرقم أو ICCID أو المالك', onChanged: (v) => setState(() => _q = v)),
              Select<String>(
                value: _prov,
                items: {'ALL': 'جميع الشبكات', ...OrgSettings.simProviders},
                onChanged: (v) => setState(() => _prov = v),
              ),
              Select<String>(
                value: _status,
                items: {'ALL': 'جميع الحالات', for (final s in SimStatus.values) s.db: s.label},
                onChanged: (v) => setState(() => _status = v),
              ),
              Select<String>(
                value: _type,
                items: {'ALL': 'كل الأنواع', for (final t in SimType.values) t.db: t.label},
                onChanged: (v) => setState(() => _type = v),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (list.isEmpty) const EmptyState('لا توجد شرائح مطابقة'),
          for (final s in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  onTap: (user?.can(Permission.editAssets) ?? false) ? () => _openForm(context, s) : null,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  leading: CircleAvatar(
                    backgroundColor: _providerColor(s.provider).withValues(alpha: 0.15),
                    child: Text(
                      s.providerLabel.characters.first,
                      style: TextStyle(fontWeight: FontWeight.w800, color: _providerColor(s.provider)),
                    ),
                  ),
                  title: Text(
                    '\u2066${s.number}\u2069',
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Pill(s.type.label, color: simTypeColor(s.type), icon: simTypeIcon(s.type)),
                          Pill(s.providerLabel, color: _providerColor(s.provider)),
                          if (s.package.isNotEmpty) Pill('الباقة: ${s.package}', color: AppColors.violet),
                          if (s.monthlyCost != null)
                            Pill('\u2066${_money(s.monthlyCost!)} ${s.currency}\u2069 شهرياً', color: AppColors.amber),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (s.owner.isNotEmpty) 'المالك: ${s.owner}',
                          Branches.label(s.branch),
                          if (s.iccid.isNotEmpty) 'ICCID: \u2066${s.iccid}\u2069',
                        ].join(' • '),
                        style: const TextStyle(fontSize: 11, color: AppColors.muted),
                      ),
                    ],
                  ),
                  trailing: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    children: [
                      Pill(s.status.label, color: s.status == SimStatus.active ? AppColors.emerald : AppColors.muted),
                      IconButton(
                        tooltip: tr(canToggle ? 'تبديل الحالة' : 'غير مسموح لصلاحيتك'),
                        icon: Icon(Icons.swap_horiz, color: canToggle ? AppColors.navy : AppColors.border),
                        onPressed: () => runAction(context, () => ref.read(simActionsProvider).toggle(s), success: 'تم تحديث حالة الشريحة'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  void _openForm(BuildContext context, [Sim? existing]) =>
      showAdaptiveForm(context, title: existing == null ? 'إضافة شريحة جديدة' : 'تعديل الشريحة', builder: (_) => _SimForm(existing));
}

String _money(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

Color simTypeColor(SimType t) => switch (t) {
  SimType.voice => AppColors.navy,
  SimType.data => AppColors.sky,
  SimType.gps => AppColors.rose,
  SimType.hybrid => AppColors.emerald,
};

IconData simTypeIcon(SimType t) => switch (t) {
  SimType.voice => Icons.phone_in_talk_outlined,
  SimType.data => Icons.wifi,
  SimType.gps => Icons.gps_fixed,
  SimType.hybrid => Icons.sim_card_outlined,
};

Color _providerColor(String p) {
  const palette = [AppColors.emerald, AppColors.sky, AppColors.amber, AppColors.navy];
  final i = OrgSettings.simProviders.keys.toList().indexOf(p);
  return palette[(i < 0 ? 0 : i) % palette.length];
}

class _SimForm extends ConsumerStatefulWidget {
  const _SimForm(this.existing);
  final Sim? existing;
  @override
  ConsumerState<_SimForm> createState() => _SimFormState();
}

class _SimFormState extends ConsumerState<_SimForm> {
  final _form = GlobalKey<FormState>();
  late String _provider = widget.existing?.provider ?? OrgSettings.simProviders.keys.first;
  late String _branch = widget.existing?.branch ?? Branches.first;
  late String? _employeeId = widget.existing?.employeeId;
  late SimType _type = widget.existing?.type ?? SimType.voice;
  late final _number = TextEditingController(text: widget.existing?.number);
  late final _iccid = TextEditingController(text: widget.existing?.iccid);
  late final _pkg = TextEditingController(text: widget.existing?.package);
  late final _owner = TextEditingController(text: widget.existing?.owner);
  late final _cost = TextEditingController(text: widget.existing?.monthlyCost == null ? '' : _money(widget.existing!.monthlyCost!));
  late final _currency = TextEditingController(text: widget.existing?.currency);

  @override
  Widget build(BuildContext context) {
    final employees = ref.watch(employeesProvider).value ?? const <Employee>[];
    const gap = SizedBox(height: 12);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('نوع الشريحة', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in SimType.values)
                ChoiceChip(
                  avatar: Icon(simTypeIcon(t), size: 16),
                  label: Text(t.label),
                  selected: _type == t,
                  onSelected: (_) => setState(() => _type = t),
                ),
            ],
          ),
          gap,
          Select<String>(
            label: 'شركة الاتصالات',
            width: null,
            value: OrgSettings.simProviders.containsKey(_provider) ? _provider : OrgSettings.simProviders.keys.first,
            items: OrgSettings.simProviders,
            onChanged: (v) => setState(() => _provider = v),
          ),
          gap,
          TextFormField(
            controller: _number,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: tr('رقم الشريحة *')),
            validator: (v) => (v ?? '').trim().isEmpty ? tr('مطلوب') : null,
          ),
          gap,
          TextFormField(
            controller: _iccid,
            decoration: InputDecoration(labelText: tr('ICCID')),
          ),
          gap,
          TextFormField(
            controller: _pkg,
            decoration: InputDecoration(
              labelText: tr('الباقة'),
              hintText: tr(switch (_type) {
                SimType.data => 'مثال: بيانات 50GB',
                SimType.gps => 'مثال: باقة تتبع 1GB',
                _ => 'مثال: 500 دقيقة + 5GB',
              }),
            ),
          ),
          gap,
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _cost,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('تكلفة الباقة الشهرية')),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 110,
                child: TextFormField(
                  controller: _currency,
                  decoration: InputDecoration(labelText: tr('العملة')),
                ),
              ),
            ],
          ),
          gap,
          Select<String?>(
            label: 'الموظف المستلم',
            width: null,
            value: _employeeId,
            items: {null: '— بدون (مخزن / جهة) —', for (final e in employees) e.id: e.name},
            onChanged: (v) => setState(() {
              _employeeId = v;
              final e = employees.where((x) => x.id == v).firstOrNull;
              if (e != null) {
                _owner.text = e.name;
                _branch = e.branch;
              }
            }),
          ),
          gap,
          TextFormField(
            controller: _owner,
            decoration: InputDecoration(labelText: tr('المالك / الجهة')),
          ),
          gap,
          Select<String>(
            label: 'الفرع',
            width: null,
            value: _branch,
            items: {for (final c in Branches.codes) c: Branches.label(c)},
            onChanged: (v) => setState(() => _branch = v),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              if (!_form.currentState!.validate()) return;
              final s = Sim(
                id: widget.existing?.id ?? newId(),
                type: _type,
                monthlyCost: double.tryParse(_cost.text.trim().replaceAll(',', '')),
                currency: _currency.text.trim(),
                status: widget.existing?.status ?? SimStatus.active,
                provider: _provider,
                number: _number.text.trim(),
                iccid: _iccid.text.trim(),
                package: _pkg.text.trim(),
                owner: _owner.text.trim(),
                employeeId: _employeeId,
                branch: _branch,
              );
              final ok = await runAction(context, () async {
                await ref.read(simActionsProvider).save(s);
                return true;
              }, success: widget.existing == null ? 'تمت إضافة الشريحة' : 'تم حفظ الشريحة');
              if (ok == true && context.mounted) Navigator.pop(context);
            },
            child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
          ),
        ],
      ),
    );
  }
}
