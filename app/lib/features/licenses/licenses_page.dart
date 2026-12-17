import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

class LicensesPage extends ConsumerWidget {
  const LicensesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider);
    final canManage = user?.can(Permission.manageLicenses) ?? false;
    final list = [...(ref.watch(licensesProvider).value ?? const <License>[])]..sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
    final fmt = intl.DateFormat('yyyy/MM/dd');

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'التراخيص والتجديدات',
          subtitle: 'تراخيص وزارة الاتصالات والاشتراكات والفحوص الدورية مع عدادات الانتهاء',
          actions: [
            FilledButton.icon(
              onPressed: () => canManage
                  ? showAdaptiveForm(context, title: 'إضافة ترخيص', builder: (_) => const _LicenseForm())
                  : showToast(context, '⛔ إضافة التراخيص متاحة لـ IT Manager فقط', error: true),
              icon: const Icon(Icons.add),
              label: const Text('إضافة ترخيص'),
            ),
          ],
        ),
        KpiRow([
          KpiCard(label: 'كل التراخيص', value: '${list.length}', icon: Icons.workspace_premium_outlined, color: AppColors.navy),
          KpiCard(
            label: 'سارية',
            value: '${list.where((l) => !l.isExpired && !l.isUrgent).length}',
            icon: Icons.verified_outlined,
            color: AppColors.emerald,
          ),
          KpiCard(
            label: 'تقترب من الانتهاء',
            value: '${list.where((l) => l.isUrgent && !l.isExpired).length}',
            icon: Icons.timer_outlined,
            color: AppColors.amber,
          ),
          KpiCard(label: 'منتهية', value: '${list.where((l) => l.isExpired).length}', icon: Icons.event_busy, color: AppColors.rose),
        ]),
        if (list.isEmpty) const EmptyState('لا توجد تراخيص'),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 900 ? 2 : 1;
            final w = (c.maxWidth - 12 * (cols - 1)) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final l in list)
                  SizedBox(
                    width: w,
                    child: Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: l.isUrgent ? AppColors.rose.withValues(alpha: 0.5) : AppColors.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (l.organization.isNotEmpty) Pill(l.organization, color: AppColors.muted),
                                      const SizedBox(height: 6),
                                      Text(
                                        l.title,
                                        style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                                      ),
                                    ],
                                  ),
                                ),
                                Pill(
                                  l.isExpired ? 'منتهي منذ ${-l.daysLeft} يوم' : 'متبقي ${l.daysLeft} يوم',
                                  color: l.isUrgent ? AppColors.rose : AppColors.emerald,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: l.remainingRatio.clamp(0.04, 1.0),
                                minHeight: 10,
                                color: l.isUrgent ? AppColors.rose : AppColors.emerald,
                                backgroundColor: AppColors.border,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'من ${fmt.format(l.startsOn)} إلى ${fmt.format(l.expiresOn)}',
                              style: const TextStyle(fontSize: 11, color: AppColors.muted),
                            ),
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: Wrap(
                                spacing: 4,
                                children: [
                                  if (canManage)
                                    IconButton(
                                      tooltip: tr('حذف'),
                                      icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                                      onPressed: () =>
                                          runAction(context, () => ref.read(licenseActionsProvider).delete(l), success: 'تم الحذف'),
                                    ),
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(backgroundColor: canManage ? AppColors.navy : AppColors.border),
                                    onPressed: () => runAction(
                                      context,
                                      () => ref.read(licenseActionsProvider).renew(l),
                                      success: 'تم تجديد "${l.title}" لمدة 365 يوماً',
                                    ),
                                    icon: const Icon(Icons.autorenew),
                                    label: const Text('تجديد لمدة سنة'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _LicenseForm extends ConsumerStatefulWidget {
  const _LicenseForm();
  @override
  ConsumerState<_LicenseForm> createState() => _LicenseFormState();
}

class _LicenseFormState extends ConsumerState<_LicenseForm> {
  final _title = TextEditingController();
  final _org = TextEditingController();
  String _cat = 'software';
  DateTime _expires = DateTime.now().add(const Duration(days: 365));

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('اسم الترخيص / الاشتراك *')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _org,
          decoration: InputDecoration(labelText: tr('الجهة / المورد')),
        ),
        const SizedBox(height: 12),
        Select<String>(
          label: 'النوع',
          width: null,
          value: _cat,
          items: OrgData.options('license_category'),
          onChanged: (v) => setState(() => _cat = v),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () async {
            final d = await showDatePicker(
              context: context,
              initialDate: _expires,
              firstDate: DateTime.now().subtract(const Duration(days: 365)),
              lastDate: DateTime.now().add(const Duration(days: 3650)),
            );
            if (d != null) setState(() => _expires = d);
          },
          icon: const Icon(Icons.event),
          label: Text('تاريخ الانتهاء: ${intl.DateFormat('yyyy/MM/dd').format(_expires)}'),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () async {
            if (_title.text.trim().isEmpty) return;
            final now = DateTime.now();
            final l = License(
              id: newId(),
              title: _title.text.trim(),
              organization: _org.text.trim(),
              category: _cat,
              startsOn: DateTime(now.year, now.month, now.day),
              expiresOn: DateTime(_expires.year, _expires.month, _expires.day),
            );
            final ok = await runAction(context, () async {
              await ref.read(licenseActionsProvider).save(l);
              return true;
            }, success: 'تمت إضافة الترخيص');
            if (ok == true && context.mounted) Navigator.pop(context);
          },
          child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
        ),
      ],
    );
  }
}
