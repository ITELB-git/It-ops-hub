import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'application.dart';
import 'domain.dart';

class EmployeesPage extends ConsumerStatefulWidget {
  const EmployeesPage({super.key});
  @override
  ConsumerState<EmployeesPage> createState() => _EmployeesPageState();
}

class _EmployeesPageState extends ConsumerState<EmployeesPage> {
  String _q = '';
  String _lit = 'ALL';
  String _custody = 'ALL';

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final user = ref.watch(sessionProvider);
    final all = ref.watch(employeesProvider).value ?? const <Employee>[];
    final list = all
        .where((e) =>
            inBranch(branch, e.branch) &&
            (_lit == 'ALL' || e.literacy.db == _lit) &&
            (_custody == 'ALL' || (_custody == 'incomplete') != e.custodyComplete) &&
            (_q.isEmpty || e.matches(_q)))
        .toList()
      ..sort((a, b) => (a.code ?? a.name).compareTo(b.code ?? b.name));

    return ListView(padding: const EdgeInsets.all(20), children: [
      PageHeader(
        title: 'الموظفون والعهد (360°)',
        subtitle: 'ملف شامل لكل موظف: الأجهزة والشرائح والملحقات والحسابات ونماذج الاستلام وإخلاء الطرف',
        actions: [
          if (user?.can(Permission.editEmployees) ?? false)
            FilledButton.icon(
                onPressed: () => openEmployeeForm(context), icon: const Icon(Icons.person_add_alt), label: const Text('إضافة موظف')),
        ],
      ),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SearchField(hint: 'بحث بالاسم أو القسم أو الهاتف', onChanged: (v) => setState(() => _q = v)),
        Select<String>(
          value: _lit,
          items: {'ALL': 'جميع مستويات الثقافة التقنية', for (final l in Literacy.values) l.db: l.label},
          onChanged: (v) => setState(() => _lit = v),
        ),
        Select<String>(
          value: _custody,
          items: const {'ALL': 'كل حالات العهدة', 'complete': 'عهدة مكتملة', 'incomplete': 'عهدة ناقصة / مطالبات'},
          onChanged: (v) => setState(() => _custody = v),
        ),
      ]),
      const SizedBox(height: 16),
      if (list.isEmpty) const EmptyState('لا يوجد موظفون مطابقون'),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 1200 ? 3 : (c.maxWidth > 700 ? 2 : 1);
        final w = (c.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final e in list) SizedBox(width: w, child: _EmployeeCard(e)),
        ]);
      }),
    ]);
  }
}

class _EmployeeCard extends StatelessWidget {
  const _EmployeeCard(this.e);
  final Employee e;

  @override
  Widget build(BuildContext context) {
    final alert = e.custodyStatus.contains('🚨');
    final custodyColor = alert ? AppColors.rose : (e.custodyComplete ? AppColors.emerald : AppColors.amber);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.go('/employees/${e.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(
                backgroundColor: AppColors.navy,
                child: Text(e.name.characters.first, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.name, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                  Text('${e.department} — ${e.grade}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                ]),
              ),
              const Icon(Icons.chevron_left, color: AppColors.muted),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              Pill(e.branch, color: AppColors.amber),
              Pill('ثقافة تقنية: ${e.literacy.label}', color: e.literacy.color),
              if (e.onLeave) const Pill('إجازة مفتوحة', color: AppColors.muted),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              const Icon(Icons.laptop, size: 16, color: AppColors.muted),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(e.primaryDevice, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
            ]),
            const SizedBox(height: 8),
            Pill(e.custodyStatus.isEmpty ? (e.custodyComplete ? 'مكتملة' : 'ناقصة') : e.custodyStatus, color: custodyColor),
          ]),
        ),
      ),
    );
  }
}

void openEmployeeForm(BuildContext context, {Employee? existing}) => showAdaptiveForm(
      context,
      title: existing == null ? 'إضافة موظف جديد' : 'تعديل بيانات الموظف',
      builder: (_) => _EmployeeForm(existing: existing),
    );

class _EmployeeForm extends ConsumerStatefulWidget {
  const _EmployeeForm({this.existing});
  final Employee? existing;
  @override
  ConsumerState<_EmployeeForm> createState() => _EmployeeFormState();
}

class _EmployeeFormState extends ConsumerState<_EmployeeForm> {
  final _form = GlobalKey<FormState>();
  late final e = widget.existing;
  late String _branch = e?.branch ?? Branches.first;
  late Literacy _lit = e?.literacy ?? Literacy.good;
  late bool _onLeave = e?.onLeave ?? false;
  late final _c = {
    'name': TextEditingController(text: e?.name),
    'department': TextEditingController(text: e?.department),
    'grade': TextEditingController(text: e?.grade),
    'phone': TextEditingController(text: e?.phone),
    'email': TextEditingController(text: e?.email),
    'primary_device': TextEditingController(text: e?.primaryDevice),
    'os_type': TextEditingController(text: e?.osType ?? 'Windows 11 Pro'),
    'sim_info': TextEditingController(text: e?.simInfo),
    'phone_info': TextEditingController(text: e?.phoneInfo),
    'mifi_info': TextEditingController(text: e?.mifiInfo),
    'accounts': TextEditingController(text: e?.accounts ?? 'Email + Odoo'),
  };
  final _pass = TextEditingController();

  static const _labels = {
    'name': 'الاسم الكامل *',
    'department': 'القسم',
    'grade': 'الوظيفة / الدرجة',
    'phone': 'الهاتف (بالصيغة الدولية مثل 2499...)',
    'email': 'البريد الإلكتروني',
    'primary_device': 'الجهاز الرئيسي',
    'os_type': 'نظام التشغيل',
    'sim_info': 'الشريحة',
    'phone_info': 'الهاتف المسلَّم',
    'mifi_info': 'الواي فاي / ماي فاي',
    'accounts': 'الحسابات الرقمية',
  };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final j = {
      ...?e?.toJson(),
      for (final k in _c.keys) k: _c[k]!.text.trim(),
      'id': e?.id ?? newId(),
      'code': e?.code ?? 'EMP-${DateTime.now().millisecondsSinceEpoch % 10000}',
      'branch': _branch,
      'literacy': _lit.db,
      'on_leave': _onLeave,
      if (e == null) ...{'acc_charger': true, 'acc_bag': true, 'acc_cover': true, 'acc_box': true, 'custody_status': 'مكتملة'},
    };
    final ok = await runAction(context, () async {
      await ref.read(employeeActionsProvider).save(Employee.fromJson(j), osPassword: _pass.text);
      return true;
    }, success: 'تم حفظ بيانات الموظف');
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final k in _c.keys) ...[
          TextFormField(
            controller: _c[k],
            decoration: InputDecoration(labelText: _labels[k]),
            validator: k == 'name' ? (v) => (v ?? '').trim().isEmpty ? 'مطلوب' : null : null,
          ),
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
        Select<Literacy>(
          label: 'الثقافة التقنية',
          width: null,
          value: _lit,
          items: {for (final l in Literacy.values) l: l.label},
          onChanged: (v) => setState(() => _lit = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _onLeave,
          onChanged: (v) => setState(() => _onLeave = v),
          title: const Text('في إجازة مفتوحة'),
        ),
        TextFormField(
          controller: _pass,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'باسويرد دخول الجهاز (اختياري)',
            helperText: 'يُحفظ مشفراً ولا يظهر إلا لمدير تقنية المعلومات',
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: _save, child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ'))),
      ]),
    );
  }
}
