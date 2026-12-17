import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../devices/device_details.dart' show sinceLabel;
import '../devices/devices_page.dart' show confirmDelete;
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

final _d = intl.DateFormat('yyyy/MM/dd');

/// The employee's e-mail and system users (Odoo, SAP...): since when, status,
/// and the password for the manager and whoever recorded the account.
class EmployeeAccountsSection extends ConsumerStatefulWidget {
  const EmployeeAccountsSection({super.key, required this.employee, required this.section});
  final Employee employee;
  final Widget Function(String, IconData, List<Widget>, {Widget? action}) section;
  @override
  ConsumerState<EmployeeAccountsSection> createState() => _EmployeeAccountsSectionState();
}

class _EmployeeAccountsSectionState extends ConsumerState<EmployeeAccountsSection> {
  final _shown = <String, String?>{};

  @override
  Widget build(BuildContext context) {
    final e = widget.employee;
    final me = ref.watch(sessionProvider);
    final canEdit = me?.can(Permission.editEmployees) ?? false;
    final a = ref.read(employeeActionsProvider);
    final list = [...(ref.watch(accountsProvider).value ?? const <EmployeeAccount>[]).where((x) => x.employeeId == e.id)]
      ..sort((x, y) => x.isEmail == y.isEmail ? x.systemLabel.compareTo(y.systemLabel) : (x.isEmail ? -1 : 1));
    return widget.section(
      'البريد وحسابات الأنظمة (${list.length})',
      Icons.manage_accounts_outlined,
      [
        if (list.isEmpty) const Text('لا توجد حسابات مسجلة (البريد، Odoo، SAP...)', style: TextStyle(color: AppColors.muted)),
        for (final x in list)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(x.isEmail ? Icons.alternate_email_rounded : Icons.account_tree_outlined, size: 18, color: AppColors.sky),
                    const SizedBox(width: 6),
                    Text(x.systemLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(width: 8),
                    Pill(
                      x.statusLabel,
                      color: x.status == 'active' ? AppColors.emerald : (x.status == 'pending' ? AppColors.amber : AppColors.rose),
                    ),
                    const Spacer(),
                    if (canEdit)
                      IconButton(
                        tooltip: tr('تعديل'),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => openAccountForm(context, e, existing: x),
                      ),
                  ],
                ),
                SelectableText(
                  '\u2066${x.identifier}\u2069',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
                ),
                Text(
                  [
                    x.isEmail ? 'أُنشئ ${sinceLabel(x.since)}' : 'المستخدم ${sinceLabel(x.since)}',
                    if (x.revokedAt != null) 'أُلغي ${_d.format(x.revokedAt!)}',
                    if (x.notes.isNotEmpty) x.notes,
                  ].join(' • '),
                  style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                ),
                const SizedBox(height: 4),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    const Text('كلمة المرور:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    Text(
                      _shown.containsKey(x.id) ? '\u2066${_shown[x.id] ?? 'غير محفوظة'}\u2069' : '••••••••',
                      style: TextStyle(fontWeight: FontWeight.w800, color: _shown.containsKey(x.id) ? AppColors.rose : AppColors.muted),
                    ),
                    if (_shown[x.id] != null)
                      IconButton(
                        tooltip: tr('نسخ'),
                        icon: const Icon(Icons.copy, size: 16),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _shown[x.id]!));
                          showToast(context, 'تم النسخ');
                        },
                      ),
                    if (a.canRevealAccount(x))
                      TextButton(
                        onPressed: () async {
                          if (_shown.containsKey(x.id)) return setState(() => _shown.remove(x.id));
                          final v = await runAction(context, () async => (await a.revealAccountPassword(x)) ?? '');
                          if (v != null && mounted) setState(() => _shown[x.id] = v.isEmpty ? null : v);
                        },
                        child: Text(_shown.containsKey(x.id) ? 'إخفاء' : 'إظهار'),
                      )
                    else
                      const Text('🔒 للمدير ومن سجّل الحساب', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
                  ],
                ),
              ],
            ),
          ),
      ],
      action: canEdit
          ? TextButton.icon(
              onPressed: () => openAccountForm(context, e),
              icon: const Icon(Icons.add_circle_outline, size: 18),
              label: const Text('إضافة حساب'),
            )
          : null,
    );
  }
}

void openAccountForm(BuildContext context, Employee e, {EmployeeAccount? existing}) => showAdaptiveForm(
  context,
  title: existing == null ? 'حساب جديد لـ ${e.name}' : 'تعديل الحساب',
  builder: (_) => _AccountForm(employee: e, existing: existing),
);

class _AccountForm extends ConsumerStatefulWidget {
  const _AccountForm({required this.employee, this.existing});
  final Employee employee;
  final EmployeeAccount? existing;
  @override
  ConsumerState<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<_AccountForm> {
  late String _system = widget.existing?.system ?? EmployeeAccount.email;
  late String _status = widget.existing?.status ?? 'active';
  late final _id = TextEditingController(text: widget.existing?.identifier);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  final _pass = TextEditingController();
  late DateTime _since = widget.existing?.since ?? DateTime.now();
  bool _show = false;

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    final systems = {EmployeeAccount.email: 'البريد الإلكتروني', ...OrgData.options('business_system')};
    if (!systems.containsKey(_system)) systems[_system] = OrgData.label('business_system', _system);
    final x = widget.existing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Select<String>(label: 'الحساب في', width: null, value: _system, items: systems, onChanged: (v) => setState(() => _system = v)),
        gap,
        TextField(
          controller: _id,
          textDirection: TextDirection.ltr,
          keyboardType: _system == EmployeeAccount.email ? TextInputType.emailAddress : TextInputType.text,
          decoration: InputDecoration(labelText: tr(_system == EmployeeAccount.email ? 'عنوان البريد' : 'اسم المستخدم')),
        ),
        gap,
        TextField(
          controller: _pass,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: tr(x == null ? 'كلمة المرور' : 'كلمة مرور جديدة (اتركها فارغة للإبقاء على المحفوظة)'),
            helperText: tr('تُحفظ مشفّرة، وتظهر لمدير تقنية المعلومات ولمن سجّل الحساب فقط'),
            suffixIcon: IconButton(
              icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
        ),
        gap,
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined),
                label: Text('تاريخ الإنشاء: ${_d.format(_since)}'),
                onPressed: () async {
                  final v = await showDatePicker(
                    context: context,
                    initialDate: _since,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now(),
                  );
                  if (v != null) setState(() => _since = v);
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Select<String>(
                label: 'الحالة',
                width: null,
                value: _status,
                items: EmployeeAccount.statuses,
                onChanged: (v) => setState(() => _status = v),
              ),
            ),
          ],
        ),
        gap,
        TextField(
          controller: _notes,
          decoration: InputDecoration(labelText: tr('ملاحظات (الصلاحيات، الشركة في النظام...)')),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            if (x != null && (ref.read(sessionProvider)?.can(Permission.deleteRecords) ?? false))
              TextButton(
                onPressed: () async {
                  if (!await confirmDelete(context, x.identifier) || !context.mounted) return;
                  final ok = await runAction(context, () async {
                    await ref.read(employeeActionsProvider).deleteAccount(x);
                    return true;
                  }, success: 'تم حذف الحساب');
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
                child: const Text('حذف', style: TextStyle(color: AppColors.rose)),
              ),
            const Spacer(),
            FilledButton(
              onPressed: () async {
                final ok = await runAction(context, () async {
                  await ref
                      .read(employeeActionsProvider)
                      .saveAccount(
                        EmployeeAccount(
                          id: x?.id ?? newId(),
                          employeeId: widget.employee.id,
                          system: _system,
                          identifier: _id.text,
                          status: _status,
                          since: _since,
                          revokedAt: x?.revokedAt,
                          notes: _notes.text,
                          createdBy: x?.createdBy,
                        ),
                        password: _pass.text,
                      );
                  return true;
                }, success: 'تم حفظ الحساب');
                if (ok == true && context.mounted) Navigator.pop(context);
              },
              child: const Padding(padding: EdgeInsets.all(8), child: Text('حفظ')),
            ),
          ],
        ),
      ],
    );
  }
}
