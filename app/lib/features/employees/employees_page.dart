import 'badge_label.dart';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'application.dart';
import 'custody.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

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
    final custody = ref.watch(custodyMapProvider);
    final list =
        all
            .where(
              (e) =>
                  inBranch(branch, e.branch) &&
                  (_lit == 'ALL' || e.literacy.db == _lit) &&
                  (_custody == 'ALL' || (_custody == 'incomplete') != (custody[e.id] ?? Custody.empty).complete) &&
                  (_q.isEmpty || e.matches(_q)),
            )
            .toList()
          ..sort((a, b) => (a.code ?? a.name).compareTo(b.code ?? b.name));

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'الموظفون والعهد (360°)',
          subtitle: 'ملف شامل لكل موظف: الأجهزة والشرائح والملحقات والحسابات ونماذج الاستلام وإخلاء الطرف',
          actions: [
            OutlinedButton.icon(
              onPressed: () => showScanEmployee(context),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('قراءة باركود'),
            ),
            if (user?.can(Permission.editEmployees) ?? false)
              FilledButton.icon(
                onPressed: () => openEmployeeForm(context),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('إضافة موظف'),
              ),
          ],
        ),
        KpiRow([
          KpiCard(
            label: 'الموظفون',
            value: '${all.length}',
            icon: Icons.groups_2_outlined,
            color: AppColors.navy,
            onTap: () => setState(() => _custody = 'ALL'),
          ),
          KpiCard(
            label: 'لديهم عهدة',
            value: '${all.where((e) => !(custody[e.id] ?? Custody.empty).isEmpty).length}',
            icon: Icons.devices_other,
            color: AppColors.sky,
          ),
          KpiCard(
            label: 'عهدة ناقصة',
            value: '${all.where((e) => !(custody[e.id] ?? Custody.empty).complete).length}',
            icon: Icons.report_gmailerrorred,
            color: AppColors.amber,
            onTap: () => setState(() => _custody = 'incomplete'),
          ),
          KpiCard(
            label: 'ثقافة تقنية ضعيفة',
            value: '${all.where((e) => e.literacy == Literacy.weak).length}',
            icon: Icons.school_outlined,
            color: AppColors.rose,
            onTap: () => setState(() => _lit = Literacy.weak.db),
          ),
        ]),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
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
          ],
        ),
        const SizedBox(height: 16),
        if (list.isEmpty) const EmptyState('لا يوجد موظفون مطابقون'),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 1200 ? 3 : (c.maxWidth > 700 ? 2 : 1);
            final w = (c.maxWidth - 12 * (cols - 1)) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final e in list) SizedBox(width: w, child: _EmployeeCard(e, custody[e.id] ?? Custody.empty))],
            );
          },
        ),
      ],
    );
  }
}

class _EmployeeCard extends StatelessWidget {
  const _EmployeeCard(this.e, this.c);
  final Employee e;
  final Custody c;

  @override
  Widget build(BuildContext context) {
    final custodyColor = c.isEmpty ? AppColors.muted : (c.complete ? AppColors.emerald : AppColors.amber);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.go('/employees/${e.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.navy,
                    child: Text(
                      e.name.isEmpty ? '?' : e.name.characters.first,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.name,
                          style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                        ),
                        Text(
                          [e.department, e.grade].where((x) => x.isNotEmpty).join(' — '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: AppColors.muted),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Pill(e.branch, color: AppColors.amber),
                  Pill('ثقافة تقنية: ${e.literacy.label}', color: e.literacy.color),
                  if (e.status != EmploymentStatus.active) Pill(e.status.label, color: AppColors.muted),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.laptop, size: 16, color: AppColors.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      c.primary?.label ?? (c.devices.isEmpty ? 'لا توجد أجهزة بعهدته' : c.describe(c.devices)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Pill('العهدة: ${c.statusText}', color: custodyColor),
            ],
          ),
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
  late EmploymentStatus _status = e?.status ?? EmploymentStatus.active;
  late String _company = e?.company ?? '';
  late final _c = {
    'name': TextEditingController(text: e?.name),
    'code': TextEditingController(text: e?.code),
    'department': TextEditingController(text: e?.department),
    'grade': TextEditingController(text: e?.grade),
    'phone': TextEditingController(text: e?.phone),
    'work_phone': TextEditingController(text: e?.workPhone),
    'personal_phone': TextEditingController(text: e?.personalPhone),
    'whatsapp': TextEditingController(text: e?.whatsapp),
    'email': TextEditingController(text: e?.email),
    'notes': TextEditingController(text: e?.notes),
  };
  final _pass = TextEditingController();

  static const _labels = {
    'name': 'الاسم الكامل *',
    'code': 'الرقم الوظيفي',
    'department': 'القسم',
    'grade': 'الوظيفة',
    'phone': 'الهاتف الأساسي للتواصل',
    'work_phone': 'هاتف العمل (الرقم الذي أعطته الشركة)',
    'personal_phone': 'الهاتف الشخصي',
    'whatsapp': 'رقم الواتساب بالصيغة الدولية (مثل +2499...)',
    'email': 'البريد الإلكتروني للعمل',
    'notes': 'ملاحظات',
  };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    String t(String k) => _c[k]!.text.trim();
    final emp = Employee(
      id: e?.id ?? newId(),
      code: t('code').isEmpty ? null : t('code'),
      name: t('name'),
      department: t('department'),
      grade: t('grade'),
      branch: _branch,
      phone: t('phone'),
      whatsapp: t('whatsapp'),
      email: t('email'),
      literacy: _lit,
      status: _status,
      notes: t('notes'),
      company: _company,
      workPhone: t('work_phone'),
      personalPhone: t('personal_phone'),
    );
    final ok = await runAction(context, () async {
      await ref.read(employeeActionsProvider).save(emp, osPassword: _pass.text);
      return true;
    }, success: 'تم حفظ بيانات الموظف');
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final k in _c.keys) ...[
            TextFormField(
              controller: _c[k],
              decoration: InputDecoration(labelText: trn(_labels[k])),
              minLines: k == 'notes' ? 2 : 1,
              maxLines: k == 'notes' ? 4 : 1,
              textDirection: const {'phone', 'work_phone', 'personal_phone', 'whatsapp', 'email'}.contains(k) ? TextDirection.ltr : null,
              validator: switch (k) {
                'name' => (v) => (v ?? '').trim().isEmpty ? tr('مطلوب') : null,
                'whatsapp' => (
                  v,
                ) => (v ?? '').trim().isEmpty || Employee.e164(v!) != null ? null : tr('رقم غير صحيح، اكتبه بالصيغة الدولية'),
                'email' => (
                  v,
                ) => (v ?? '').trim().isEmpty || RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v!.trim()) ? null : tr('بريد غير صحيح'),
                _ => null,
              },
            ),
            gap,
          ],
          if (OrgData.options('company').isNotEmpty || _company.isNotEmpty) ...[
            Select<String>(
              label: 'الشركة (ضمن المجموعة)',
              width: null,
              value: _company,
              items: {
                '': '—',
                ...OrgData.options('company'),
                if (_company.isNotEmpty && !OrgData.options('company').containsKey(_company)) _company: OrgData.label('company', _company),
              },
              onChanged: (v) => setState(() => _company = v),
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
          gap,
          Select<EmploymentStatus>(
            label: 'الحالة الوظيفية',
            width: null,
            value: _status,
            items: {for (final s in EmploymentStatus.values) s: s.label},
            onChanged: (v) => setState(() => _status = v),
          ),
          gap,
          TextFormField(
            controller: _pass,
            obscureText: true,
            decoration: InputDecoration(
              labelText: tr('باسويرد دخول الجهاز (اختياري)'),
              helperText: tr('يُحفظ مشفراً ولا يظهر إلا لمدير تقنية المعلومات'),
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
