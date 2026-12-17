import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

final _fmt = intl.DateFormat('yyyy/MM/dd');
String _d(DateTime? d) => d == null ? '-' : _fmt.format(d);

/// Department names known to the app (departments table and employees).
List<String> departmentNames(WidgetRef ref) {
  final names = <String>{
    for (final r in OrgData.store.all('departments'))
      if (r['deleted_at'] == null && '${r['name_ar'] ?? ''}'.isNotEmpty) '${r['name_ar']}',
    for (final e in ref.read(employeesProvider).value ?? const <Employee>[])
      if (e.department.isNotEmpty) e.department,
  };
  return names.toList()..sort();
}

/// The IT department's strategy: plans per branch / department / the whole
/// company, monitored automatically from what happens in the app, and the
/// employees' technical training. For the IT manager (strategy.read).
class StrategyPage extends ConsumerStatefulWidget {
  const StrategyPage({super.key});
  @override
  ConsumerState<StrategyPage> createState() => _StrategyPageState();
}

class _StrategyPageState extends ConsumerState<StrategyPage> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(strategyActionsProvider).syncAutoProgress();
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider);
    if (!(user?.canCode('strategy.read') ?? false)) {
      return const EmptyState('⛔ صفحة الاستراتيجية متاحة لمدير تقنية المعلومات فقط');
    }
    final canWrite = user!.canCode('strategy.write');
    final data = ref.watch(strategyDataProvider);
    final open = data.goals.where((g) => g.isOpen && g.horizon == GoalHorizon.plan).toList();
    final behind = open.where((g) => data.progress(g).behind).length;
    final needing = data.needingTraining();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'استراتيجية القسم',
          subtitle: 'الخطط ومواعيدها والخطط المستقبلية، يرصد البرنامج تقدمها من الشراء والترقية والتحويل والتدريب',
          actions: [
            if (canWrite && _tab == 0)
              FilledButton.icon(
                onPressed: () => openStrategyForm(context),
                icon: const Icon(Icons.add),
                label: const Text('استراتيجية جديدة'),
              ),
            if (canWrite && _tab == 1)
              FilledButton.icon(onPressed: () => openLessonForm(context), icon: const Icon(Icons.add), label: const Text('درس جديد')),
          ],
        ),
        KpiRow([
          KpiCard(
            label: 'استراتيجيات قيد التنفيذ',
            value: '${data.strategies.where((s) => s.status == StrategyStatus.active).length}',
            icon: Icons.flag_rounded,
            color: AppColors.navy,
          ),
          KpiCard(label: 'خطط جارية', value: '${open.length}', icon: Icons.timeline_rounded, color: AppColors.sky),
          KpiCard(
            label: 'خطط متأخرة',
            value: '$behind',
            icon: Icons.warning_amber_rounded,
            color: behind > 0 ? AppColors.rose : AppColors.emerald,
          ),
          KpiCard(
            label: 'موظفون يحتاجون تدريباً',
            value: '${needing.length}',
            sub: 'حسب الثقافة التقنية',
            icon: Icons.school_rounded,
            color: AppColors.amber,
            onTap: () => setState(() => _tab = 1),
          ),
        ]),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, icon: Icon(Icons.flag_outlined), label: Text('الاستراتيجيات والخطط')),
              ButtonSegment(value: 1, icon: Icon(Icons.school_outlined), label: Text('تدريب الموظفين')),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
        ),
        const SizedBox(height: 16),
        if (_tab == 0) ...[
          if (data.strategies.isEmpty) const EmptyState('لا توجد استراتيجية بعد. ابدأ بإضافة استراتيجية ثم خططها'),
          for (final st in [...data.strategies]..sort((a, b) => a.status.index.compareTo(b.status.index)))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _StrategyCard(strategy: st, data: data, canWrite: canWrite),
            ),
        ] else
          _TrainingTab(data: data, canWrite: canWrite),
      ],
    );
  }
}

class _StrategyCard extends ConsumerWidget {
  const _StrategyCard({required this.strategy, required this.data, required this.canWrite});
  final Strategy strategy;
  final StrategyData data;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = strategy;
    final goals = data.goalsOf(st);
    final plans = goals.where((g) => g.horizon == GoalHorizon.plan).toList();
    final future = goals.where((g) => g.horizon == GoalHorizon.future).toList();
    final ratios = [for (final g in plans) data.progress(g).ratio].whereType<double>().toList();
    final overall = ratios.isEmpty ? null : ratios.reduce((a, b) => a + b) / ratios.length;
    return Panel(
      title: st.title,
      icon: st.scope.icon,
      trailing: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Pill(st.status.label, color: st.status.color),
          if (canWrite) ...[
            IconButton(
              tooltip: tr('تعديل'),
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: () => openStrategyForm(context, existing: st),
            ),
            IconButton(
              tooltip: tr('حذف'),
              icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.rose),
              onPressed: () => runAction(context, () => ref.read(strategyActionsProvider).deleteStrategy(st), success: 'تم الحذف'),
            ),
          ],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Pill(st.scopeLabel, color: AppColors.violet, icon: st.scope.icon),
              if (st.start != null || st.end != null) Pill('من ${_d(st.start)} إلى ${_d(st.end)}', color: AppColors.muted),
              if (overall != null) Pill('الإنجاز العام ${(overall * 100).round()}%', color: AppColors.emerald),
            ],
          ),
          if (st.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(st.description, style: const TextStyle(color: AppColors.muted, height: 1.6)),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'الخطط',
                  style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
              ),
              if (canWrite)
                TextButton.icon(
                  onPressed: () => openGoalForm(context, st),
                  icon: const Icon(Icons.add_circle_outline),
                  label: const Text('إضافة خطة'),
                ),
            ],
          ),
          if (plans.isEmpty) const Text('لا توجد خطط بعد', style: TextStyle(color: AppColors.muted)),
          for (final g in plans) _GoalTile(goal: g, data: data, canWrite: canWrite),
          if (future.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              'الخطط المستقبلية',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
            ),
            const SizedBox(height: 6),
            for (final g in future) _GoalTile(goal: g, data: data, canWrite: canWrite),
          ],
        ],
      ),
    );
  }
}

class _GoalTile extends ConsumerWidget {
  const _GoalTile({required this.goal, required this.data, required this.canWrite});
  final StrategyGoal goal;
  final StrategyData data;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = goal;
    final p = data.progress(g);
    final entries = data.entriesOf(g);
    final color = p.complete ? AppColors.emerald : (p.behind ? AppColors.rose : AppColors.sky);
    final criteria = [
      if (g.department.isNotEmpty) 'قسم ${g.department}',
      if (g.branch.isNotEmpty) Branches.label(g.branch),
      if (g.deviceType.isNotEmpty) DeviceType.values.firstWhere((t) => t.db == g.deviceType, orElse: () => DeviceType.other).label,
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        border: Border.all(color: p.behind ? AppColors.rose.withValues(alpha: 0.4) : AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(g.kind.icon, color: color),
        title: Text(g.title, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Pill(g.kind.label, color: AppColors.navy),
                Pill(g.status.label, color: g.status.color),
                if (p.behind) const Pill('متأخرة عن الجدول', color: AppColors.rose, icon: Icons.warning_amber_rounded),
                for (final c in criteria) Pill(c, color: AppColors.muted),
              ],
            ),
            const SizedBox(height: 8),
            _ProgressBar(ratio: p.ratio, expected: p.expected, color: color),
            const SizedBox(height: 4),
            Text(
              [
                p.target == null ? 'المنجز: ${p.done}' : 'المنجز ${p.done} من ${p.target} (${((p.ratio ?? 0) * 100).round()}%)',
                if (p.expected != null) 'المتوقع حتى اليوم ${(p.expected! * 100).round()}%',
                if (g.start != null || g.due != null) 'من ${_d(g.start)} إلى ${_d(g.due)}',
              ].join(' • '),
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (g.description.isNotEmpty) Text(g.description, style: const TextStyle(height: 1.6)),
          Text(g.kind.hint, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(height: 8),
          const Text(
            'سجل التقدم',
            style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          if (entries.isEmpty) const Text('لم يُرصد تقدم بعد', style: TextStyle(color: AppColors.muted)),
          for (final e in entries.take(30))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                e.auto ? Icons.sensors_rounded : Icons.edit_note_rounded,
                size: 18,
                color: e.auto ? AppColors.sky : AppColors.violet,
              ),
              title: Text(e.summary),
              subtitle: Text('${_d(e.at)} • ${e.auto ? 'رُصد تلقائياً' : 'تسجيل يدوي'}'),
              trailing: Text('+${e.amount}', style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          if (canWrite)
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _manualProgress(context, ref, g),
                  icon: const Icon(Icons.add_task),
                  label: const Text('تسجيل تقدم'),
                ),
                OutlinedButton.icon(
                  onPressed: () => openGoalForm(context, data.strategyOf(g)!, existing: g),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('تعديل'),
                ),
                if (g.isOpen)
                  OutlinedButton.icon(
                    onPressed: () => runAction(
                      context,
                      () => ref.read(strategyActionsProvider).saveGoal(g.copyWith(status: GoalStatus.done)),
                      success: 'تم اعتماد الخطة منجزة',
                    ),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('اعتبارها منجزة'),
                  ),
                TextButton.icon(
                  onPressed: () => runAction(context, () => ref.read(strategyActionsProvider).deleteGoal(g), success: 'تم الحذف'),
                  icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                  label: const Text('حذف', style: TextStyle(color: AppColors.rose)),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _manualProgress(BuildContext context, WidgetRef ref, StrategyGoal g) async {
    final amount = TextEditingController(text: '1');
    final note = TextEditingController();
    await showAdaptiveForm<void>(
      context,
      title: 'تسجيل تقدم: ${g.title}',
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: amount,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('المقدار المنجز')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            decoration: InputDecoration(labelText: tr('ما الذي تم؟')),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              final ok = await runAction(ctx, () async {
                await ref.read(strategyActionsProvider).addManualProgress(g, int.tryParse(amount.text.trim()) ?? 0, note.text);
                return true;
              }, success: 'تم تسجيل التقدم');
              if (ok == true && ctx.mounted) Navigator.pop(ctx);
            },
            child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
          ),
        ],
      ),
    );
  }
}

/// Progress bar with a tick where the plan should be by today.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.ratio, required this.expected, required this.color});
  final double? ratio;
  final double? expected;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 12,
    child: LayoutBuilder(
      builder: (context, c) => Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(value: ratio ?? 0, minHeight: 10, color: color, backgroundColor: AppColors.border),
          ),
          if (expected != null)
            PositionedDirectional(
              start: (c.maxWidth * expected!).clamp(0, c.maxWidth - 3),
              top: -2,
              child: Container(
                width: 3,
                height: 14,
                decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(2)),
              ),
            ),
        ],
      ),
    ),
  );
}

// -----------------------------------------------------------------------------
// Training
// -----------------------------------------------------------------------------

class _TrainingTab extends ConsumerWidget {
  const _TrainingTab({required this.data, required this.canWrite});
  final StrategyData data;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needing = data.needingTraining();
    final canRecord = ref.watch(sessionProvider)?.canCode('employees.write') ?? false;
    final lessons = [...data.lessons]
      ..sort((a, b) => a.level.index != b.level.index ? a.level.index.compareTo(b.level.index) : a.sort.compareTo(b.sort));
    final needPanel = Panel(
      title: 'الموظفون الذين يحتاجون تدريباً',
      icon: Icons.person_search_rounded,
      trailing: Pill('${needing.length}', color: AppColors.amber),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'من الثقافة التقنية في ملف كل موظف: "ضعيف" يبدأ بالدروس الأساسية، "جيد" الدروس المتوسطة والمتقدمة، "جيد جداً" المتقدمة فقط.',
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
          const SizedBox(height: 8),
          if (lessons.isEmpty) const EmptyState('أضف الدروس أولاً ليظهر من يحتاجها'),
          if (lessons.isNotEmpty && needing.isEmpty) const EmptyState('لا يوجد موظف يحتاج تدريباً حالياً'),
          for (final (e, missing) in needing)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () => context.go('/employees/${e.id}'),
                          child: Text(
                            e.name,
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                          ),
                        ),
                      ),
                      Pill('الثقافة التقنية: ${e.literacy.label}', color: e.literacy.color),
                    ],
                  ),
                  Text(
                    [e.department, Branches.label(e.branch)].where((x) => x.isNotEmpty).join(' • '),
                    style: const TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final l in missing)
                        ActionChip(
                          avatar: Icon(canRecord ? Icons.check_circle_outline : Icons.menu_book_outlined, size: 16),
                          label: Text('${l.title} (${l.level.label})'),
                          tooltip: canRecord ? tr('تسجيل أن الموظف أتمّ الدرس') : null,
                          onPressed: canRecord
                              ? () => runAction(
                                  context,
                                  () => ref.read(strategyActionsProvider).recordTraining(e.id, l),
                                  success: 'سُجّل: ${e.name} أتمّ "${l.title}"',
                                )
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    final lessonsPanel = Panel(
      title: 'الدروس التقنية',
      icon: Icons.menu_book_rounded,
      trailing: Pill('${lessons.length}', color: AppColors.sky),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (lessons.isEmpty) const EmptyState('لا توجد دروس بعد'),
          for (final l in lessons) _LessonRow(lesson: l, data: data, canWrite: canWrite),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth > 1000
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: needPanel),
                const SizedBox(width: 12),
                Expanded(flex: 2, child: lessonsPanel),
              ],
            )
          : Column(children: [needPanel, const SizedBox(height: 12), lessonsPanel]),
    );
  }
}

class _LessonRow extends ConsumerWidget {
  const _LessonRow({required this.lesson, required this.data, required this.canWrite});
  final TrainingLesson lesson;
  final StrategyData data;
  final bool canWrite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = lesson;
    final needed = data.employees.where((e) => e.status != EmploymentStatus.resigned && l.neededBy(e)).toList();
    final done = data.records.where((r) => r.lessonId == l.id).map((r) => r.employeeId).toSet();
    final doneOfNeeded = needed.where((e) => done.contains(e.id)).length;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: AppColors.sky.withValues(alpha: 0.12),
        child: Text(
          '${l.level.index + 1}',
          style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.sky),
        ),
      ),
      title: Text(l.title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        [
          'مستوى ${l.level.label}',
          l.department.isEmpty ? 'لكل الموظفين' : 'قسم ${l.department}',
          if (l.minutes != null) '${l.minutes} دقيقة',
          if (!l.required) 'اختياري',
          'أتمّه $doneOfNeeded من ${needed.length}',
        ].join(' • '),
        style: const TextStyle(fontSize: 11),
      ),
      trailing: canWrite
          ? IconButton(
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: () => openLessonForm(context, existing: l),
            )
          : null,
    );
  }
}

// -----------------------------------------------------------------------------
// Forms
// -----------------------------------------------------------------------------

Future<DateTime?> _pickDate(BuildContext context, DateTime? initial) =>
    showDatePicker(context: context, initialDate: initial ?? DateTime.now(), firstDate: DateTime(2015), lastDate: DateTime(2045));

Widget _dateButton(BuildContext context, String label, DateTime? value, ValueChanged<DateTime?> onChanged) => Row(
  children: [
    Expanded(
      child: OutlinedButton.icon(
        onPressed: () async {
          final d = await _pickDate(context, value);
          if (d != null) onChanged(d);
        },
        icon: const Icon(Icons.event),
        label: Text('$label: ${_d(value)}'),
      ),
    ),
    if (value != null) IconButton(tooltip: tr('مسح'), onPressed: () => onChanged(null), icon: const Icon(Icons.clear)),
  ],
);

Future<void> openStrategyForm(BuildContext context, {Strategy? existing}) => showAdaptiveForm<void>(
  context,
  title: existing == null ? 'استراتيجية جديدة' : 'تعديل الاستراتيجية',
  builder: (_) => _StrategyForm(existing),
);

class _StrategyForm extends ConsumerStatefulWidget {
  const _StrategyForm(this.existing);
  final Strategy? existing;
  @override
  ConsumerState<_StrategyForm> createState() => _StrategyFormState();
}

class _StrategyFormState extends ConsumerState<_StrategyForm> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _desc = TextEditingController(text: widget.existing?.description);
  late StrategyScope _scope = widget.existing?.scope ?? StrategyScope.itDepartment;
  late String _branch = widget.existing?.branch ?? '';
  late String _dept = widget.existing?.department ?? '';
  late String _company = widget.existing?.company ?? '';
  late DateTime? _start = widget.existing?.start ?? DateTime(DateTime.now().year);
  late DateTime? _end = widget.existing?.end ?? DateTime(DateTime.now().year, 12, 31);
  late StrategyStatus _status = widget.existing?.status ?? StrategyStatus.active;

  @override
  Widget build(BuildContext context) {
    final depts = departmentNames(ref);
    final companies = OrgData.options('company');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('عنوان الاستراتيجية *'), hintText: tr('مثال: تحديث البنية التقنية 2027')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _desc,
          maxLines: 3,
          decoration: InputDecoration(labelText: tr('الهدف والوصف')),
        ),
        const SizedBox(height: 12),
        const Text('لمن هذه الاستراتيجية؟', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in StrategyScope.values)
              ChoiceChip(
                avatar: Icon(s.icon, size: 16),
                label: Text(s.label),
                selected: _scope == s,
                onSelected: (_) => setState(() => _scope = s),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_scope == StrategyScope.site)
          Select<String>(
            label: 'الفرع *',
            width: null,
            value: Branches.codes.contains(_branch) ? _branch : '',
            items: {'': 'اختر الفرع', for (final c in Branches.codes) c: Branches.label(c)},
            onChanged: (v) => setState(() => _branch = v),
          ),
        if (_scope == StrategyScope.department)
          Select<String>(
            label: 'القسم *',
            width: null,
            value: depts.contains(_dept) ? _dept : '',
            items: {'': 'اختر القسم', for (final d in depts) d: d},
            onChanged: (v) => setState(() => _dept = v),
          ),
        if (_scope == StrategyScope.company && companies.isNotEmpty)
          Select<String>(
            label: 'الشركة',
            width: null,
            value: companies.containsKey(_company) ? _company : '',
            items: {'': 'كل شركات المجموعة', ...companies},
            onChanged: (v) => setState(() => _company = v),
          ),
        const SizedBox(height: 12),
        _dateButton(context, 'من', _start, (d) => setState(() => _start = d)),
        const SizedBox(height: 8),
        _dateButton(context, 'إلى', _end, (d) => setState(() => _end = d)),
        const SizedBox(height: 12),
        Select<StrategyStatus>(
          label: 'الحالة',
          width: null,
          value: _status,
          items: {for (final s in StrategyStatus.values) s: s.label},
          onChanged: (v) => setState(() => _status = v),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () async {
            final st = Strategy(
              id: widget.existing?.id ?? newId(),
              title: _title.text.trim(),
              description: _desc.text.trim(),
              scope: _scope,
              branch: _branch,
              department: _dept,
              company: _scope == StrategyScope.company ? _company : '',
              start: _start,
              end: _end,
              status: _status,
              createdBy: widget.existing?.createdBy,
            );
            final ok = await runAction(context, () async {
              await ref.read(strategyActionsProvider).saveStrategy(st);
              return true;
            }, success: 'تم حفظ الاستراتيجية');
            if (ok == true && context.mounted) Navigator.pop(context);
          },
          child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
        ),
      ],
    );
  }
}

Future<void> openGoalForm(BuildContext context, Strategy st, {StrategyGoal? existing}) => showAdaptiveForm<void>(
  context,
  title: existing == null ? 'خطة جديدة في "${st.title}"' : 'تعديل الخطة',
  builder: (_) => _GoalForm(st, existing),
);

class _GoalForm extends ConsumerStatefulWidget {
  const _GoalForm(this.strategy, this.existing);
  final Strategy strategy;
  final StrategyGoal? existing;
  @override
  ConsumerState<_GoalForm> createState() => _GoalFormState();
}

class _GoalFormState extends ConsumerState<_GoalForm> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _desc = TextEditingController(text: widget.existing?.description);
  late final _target = TextEditingController(text: widget.existing?.target?.toString() ?? '');
  late GoalKind _kind = widget.existing?.kind ?? GoalKind.deviceUpgrade;
  late GoalHorizon _horizon = widget.existing?.horizon ?? GoalHorizon.plan;
  late String _dept = widget.existing?.department ?? '';
  late String _branch = widget.existing?.branch ?? '';
  late String _type = widget.existing?.deviceType ?? '';
  late DateTime? _start = widget.existing?.start ?? widget.strategy.start;
  late DateTime? _due = widget.existing?.due ?? widget.strategy.end;
  late GoalStatus _status = widget.existing?.status ?? GoalStatus.planned;

  @override
  Widget build(BuildContext context) {
    final depts = departmentNames(ref);
    final deviceKind = _kind == GoalKind.deviceUpgrade || _kind == GoalKind.devicePurchase || _kind == GoalKind.deviceTransfer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<GoalHorizon>(
          segments: [for (final h in GoalHorizon.values) ButtonSegment(value: h, label: Text(h.label))],
          selected: {_horizon},
          onSelectionChanged: (v) => setState(() => _horizon = v.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('عنوان الخطة *'), hintText: tr('مثال: ترقية أجهزة قسم المبيعات إلى 16GB')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _desc,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('التفاصيل')),
        ),
        const SizedBox(height: 12),
        Select<GoalKind>(
          label: 'كيف يُقاس التقدم؟',
          width: null,
          value: _kind,
          items: {for (final k in GoalKind.values) k: k.label},
          onChanged: (v) => setState(() => _kind = v),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(_kind.hint, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ),
        const SizedBox(height: 12),
        if (_kind != GoalKind.manual) ...[
          Select<String>(
            label: 'القسم المستهدف',
            width: null,
            value: depts.contains(_dept) ? _dept : '',
            items: {'': 'كل الأقسام في نطاق الاستراتيجية', for (final d in depts) d: d},
            onChanged: (v) => setState(() => _dept = v),
          ),
          const SizedBox(height: 12),
          if (widget.strategy.scope != StrategyScope.site && Branches.codes.length > 1) ...[
            Select<String>(
              label: 'الفرع',
              width: null,
              value: Branches.codes.contains(_branch) ? _branch : '',
              items: {'': 'كل الفروع', for (final c in Branches.codes) c: Branches.label(c)},
              onChanged: (v) => setState(() => _branch = v),
            ),
            const SizedBox(height: 12),
          ],
          if (deviceKind) ...[
            Select<String>(
              label: 'نوع الأجهزة',
              width: null,
              value: _type,
              items: {'': 'كل الأنواع', for (final t in DeviceType.values) t.db: t.label},
              onChanged: (v) => setState(() => _type = v),
            ),
            const SizedBox(height: 12),
          ],
        ],
        TextField(
          controller: _target,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: tr('الهدف (عدد)'),
            helperText: tr(switch (_kind) {
              GoalKind.manual => 'اتركه فارغاً ليكون من 100',
              GoalKind.training => 'فارغ: كل الدروس التي يحتاجها موظفو النطاق',
              GoalKind.devicePurchase => 'عدد الأجهزة المطلوب شراؤها',
              _ => 'فارغ: كل الأجهزة المطابقة',
            }),
          ),
        ),
        const SizedBox(height: 12),
        _dateButton(context, 'البدء', _start, (d) => setState(() => _start = d)),
        const SizedBox(height: 8),
        _dateButton(context, 'موعد الإنجاز', _due, (d) => setState(() => _due = d)),
        const SizedBox(height: 12),
        Select<GoalStatus>(
          label: 'الحالة',
          width: null,
          value: _status,
          items: {for (final s in GoalStatus.values) s: s.label},
          onChanged: (v) => setState(() => _status = v),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () async {
            final t = int.tryParse(_target.text.trim());
            final g = StrategyGoal(
              id: widget.existing?.id ?? newId(),
              strategyId: widget.strategy.id,
              title: _title.text.trim(),
              description: _desc.text.trim(),
              horizon: _horizon,
              kind: _kind,
              department: _kind == GoalKind.manual ? '' : _dept,
              branch: _kind == GoalKind.manual ? '' : _branch,
              deviceType: deviceKind ? _type : '',
              target: t != null && t > 0 ? t : null,
              start: _start,
              due: _due,
              status: _status,
              sort: widget.existing?.sort ?? DateTime.now().millisecondsSinceEpoch ~/ 1000 % 100000000,
            );
            final ok = await runAction(context, () async {
              await ref.read(strategyActionsProvider).saveGoal(g);
              return true;
            }, success: 'تم حفظ الخطة');
            if (ok == true && context.mounted) Navigator.pop(context);
          },
          child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
        ),
      ],
    );
  }
}

Future<void> openLessonForm(BuildContext context, {TrainingLesson? existing}) =>
    showAdaptiveForm<void>(context, title: existing == null ? 'درس تدريبي جديد' : 'تعديل الدرس', builder: (_) => _LessonForm(existing));

class _LessonForm extends ConsumerStatefulWidget {
  const _LessonForm(this.existing);
  final TrainingLesson? existing;
  @override
  ConsumerState<_LessonForm> createState() => _LessonFormState();
}

class _LessonFormState extends ConsumerState<_LessonForm> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _content = TextEditingController(text: widget.existing?.content);
  late final _minutes = TextEditingController(text: widget.existing?.minutes?.toString() ?? '');
  late LessonLevel _level = widget.existing?.level ?? LessonLevel.basic;
  late String _dept = widget.existing?.department ?? '';
  late bool _required = widget.existing?.required ?? true;
  late String _strategy = widget.existing?.strategyId ?? '';

  @override
  Widget build(BuildContext context) {
    final depts = departmentNames(ref);
    final strategies = ref.watch(strategyDataProvider).strategies;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('عنوان الدرس *'), hintText: tr('مثال: استخدام البريد الإلكتروني وكلمات المرور الآمنة')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _content,
          maxLines: 4,
          decoration: InputDecoration(labelText: tr('محتوى الدرس / النقاط التي يجب تلقينها')),
        ),
        const SizedBox(height: 12),
        SegmentedButton<LessonLevel>(
          segments: [for (final l in LessonLevel.values) ButtonSegment(value: l, label: Text(l.label))],
          selected: {_level},
          onSelectionChanged: (v) => setState(() => _level = v.first),
        ),
        const SizedBox(height: 12),
        Select<String>(
          label: 'القسم',
          width: null,
          value: depts.contains(_dept) ? _dept : '',
          items: {'': 'لكل الموظفين', for (final d in depts) d: d},
          onChanged: (v) => setState(() => _dept = v),
        ),
        const SizedBox(height: 12),
        if (strategies.isNotEmpty) ...[
          Select<String>(
            label: 'ضمن الاستراتيجية',
            width: null,
            value: strategies.any((s) => s.id == _strategy) ? _strategy : '',
            items: {'': 'عام', for (final s in strategies) s.id: s.title},
            onChanged: (v) => setState(() => _strategy = v),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: tr('المدة (دقيقة)')),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _required,
          onChanged: (v) => setState(() => _required = v),
          title: const Text('درس إلزامي'),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (widget.existing != null)
              TextButton.icon(
                onPressed: () async {
                  final ok = await runAction(context, () async {
                    await ref.read(strategyActionsProvider).deleteLesson(widget.existing!);
                    return true;
                  }, success: 'تم الحذف');
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
                icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                label: const Text('حذف', style: TextStyle(color: AppColors.rose)),
              ),
            const Spacer(),
            FilledButton(
              onPressed: () async {
                final l = TrainingLesson(
                  id: widget.existing?.id ?? newId(),
                  title: _title.text.trim(),
                  content: _content.text.trim(),
                  level: _level,
                  required: _required,
                  department: _dept,
                  strategyId: _strategy.isEmpty ? null : _strategy,
                  minutes: int.tryParse(_minutes.text.trim()),
                  sort: widget.existing?.sort ?? 0,
                );
                final ok = await runAction(context, () async {
                  await ref.read(strategyActionsProvider).saveLesson(l);
                  return true;
                }, success: 'تم حفظ الدرس');
                if (ok == true && context.mounted) Navigator.pop(context);
              },
              child: const Padding(padding: EdgeInsets.all(10), child: Text('حفظ')),
            ),
          ],
        ),
      ],
    );
  }
}
