import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/io/stored_files.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

final _fmt = intl.DateFormat('yyyy/MM/dd HH:mm');

/// Opens the "new ticket" form (also used by the dashboard).
void openTicketForm(BuildContext context, {Ticket? existing}) => showAdaptiveForm(
  context,
  title: existing == null ? 'فتح بلاغ جديد' : 'تعديل البلاغ ${existing.code}',
  builder: (_) => _TicketForm(existing: existing),
);

String _due(Ticket t) {
  if (!t.isOpen) return t.resolvedAt == null ? '-' : 'أُغلق ${_fmt.format(t.resolvedAt!)}';
  final d = t.dueAt.difference(DateTime.now());
  if (d.isNegative) {
    final h = -d.inHours;
    return h >= 24 ? 'متأخر ${h ~/ 24} يوم' : 'متأخر $h ساعة';
  }
  return d.inHours >= 24 ? 'متبقٍ ${d.inHours ~/ 24} يوم' : 'متبقٍ ${d.inHours} ساعة';
}

class TicketsPage extends ConsumerStatefulWidget {
  const TicketsPage({super.key});
  @override
  ConsumerState<TicketsPage> createState() => _TicketsPageState();
}

class _TicketsPageState extends ConsumerState<TicketsPage> {
  String _status = 'open';
  String _who = 'ALL';
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(branchFilterProvider);
    final me = ref.watch(sessionProvider);
    final techs = ref.watch(techniciansProvider);
    final names = {for (final t in techs) t.id: t.name};
    final all = (ref.watch(ticketsProvider).value ?? const <Ticket>[]).where((t) => inBranch(branch, t.branch)).toList();
    final list =
        all
            .where(
              (t) =>
                  (_status == 'ALL' || (_status == 'open' ? t.isOpen : (_status == 'overdue' ? t.isOverdue : t.status.db == _status))) &&
                  (_who == 'ALL' ||
                      (_who == 'mine' ? t.assignedTo == me?.id : (_who == 'none' ? t.assignedTo == null : t.assignedTo == _who))) &&
                  (_q.isEmpty || '${t.code} ${t.employeeName} ${t.description} ${t.categoryLabel}'.contains(_q)),
            )
            .toList()
          ..sort((a, b) {
            final o = (b.isOverdue ? 1 : 0).compareTo(a.isOverdue ? 1 : 0);
            return o != 0 ? o : b.createdAt.compareTo(a.createdAt);
          });
    final month = DateTime(DateTime.now().year, DateTime.now().month);

    final kpis = [
      KpiCard(
        label: 'مفتوحة',
        value: '${all.where((t) => t.isOpen).length}',
        icon: Icons.inbox_rounded,
        color: AppColors.sky,
        onTap: () => setState(() => _status = 'open'),
      ),
      KpiCard(
        label: 'متأخرة عن موعدها',
        value: '${all.where((t) => t.isOverdue).length}',
        icon: Icons.alarm_rounded,
        color: AppColors.rose,
        onTap: () => setState(() => _status = 'overdue'),
      ),
      KpiCard(
        label: 'بدون فني مسؤول',
        value: '${all.where((t) => t.isOpen && t.assignedTo == null).length}',
        icon: Icons.person_off_rounded,
        color: AppColors.amber,
        onTap: () => setState(() {
          _status = 'open';
          _who = 'none';
        }),
      ),
      KpiCard(
        label: 'حُلّت هذا الشهر',
        value: '${all.where((t) => !t.isOpen && (t.resolvedAt?.isAfter(month) ?? false)).length}',
        icon: Icons.task_alt_rounded,
        color: AppColors.emerald,
      ),
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'بلاغات الدعم الفني',
          subtitle: 'استقبال البلاغات وإسنادها للفنيين ومتابعتها حتى الحل ضمن الوقت المحدد',
          actions: [
            FilledButton.icon(
              onPressed: () => openTicketForm(context),
              icon: const Icon(Icons.add_comment_outlined),
              label: const Text('بلاغ جديد'),
            ),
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
            SearchField(hint: 'بحث بالرقم أو الموظف أو الوصف', onChanged: (v) => setState(() => _q = v)),
            Select<String>(
              value: _status,
              width: 190,
              items: {
                'open': 'المفتوحة',
                'overdue': 'المتأخرة',
                'ALL': 'جميع البلاغات',
                for (final s in TicketStatus.values) s.db: s.label,
              },
              onChanged: (v) => setState(() => _status = v),
            ),
            Select<String>(
              value: _who,
              width: 200,
              items: {'ALL': 'كل الفنيين', 'mine': 'المسندة إليّ', 'none': 'بدون فني', for (final t in techs) t.id: t.name},
              onChanged: (v) => setState(() => _who = v),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (list.isEmpty) const EmptyState('لا توجد بلاغات مطابقة'),
        if (list.isNotEmpty && isWide(context))
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < list.length; i++) ...[if (i > 0) const Divider(), _TicketRow(list[i], tech: names[list[i].assignedTo])],
              ],
            ),
          )
        else
          for (final t in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(child: _TicketRow(t, tech: names[t.assignedTo], compact: true)),
            ),
      ],
    );
  }
}

class _TicketRow extends ConsumerWidget {
  const _TicketRow(this.t, {this.tech, this.compact = false});
  final Ticket t;
  final String? tech;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overdue = t.isOverdue;
    final meta = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Pill(t.status.label, color: t.status.color),
        Pill(t.priority.label, color: t.priority.color, icon: Icons.flag_rounded),
        Pill(tech ?? 'بدون فني', color: tech == null ? AppColors.amber : AppColors.navy2, icon: Icons.engineering_rounded),
        Pill(_due(t), color: overdue ? AppColors.rose : AppColors.muted, icon: Icons.schedule_rounded),
      ],
    );
    return InkWell(
      onTap: () => showTicketDetails(context, t),
      child: Container(
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: overdue ? AppColors.rose : t.priority.color, width: 4)),
        ),
        padding: const EdgeInsets.all(14),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        t.code,
                        style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t.categoryLabel,
                          style: const TextStyle(color: AppColors.sky, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(t.description, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text('${t.employeeName} • ${_fmt.format(t.createdAt)}', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  const SizedBox(height: 8),
                  meta,
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(
                      t.code,
                      style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${t.categoryLabel} • ${t.employeeName}${t.device.isEmpty || t.device == '-' ? '' : ' • ${t.device}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(flex: 5, child: meta),
                  Text(_fmt.format(t.createdAt), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  const Icon(Icons.chevron_right, color: AppColors.muted),
                ],
              ),
      ),
    );
  }
}

/// Ticket details: assign, change status (with resolution notes) and edit.
Future<void> showTicketDetails(BuildContext context, Ticket t) => showAdaptiveForm(
  context,
  title: 'البلاغ ${t.code}',
  builder: (_) => _TicketDetails(id: t.id),
);

class _TicketDetails extends ConsumerStatefulWidget {
  const _TicketDetails({required this.id});
  final String id;
  @override
  ConsumerState<_TicketDetails> createState() => _TicketDetailsState();
}

class _TicketDetailsState extends ConsumerState<_TicketDetails> {
  final _notes = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final t = (ref.watch(ticketsProvider).value ?? const <Ticket>[]).where((x) => x.id == widget.id).firstOrNull;
    if (t == null) return const EmptyState('البلاغ غير موجود');
    final techs = ref.watch(techniciansProvider);
    final actions = ref.read(ticketActionsProvider);
    if (_notes.text.isEmpty && t.resolutionNotes.isNotEmpty) _notes.text = t.resolutionNotes;

    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Pill(t.status.label, color: t.status.color),
            Pill('الأولوية: ${t.priority.label}', color: t.priority.color),
            Pill(_due(t), color: t.isOverdue ? AppColors.rose : AppColors.muted, icon: Icons.schedule_rounded),
          ],
        ),
        const SizedBox(height: 12),
        if (t.title.isNotEmpty && t.title != t.description)
          Text(
            t.title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
        Text(t.description, style: const TextStyle(fontSize: 14)),
        if (t.photoKey != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.image_outlined),
              label: const Text('الصورة المرفقة من الموظف'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(
                  child: Consumer(
                    builder: (context, ref, _) => ref
                        .watch(storedFileProvider(t.photoKey!))
                        .when(
                          data: (b) => b == null
                              ? const Padding(padding: EdgeInsets.all(24), child: Text('الصورة غير متاحة الآن'))
                              : InteractiveViewer(child: Image.memory(b)),
                          loading: () => const Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()),
                          error: (e, _) => Padding(padding: const EdgeInsets.all(24), child: Text('$e')),
                        ),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (t.rating != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('تقييم الموظف: ', style: TextStyle(fontSize: 12.5, color: AppColors.muted)),
              for (var i = 0; i < 5; i++)
                Icon(i < t.rating! ? Icons.star_rounded : Icons.star_border_rounded, size: 18, color: AppColors.amber),
              if (t.ratingComment.isNotEmpty) Expanded(child: Text('  ${t.ratingComment}', style: const TextStyle(fontSize: 12.5))),
            ],
          ),
        ],
        const SizedBox(height: 12),
        kv('الموظف', t.employeeName),
        kv('التصنيف', t.categoryLabel),
        kv('الجهاز', t.device),
        kv('الفرع', t.branch),
        kv('المصدر', switch (t.source) {
          'whatsapp_bot' => 'واتساب',
          'staff_app' => 'برنامج الموظفين',
          _ => 'برنامج القسم',
        }),
        kv('تاريخ الفتح', _fmt.format(t.createdAt)),
        kv('موعد الحل', _fmt.format(t.dueAt)),
        const Divider(height: 24),
        Select<String>(
          label: 'الفني المسؤول',
          width: null,
          value: t.assignedTo ?? '',
          items: {'': 'بدون فني', for (final x in techs) x.id: x.name},
          onChanged: (v) => runAction(context, () => actions.assign(t, v.isEmpty ? null : v), success: 'تم إسناد البلاغ'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('ملاحظات الحل')),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (t.isOpen) ...[
              if (t.status != TicketStatus.inProgress)
                OutlinedButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('قيد المعالجة'),
                  onPressed: () => runAction(context, () => actions.setStatus(t, TicketStatus.inProgress)),
                ),
              if (t.status != TicketStatus.waitingUser)
                OutlinedButton.icon(
                  icon: const Icon(Icons.hourglass_top_rounded),
                  label: const Text('بانتظار الموظف'),
                  onPressed: () => runAction(context, () => actions.setStatus(t, TicketStatus.waitingUser)),
                ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                icon: const Icon(Icons.check_rounded),
                label: const Text('تم الحل'),
                onPressed: () async {
                  await runAction(
                    context,
                    () => actions.setStatus(t, TicketStatus.resolved, notes: _notes.text),
                    success: 'تم إغلاق البلاغ ${t.code}',
                  );
                  if (context.mounted) Navigator.pop(context);
                },
              ),
              TextButton(
                onPressed: () => runAction(context, () => actions.setStatus(t, TicketStatus.cancelled, notes: _notes.text)),
                child: const Text('إلغاء البلاغ', style: TextStyle(color: AppColors.rose)),
              ),
              TextButton.icon(
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('تعديل التفاصيل'),
                onPressed: () {
                  Navigator.pop(context);
                  openTicketForm(context, existing: t);
                },
              ),
            ] else
              OutlinedButton.icon(
                icon: const Icon(Icons.replay_rounded),
                label: const Text('إعادة فتح'),
                onPressed: () => runAction(context, () => actions.setStatus(t, TicketStatus.inProgress)),
              ),
          ],
        ),
      ],
    );
  }
}

class _TicketForm extends ConsumerStatefulWidget {
  const _TicketForm({this.existing});
  final Ticket? existing;
  @override
  ConsumerState<_TicketForm> createState() => _TicketFormState();
}

class _TicketFormState extends ConsumerState<_TicketForm> {
  late String? _emp = widget.existing?.employeeId;
  late String _cat = widget.existing?.category ?? OrgSettings.ticketCategories.keys.first;
  late TicketPriority _prio = widget.existing?.priority ?? TicketPriority.medium;
  late String _asset = widget.existing?.assetId ?? '';
  String _tech = '';
  late final _desc = TextEditingController(text: widget.existing?.description ?? '');

  @override
  Widget build(BuildContext context) {
    final employees = [...(ref.watch(employeesProvider).value ?? const <Employee>[])]..sort((a, b) => a.name.compareTo(b.name));
    final devices = (ref.watch(devicesProvider).value ?? const <Device>[]).where((d) => d.assignedEmployeeId == _emp).toList();
    final techs = ref.watch(techniciansProvider);
    _emp ??= employees.firstOrNull?.id;
    if (_asset.isNotEmpty && !devices.any((d) => d.id == _asset)) _asset = '';
    if (!OrgSettings.ticketCategories.containsKey(_cat)) _cat = OrgSettings.ticketCategories.keys.first;
    final editing = widget.existing != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (employees.isEmpty) const Text('أضف موظفاً أولاً من شاشة الموظفين', style: TextStyle(color: AppColors.rose)),
        if (_emp != null)
          Select<String>(
            label: 'الموظف صاحب البلاغ',
            width: null,
            value: _emp!,
            items: {for (final e in employees) e.id: '${e.name} (${e.branch})'},
            onChanged: (v) => setState(() => _emp = v),
          ),
        const SizedBox(height: 12),
        Select<String>(
          label: 'الجهاز (من عهدة الموظف)',
          width: null,
          value: _asset,
          items: {'': 'بدون جهاز محدد', for (final d in devices) d.id: d.label},
          onChanged: (v) => setState(() => _asset = v),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Select<String>(
                label: 'التصنيف',
                width: null,
                value: _cat,
                items: OrgSettings.ticketCategories,
                onChanged: (v) => setState(() => _cat = v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Select<TicketPriority>(
                label: 'الأولوية',
                width: null,
                value: _prio,
                items: {for (final p in TicketPriority.values) p: p.label},
                onChanged: (v) => setState(() => _prio = v),
              ),
            ),
          ],
        ),
        if (!editing) ...[
          const SizedBox(height: 12),
          Select<String>(
            label: 'إسناد إلى فني',
            width: null,
            value: _tech,
            items: {'': 'لاحقاً', for (final t in techs) t.id: t.name},
            onChanged: (v) => setState(() => _tech = v),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _desc,
          maxLines: 4,
          decoration: InputDecoration(labelText: tr('وصف المشكلة')),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _emp == null
              ? null
              : () async {
                  final e = employees.firstWhere((x) => x.id == _emp);
                  final actions = ref.read(ticketActionsProvider);
                  if (editing) {
                    await runAction(
                      context,
                      () => actions.edit(
                        widget.existing!,
                        category: _cat,
                        description: _desc.text.trim(),
                        priority: _prio,
                        assetId: _asset.isEmpty ? null : _asset,
                        employeeId: e.id,
                      ),
                      success: 'تم حفظ التعديل',
                    );
                    if (context.mounted) Navigator.pop(context);
                    return;
                  }
                  final t = await runAction(
                    context,
                    () => actions.open(
                      e,
                      _cat,
                      _desc.text.trim(),
                      priority: _prio,
                      assetId: _asset.isEmpty ? null : _asset,
                      assignedTo: _tech.isEmpty ? null : _tech,
                    ),
                  );
                  if (t != null && context.mounted) {
                    Navigator.pop(context);
                    showToast(context, 'تم تسجيل البلاغ ${t.code}');
                  }
                },
          child: Padding(padding: const EdgeInsets.all(10), child: Text(editing ? 'حفظ التعديل' : 'تسجيل البلاغ')),
        ),
      ],
    );
  }
}
