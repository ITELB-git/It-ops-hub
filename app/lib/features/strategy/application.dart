import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import 'domain.dart';

/// Everything the progress rules look at.
class StrategyData {
  StrategyData({
    required this.strategies,
    required this.goals,
    required this.entries,
    required this.lessons,
    required this.records,
    required this.devices,
    required this.employees,
    required this.events,
  });

  final List<Strategy> strategies;
  final List<StrategyGoal> goals;
  final List<ProgressEntry> entries;
  final List<TrainingLesson> lessons;
  final List<TrainingRecord> records;
  final List<Device> devices;
  final List<Employee> employees;
  final List<AssetEvent> events;

  late final Map<String, Device> _devices = {for (final d in devices) d.id: d};
  late final Map<String, Employee> _employees = {for (final e in employees) e.id: e};
  late final Map<String, TrainingLesson> _lessons = {for (final l in lessons) l.id: l};

  Strategy? strategyOf(StrategyGoal g) => strategies.where((x) => x.id == g.strategyId).firstOrNull;
  List<StrategyGoal> goalsOf(Strategy st) =>
      goals.where((g) => g.strategyId == st.id).toList()
        ..sort((a, b) => a.horizon.index != b.horizon.index ? a.horizon.index.compareTo(b.horizon.index) : a.sort.compareTo(b.sort));
  List<ProgressEntry> entriesOf(StrategyGoal g) => entries.where((e) => e.goalId == g.id).toList()..sort((a, b) => b.at.compareTo(a.at));

  /// Lessons a strategy trains on: its own lessons, or every lesson when it has none.
  List<TrainingLesson> lessonsOf(Strategy st) {
    final own = lessons.where((l) => l.strategyId == st.id).toList();
    return own.isEmpty ? lessons : own;
  }

  bool _employeeMatches(Strategy st, StrategyGoal g, Employee? e) {
    if (e == null) return st.scope == StrategyScope.itDepartment || (st.scope == StrategyScope.company && st.company.isEmpty);
    if (!st.covers(e)) return false;
    if (g.department.isNotEmpty && e.department != g.department) return false;
    if (g.branch.isNotEmpty && e.branch != g.branch) return false;
    return true;
  }

  bool _deviceMatches(Strategy st, StrategyGoal g, Device? d, Employee? holder, String branch) {
    if (g.deviceType.isNotEmpty && d?.type.db != g.deviceType) return false;
    if (g.branch.isNotEmpty && branch != g.branch) return false;
    if (st.scope == StrategyScope.site && branch != st.branch) return false;
    final needsPerson =
        st.scope == StrategyScope.department || g.department.isNotEmpty || (st.scope == StrategyScope.company && st.company.isNotEmpty);
    if (!needsPerson) return true;
    if (holder == null) return false;
    if (g.department.isNotEmpty && holder.department != g.department) return false;
    return st.covers(holder);
  }

  (DateTime, DateTime) window(Strategy st, StrategyGoal g) {
    final from = g.start ?? st.start ?? DateTime(2000);
    final to = (g.due ?? st.end ?? DateTime(2100)).add(const Duration(days: 1));
    return (from, to);
  }

  /// The changes the app links to [g] automatically: (table, id, summary, when).
  List<(String, String, String, DateTime)> autoLinks(StrategyGoal g) {
    final st = strategyOf(g);
    if (st == null || !g.kind.isAuto) return const [];
    final (from, to) = window(st, g);
    bool inWindow(DateTime t) => !t.isBefore(from) && t.isBefore(to);
    final out = <(String, String, String, DateTime)>[];
    if (g.kind == GoalKind.training) {
      final ids = {for (final l in lessonsOf(st)) l.id};
      for (final r in records) {
        final e = _employees[r.employeeId];
        final l = _lessons[r.lessonId];
        if (l == null || !ids.contains(l.id) || !inWindow(r.at) || e == null || !_employeeMatches(st, g, e)) continue;
        out.add(('employee_training', r.id, '${e.name}: أتمّ درس "${l.title}"', r.at));
      }
      return out;
    }
    final types = switch (g.kind) {
      GoalKind.deviceUpgrade => {AssetEventType.upgraded},
      GoalKind.devicePurchase => {AssetEventType.registered},
      _ => {AssetEventType.handover, AssetEventType.transferred, AssetEventType.moved},
    };
    final seen = <String>{};
    final sorted = [...events]..sort((a, b) => a.at.compareTo(b.at));
    for (final ev in sorted) {
      if (!types.contains(ev.type) || !inWindow(ev.at)) continue;
      // An upgrade or a purchase counts once per device.
      if (g.kind != GoalKind.deviceTransfer && seen.contains(ev.assetId)) continue;
      final d = _devices[ev.assetId];
      final holder = _employees[ev.employeeId ?? d?.assignedEmployeeId ?? ''];
      final branch = ev.branch.isNotEmpty ? ev.branch : (d?.branch ?? '');
      if (!_deviceMatches(st, g, d, holder, branch)) continue;
      seen.add(ev.assetId);
      final ref = (d?.code ?? '').isNotEmpty ? d!.code! : (d?.serial ?? '');
      final what = d == null ? '' : (ref.isEmpty ? d.model : '${d.model} ($ref)');
      out.add(('asset_events', ev.id, '$what ${ev.summary}'.trim(), ev.at));
    }
    return out;
  }

  /// What 100% means when the plan has no target number.
  int? computedTarget(StrategyGoal g) {
    if (g.target != null) return g.target;
    final st = strategyOf(g);
    if (st == null) return null;
    switch (g.kind) {
      case GoalKind.deviceUpgrade:
      case GoalKind.deviceTransfer:
        final n = devices
            .where((d) => d.status != AssetStatus.retired)
            .where((d) => _deviceMatches(st, g, d, _employees[d.assignedEmployeeId ?? ''], d.branch))
            .length;
        return n == 0 ? null : n;
      case GoalKind.training:
        final ls = lessonsOf(st);
        var n = 0;
        for (final e in employees.where((e) => _employeeMatches(st, g, e))) {
          n += ls.where((l) => l.neededBy(e)).length;
        }
        return n == 0 ? null : n;
      case GoalKind.devicePurchase:
        return null;
      case GoalKind.manual:
        return 100;
    }
  }

  GoalProgress progress(StrategyGoal g, {DateTime? now}) {
    final done = entriesOf(g).fold<int>(0, (a, e) => a + e.amount);
    final target = computedTarget(g);
    final st = strategyOf(g);
    final start = g.start ?? st?.start;
    final due = g.due ?? st?.end;
    final t = now ?? DateTime.now();
    double? expected;
    if (start != null && due != null && due.isAfter(start)) {
      expected = (t.difference(start).inMinutes / due.difference(start).inMinutes).clamp(0.0, 1.0);
    }
    return GoalProgress(
      done: done,
      target: target,
      expected: expected,
      overdue: due != null && t.isAfter(due.add(const Duration(days: 1))),
    );
  }

  /// Employees who need training (by their technical literacy), with the
  /// lessons they still have to take, the weakest first.
  List<(Employee, List<TrainingLesson>)> needingTraining({Strategy? strategy}) {
    final ls = strategy == null ? lessons : lessonsOf(strategy);
    final out = <(Employee, List<TrainingLesson>)>[];
    for (final e in employees) {
      if (e.status == EmploymentStatus.resigned) continue;
      if (strategy != null && !strategy.covers(e)) continue;
      final done = {for (final r in records.where((r) => r.employeeId == e.id)) r.lessonId};
      final missing = ls.where((l) => l.neededBy(e) && !done.contains(l.id)).toList()
        ..sort((a, b) => a.level.index != b.level.index ? a.level.index.compareTo(b.level.index) : a.sort.compareTo(b.sort));
      if (missing.isNotEmpty) out.add((e, missing));
    }
    out.sort((a, b) {
      final la = Literacy.values.length - a.$1.literacy.index;
      final lb = Literacy.values.length - b.$1.literacy.index;
      return la != lb ? la.compareTo(lb) : b.$2.length.compareTo(a.$2.length);
    });
    return out;
  }
}

class GoalProgress {
  const GoalProgress({required this.done, this.target, this.expected, this.overdue = false});
  final int done;
  final int? target;

  /// Share of the plan's time already elapsed (0..1), when it has dates.
  final double? expected;
  final bool overdue;

  double? get ratio => target == null ? null : (done / target!).clamp(0.0, 1.0);
  bool get complete => ratio != null && ratio! >= 1;

  /// Behind schedule: less done than the time elapsed (10 points margin).
  bool get behind => !complete && ((overdue) || (ratio != null && expected != null && ratio! + 0.10 < expected!));
}

final strategiesRepo = Provider((ref) => Repository<Strategy>(ref.watch(storeProvider), 'strategies', Strategy.fromJson));
final goalsRepo = Provider((ref) => Repository<StrategyGoal>(ref.watch(storeProvider), 'strategy_goals', StrategyGoal.fromJson));
final progressRepo = Provider((ref) => Repository<ProgressEntry>(ref.watch(storeProvider), 'strategy_progress', ProgressEntry.fromJson));
final lessonsRepo = Provider((ref) => Repository<TrainingLesson>(ref.watch(storeProvider), 'training_lessons', TrainingLesson.fromJson));
final trainingRepo = Provider((ref) => Repository<TrainingRecord>(ref.watch(storeProvider), 'employee_training', TrainingRecord.fromJson));

final strategiesProvider = StreamProvider((ref) => ref.watch(strategiesRepo).watch());
final goalsProvider = StreamProvider((ref) => ref.watch(goalsRepo).watch());
final progressProvider = StreamProvider((ref) => ref.watch(progressRepo).watch());
final lessonsProvider = StreamProvider((ref) => ref.watch(lessonsRepo).watch());
final trainingProvider = StreamProvider((ref) => ref.watch(trainingRepo).watch());

final strategyDataProvider = Provider<StrategyData>(
  (ref) => StrategyData(
    strategies: ref.watch(strategiesProvider).value ?? const [],
    goals: ref.watch(goalsProvider).value ?? const [],
    entries: ref.watch(progressProvider).value ?? const [],
    lessons: ref.watch(lessonsProvider).value ?? const [],
    records: ref.watch(trainingProvider).value ?? const [],
    devices: ref.watch(devicesProvider).value ?? const [],
    employees: ref.watch(employeesProvider).value ?? const [],
    events: ref.watch(assetEventsProvider).value ?? const [],
  ),
);

/// Use cases. Strategies and plans need strategy.write (the IT manager by
/// default); recording that an employee took a lesson needs employees.write.
class StrategyActions {
  StrategyActions(this.ref);
  final Ref ref;

  Future<String> _need(String code, String what) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode(code)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
      throw AccessDenied('⛔ لا تملك صلاحية: $what');
    }
    return u.id;
  }

  Future<void> _log(String action, String detail) => ref.read(auditServiceProvider).log(ref.read(sessionProvider), action, detail);

  StrategyData _data() => StrategyData(
    strategies: ref.read(strategiesRepo).list(),
    goals: ref.read(goalsRepo).list(),
    entries: ref.read(progressRepo).list(),
    lessons: ref.read(lessonsRepo).list(),
    records: ref.read(trainingRepo).list(),
    devices: ref.read(devicesRepo).list(),
    employees: ref.read(employeesRepo).list(),
    events: ref.read(assetEventsRepo).list(),
  );

  Future<void> saveStrategy(Strategy st) async {
    final by = await _need('strategy.write', 'وضع الاستراتيجية');
    if (st.title.trim().isEmpty) throw AccessDenied('اكتب عنوان الاستراتيجية');
    if (st.scope == StrategyScope.site && st.branch.isEmpty) throw AccessDenied('اختر الفرع');
    if (st.scope == StrategyScope.department && st.department.isEmpty) throw AccessDenied('اختر القسم');
    final isNew = ref.read(strategiesRepo).byId(st.id) == null;
    ref
        .read(strategiesRepo)
        .save(
          isNew
              ? Strategy(
                  id: st.id,
                  title: st.title,
                  description: st.description,
                  scope: st.scope,
                  branch: st.branch,
                  department: st.department,
                  company: st.company,
                  start: st.start,
                  end: st.end,
                  status: st.status,
                  createdBy: by,
                )
              : st,
        );
    await _log(isNew ? 'إضافة استراتيجية' : 'تعديل استراتيجية', '${st.title} (${st.scopeLabel})');
    await syncAutoProgress();
  }

  Future<void> deleteStrategy(Strategy st) async {
    await _need('strategy.delete', 'حذف الاستراتيجية');
    for (final g in ref.read(goalsRepo).list().where((g) => g.strategyId == st.id)) {
      ref.read(goalsRepo).delete(g.id);
    }
    ref.read(strategiesRepo).delete(st.id);
    await _log('حذف استراتيجية', st.title);
  }

  Future<void> saveGoal(StrategyGoal g) async {
    await _need('strategy.write', 'إضافة الخطط');
    if (g.title.trim().isEmpty) throw AccessDenied('اكتب عنوان الخطة');
    if (g.start != null && g.due != null && g.due!.isBefore(g.start!)) throw AccessDenied('موعد الإنجاز قبل موعد البدء');
    final isNew = ref.read(goalsRepo).byId(g.id) == null;
    ref.read(goalsRepo).save(g);
    await _log(isNew ? 'إضافة خطة' : 'تعديل خطة', '${g.title} (${g.kind.label})');
    await syncAutoProgress();
  }

  Future<void> deleteGoal(StrategyGoal g) async {
    await _need('strategy.delete', 'حذف الخطط');
    ref.read(goalsRepo).delete(g.id);
    await _log('حذف خطة', g.title);
  }

  Future<void> addManualProgress(StrategyGoal g, int amount, String note) async {
    final by = await _need('strategy.write', 'تسجيل التقدم');
    if (amount <= 0) throw AccessDenied('أدخل مقدار التقدم');
    ref
        .read(progressRepo)
        .save(
          ProgressEntry(
            id: newId(),
            goalId: g.id,
            summary: note.trim().isEmpty ? 'تقدم يدوي' : note.trim(),
            amount: amount,
            at: DateTime.now(),
            byItUserId: by,
          ),
        );
    await _log('تسجيل تقدم', '${g.title}: +$amount');
    await syncAutoProgress();
  }

  /// Links the changes recorded elsewhere in the app (upgrades, new devices,
  /// transfers, completed lessons) to the plans they serve, withdraws links
  /// that no longer match, and moves plans to "in progress" / "done".
  /// Runs for whoever may write strategies; others just read the log.
  Future<int> syncAutoProgress() async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode('strategy.write')) return 0;
    final data = _data();
    final repo = ref.read(progressRepo);
    var added = 0;
    for (final g in data.goals) {
      if (!g.kind.isAuto || g.status == GoalStatus.cancelled) continue;
      final links = data.autoLinks(g);
      final want = {for (final l in links) '${l.$1}:${l.$2}'};
      final have = <String, ProgressEntry>{for (final e in data.entriesOf(g).where((e) => e.auto)) '${e.sourceTable}:${e.sourceId}': e};
      for (final l in links) {
        if (have.containsKey('${l.$1}:${l.$2}')) continue;
        repo.save(
          ProgressEntry(
            id: newId(),
            goalId: g.id,
            auto: true,
            sourceTable: l.$1,
            sourceId: l.$2,
            summary: l.$3,
            at: l.$4,
            byItUserId: u.id,
          ),
        );
        added++;
      }
      if (u.canCode('strategy.delete')) {
        for (final e in have.entries) {
          if (!want.contains(e.key)) repo.delete(e.value.id);
        }
      }
    }
    // Plan status follows the progress.
    final fresh = _data();
    for (final g in fresh.goals.where((g) => g.isOpen && g.horizon == GoalHorizon.plan)) {
      final p = fresh.progress(g);
      final next = p.complete ? GoalStatus.done : (p.done > 0 ? GoalStatus.inProgress : g.status);
      if (next != g.status) ref.read(goalsRepo).save(g.copyWith(status: next));
    }
    if (added > 0) await _log('رصد تلقائي للاستراتيجية', 'رُبط $added تغيير بالخطط');
    return added;
  }

  // ---------------------------------------------------------------------------
  // Training
  // ---------------------------------------------------------------------------

  Future<void> saveLesson(TrainingLesson l) async {
    await _need('strategy.write', 'إضافة الدروس');
    if (l.title.trim().isEmpty) throw AccessDenied('اكتب عنوان الدرس');
    final isNew = ref.read(lessonsRepo).byId(l.id) == null;
    ref.read(lessonsRepo).save(l);
    await _log(isNew ? 'إضافة درس تدريبي' : 'تعديل درس تدريبي', l.title);
  }

  Future<void> deleteLesson(TrainingLesson l) async {
    await _need('strategy.delete', 'حذف الدروس');
    ref.read(lessonsRepo).delete(l.id);
    await _log('حذف درس تدريبي', l.title);
  }

  /// Records that [employeeId] completed [lesson].
  Future<void> recordTraining(String employeeId, TrainingLesson lesson, {String notes = '', DateTime? at}) async {
    final by = await _need('employees.write', 'تسجيل تدريب الموظفين');
    final exists = ref.read(trainingRepo).list().any((r) => r.employeeId == employeeId && r.lessonId == lesson.id);
    if (exists) return;
    ref
        .read(trainingRepo)
        .save(
          TrainingRecord(id: newId(), employeeId: employeeId, lessonId: lesson.id, at: at ?? DateTime.now(), trainer: by, notes: notes),
        );
    final e = ref.read(employeesRepo).byId(employeeId);
    await _log('تسجيل تدريب', '${e?.name ?? employeeId}: ${lesson.title}');
    await syncAutoProgress();
  }

  Future<void> undoTraining(TrainingRecord r) async {
    await _need('employees.write', 'تسجيل تدريب الموظفين');
    ref.read(trainingRepo).delete(r.id);
    await _log('إلغاء تسجيل تدريب', r.lessonId);
    await syncAutoProgress();
  }
}

final strategyActionsProvider = Provider((ref) => StrategyActions(ref));
