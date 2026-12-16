import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'domain.dart';

class TicketsPage extends ConsumerStatefulWidget {
  const TicketsPage({super.key});
  @override
  ConsumerState<TicketsPage> createState() => _TicketsPageState();
}

class _TicketsPageState extends ConsumerState<TicketsPage> {
  String _status = 'open';
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final all = ref.watch(ticketsProvider).value ?? const <Ticket>[];
    final list = all
        .where((t) =>
            inBranch(branch, t.branch) &&
            (_status == 'ALL' || (_status == 'open' ? t.isOpen : t.status.db == _status)) &&
            (_q.isEmpty || '${t.code} ${t.employeeName} ${t.description} ${t.category}'.contains(_q)))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final fmt = intl.DateFormat('yyyy/MM/dd HH:mm');

    return ListView(padding: const EdgeInsets.all(20), children: [
      PageHeader(
        title: 'بلاغات الدعم الفني',
        subtitle: 'استقبال البلاغات ومتابعتها حتى الحل',
        actions: [
          FilledButton.icon(
            onPressed: () => showAdaptiveForm(context, title: 'فتح بلاغ جديد', builder: (_) => const _TicketForm()),
            icon: const Icon(Icons.add_comment_outlined),
            label: const Text('بلاغ جديد'),
          ),
        ],
      ),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SearchField(hint: 'بحث بالرقم أو الموظف أو الوصف', onChanged: (v) => setState(() => _q = v)),
        Select<String>(
          value: _status,
          items: {'open': 'المفتوحة فقط', 'ALL': 'جميع البلاغات', for (final s in TicketStatus.values) s.db: s.label},
          onChanged: (v) => setState(() => _status = v),
        ),
      ]),
      const SizedBox(height: 16),
      if (list.isEmpty) const EmptyState('لا توجد بلاغات'),
      for (final t in list)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Text(t.code ?? '', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                  const SizedBox(width: 8),
                  Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: Pill(t.category, color: AppColors.sky))),
                  const SizedBox(width: 8),
                  Pill(t.status.label, color: t.status.color),
                ]),
                const SizedBox(height: 8),
                Text(t.description),
                const SizedBox(height: 6),
                Text('${t.employeeName} • ${t.branch} • ${t.device} • ${fmt.format(t.createdAt)}',
                    style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                if (t.isOpen)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(spacing: 8, children: [
                      if (t.status == TicketStatus.received)
                        OutlinedButton(
                          onPressed: () => runAction(context, () => ref.read(ticketActionsProvider).setStatus(t, TicketStatus.inProgress)),
                          child: const Text('بدء المعالجة'),
                        ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                        onPressed: () => runAction(context, () => ref.read(ticketActionsProvider).setStatus(t, TicketStatus.resolved),
                            success: 'تم إغلاق البلاغ ${t.code}'),
                        icon: const Icon(Icons.check),
                        label: const Text('تم الحل'),
                      ),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
    ]);
  }
}

class _TicketForm extends ConsumerStatefulWidget {
  const _TicketForm();
  @override
  ConsumerState<_TicketForm> createState() => _TicketFormState();
}

class _TicketFormState extends ConsumerState<_TicketForm> {
  String? _emp;
  String _cat = OrgSettings.ticketCategories.first;
  final _desc = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final employees = [...(ref.watch(employeesProvider).value ?? const <Employee>[])]..sort((a, b) => a.name.compareTo(b.name));
    _emp ??= employees.firstOrNull?.id;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_emp != null)
        Select<String>(
          label: 'الموظف',
          width: null,
          value: _emp!,
          items: {for (final e in employees) e.id: '${e.name} (${e.branch})'},
          onChanged: (v) => setState(() => _emp = v),
        ),
      const SizedBox(height: 12),
      Select<String>(
        label: 'التصنيف',
        width: null,
        value: _cat,
        items: {for (final c in OrgSettings.ticketCategories) c: c},
        onChanged: (v) => setState(() => _cat = v),
      ),
      const SizedBox(height: 12),
      TextField(controller: _desc, maxLines: 4, decoration: const InputDecoration(labelText: 'وصف المشكلة')),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _emp == null
            ? null
            : () async {
                final e = employees.firstWhere((x) => x.id == _emp);
                final t = await runAction(context, () => ref.read(ticketActionsProvider).open(e, _cat, _desc.text.trim()));
                if (t != null && context.mounted) {
                  Navigator.pop(context);
                  showToast(context, 'تم تسجيل البلاغ ${t.code}');
                }
              },
        child: const Padding(padding: EdgeInsets.all(10), child: Text('تسجيل البلاغ')),
      ),
    ]);
  }
}
