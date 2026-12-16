import 'package:flutter/material.dart';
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
import 'domain.dart';

class SimsPage extends ConsumerStatefulWidget {
  const SimsPage({super.key});
  @override
  ConsumerState<SimsPage> createState() => _SimsPageState();
}

class _SimsPageState extends ConsumerState<SimsPage> {
  String _q = '';
  String _prov = 'ALL';
  String _status = 'ALL';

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
          subtitle: 'شرائح الاتصال والبيانات: الأرقام والباقات والمالك والحالة',
          actions: [
            if (user?.can(Permission.editAssets) ?? false)
              FilledButton.icon(onPressed: () => _openForm(context), icon: const Icon(Icons.add), label: const Text('إضافة شريحة')),
          ],
        ),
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
          ],
        ),
        const SizedBox(height: 16),
        if (list.isEmpty) const EmptyState('لا توجد شرائح مطابقة'),
        for (final s in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                leading: CircleAvatar(
                  backgroundColor: _providerColor(s.provider).withValues(alpha: 0.15),
                  child: Text(
                    s.providerLabel.characters.first,
                    style: TextStyle(fontWeight: FontWeight.w800, color: _providerColor(s.provider)),
                  ),
                ),
                title: Text(
                  s.number,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.start,
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${s.providerLabel} • ${s.package}', style: const TextStyle(fontSize: 12)),
                    Text(
                      'المالك: ${s.owner} • ${s.branch} • ICCID: ${s.iccid}',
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
                      tooltip: canToggle ? 'تبديل الحالة' : 'غير مسموح لصلاحيتك',
                      icon: Icon(Icons.swap_horiz, color: canToggle ? AppColors.navy : AppColors.border),
                      onPressed: () => runAction(context, () => ref.read(simActionsProvider).toggle(s), success: 'تم تحديث حالة الشريحة'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _openForm(BuildContext context) => showAdaptiveForm(context, title: 'إضافة شريحة جديدة', builder: (_) => const _SimForm());
}

Color _providerColor(String p) {
  const palette = [AppColors.emerald, AppColors.sky, AppColors.amber, AppColors.navy];
  final i = OrgSettings.simProviders.keys.toList().indexOf(p);
  return palette[(i < 0 ? 0 : i) % palette.length];
}

class _SimForm extends ConsumerStatefulWidget {
  const _SimForm();
  @override
  ConsumerState<_SimForm> createState() => _SimFormState();
}

class _SimFormState extends ConsumerState<_SimForm> {
  final _form = GlobalKey<FormState>();
  String _provider = OrgSettings.simProviders.keys.first;
  String _branch = Branches.first;
  String? _employeeId;
  final _number = TextEditingController();
  final _iccid = TextEditingController();
  final _pkg = TextEditingController();
  final _owner = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final employees = ref.watch(employeesProvider).value ?? const <Employee>[];
    const gap = SizedBox(height: 12);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Select<String>(
            label: 'الشبكة',
            width: null,
            value: _provider,
            items: OrgSettings.simProviders,
            onChanged: (v) => setState(() => _provider = v),
          ),
          gap,
          TextFormField(
            controller: _number,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'رقم الشريحة *'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null,
          ),
          gap,
          TextFormField(
            controller: _iccid,
            decoration: const InputDecoration(labelText: 'ICCID'),
          ),
          gap,
          TextFormField(
            controller: _pkg,
            decoration: const InputDecoration(labelText: 'الباقة'),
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
            decoration: const InputDecoration(labelText: 'المالك / الجهة'),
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
                id: newId(),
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
              }, success: 'تمت إضافة الشريحة');
              if (ok == true && context.mounted) Navigator.pop(context);
            },
            child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
          ),
        ],
      ),
    );
  }
}
