import 'package:flutter/material.dart';

import '../../core/config/branches.dart';
import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';
import '../employees/domain.dart';

String? _date(DateTime? d) =>
    d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _day(Map<String, dynamic> j, String k) {
  final v = DateTime.tryParse(s(j, k));
  return v == null ? null : DateTime(v.year, v.month, v.day);
}

/// Who a strategy is for.
enum StrategyScope {
  itDepartment('it_department', 'القسم كاملاً', Icons.hub_rounded),
  company('company', 'الشركة كاملة', Icons.apartment_rounded),
  site('site', 'فرع', Icons.place_rounded),
  department('department', 'قسم في الشركة', Icons.groups_rounded);

  const StrategyScope(this.db, this.label, this.icon);
  final String db;
  final String label;
  final IconData icon;
  static StrategyScope parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => itDepartment);
}

enum StrategyStatus {
  draft('draft', 'مسودة', AppColors.muted),
  active('active', 'قيد التنفيذ', AppColors.sky),
  completed('completed', 'مكتملة', AppColors.emerald),
  archived('archived', 'مؤرشفة', AppColors.muted);

  const StrategyStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static StrategyStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => active);
}

/// A strategy (server `strategies`).
class Strategy implements Entity {
  Strategy({
    required this.id,
    required this.title,
    this.description = '',
    this.scope = StrategyScope.itDepartment,
    this.branch = '',
    this.department = '',
    this.company = '',
    this.start,
    this.end,
    this.status = StrategyStatus.active,
    this.createdBy,
  });

  @override
  final String id;
  final String title;
  final String description;
  final StrategyScope scope;
  final String branch; // site code when scope == site
  final String department; // department name when scope == department
  final String company; // lookup 'company' code (optional, for a company of the group)
  final DateTime? start;
  final DateTime? end;
  final StrategyStatus status;
  final String? createdBy;

  String get scopeLabel => switch (scope) {
    StrategyScope.site => 'فرع: ${Branches.label(branch)}',
    StrategyScope.department => 'قسم: $department',
    StrategyScope.company => company.isEmpty ? scope.label : 'الشركة: ${OrgData.label('company', company)}',
    StrategyScope.itDepartment => scope.label,
  };

  /// Whether an employee falls under this strategy.
  bool covers(Employee e) => switch (scope) {
    StrategyScope.site => e.branch == branch,
    StrategyScope.department => e.department == department,
    StrategyScope.company => company.isEmpty || e.company == company,
    StrategyScope.itDepartment => true,
  };

  factory Strategy.fromJson(Map<String, dynamic> j) => Strategy(
    id: s(j, 'id'),
    title: s(j, 'title'),
    description: s(j, 'description'),
    scope: StrategyScope.parse(sn(j, 'scope')),
    branch: sn(j, 'site_id') == null ? '' : OrgData.siteCodeOf(sn(j, 'site_id')),
    department: OrgData.departmentName(sn(j, 'department_id')),
    company: s(j, 'company_code'),
    start: _day(j, 'period_start'),
    end: _day(j, 'period_end'),
    status: StrategyStatus.parse(sn(j, 'status')),
    createdBy: sn(j, 'created_by_it_id'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description.isEmpty ? null : description,
    'scope': scope.db,
    'site_id': scope == StrategyScope.site ? OrgData.siteIdOf(branch) : null,
    'department_id': scope == StrategyScope.department ? OrgData.departmentIdOf(department) : null,
    'company_code': company.isEmpty ? null : company,
    'period_start': _date(start),
    'period_end': _date(end),
    'status': status.db,
    'created_by_it_id': ?createdBy,
  };
}

/// How the app measures a plan's progress.
enum GoalKind {
  deviceUpgrade('device_upgrade', 'ترقية أجهزة', 'يُرصد تلقائياً من ترقيات الأجهزة', Icons.upgrade_rounded),
  devicePurchase(
    'device_purchase',
    'شراء / إضافة أجهزة',
    'يُرصد تلقائياً من الأجهزة الجديدة المسجلة والمستلمة',
    Icons.add_shopping_cart_rounded,
  ),
  deviceTransfer('device_transfer', 'تحويل / تسليم أجهزة', 'يُرصد تلقائياً من التسليم والتحويل والنقل', Icons.swap_horiz_rounded),
  training('training', 'تدريب الموظفين', 'يُرصد تلقائياً من الدروس التي أتمّها الموظفون', Icons.school_rounded),
  manual('manual', 'متابعة يدوية', 'يُسجَّل التقدم يدوياً', Icons.edit_note_rounded);

  const GoalKind(this.db, this.label, this.hint, this.icon);
  final String db;
  final String label;
  final String hint;
  final IconData icon;
  bool get isAuto => this != manual;
  static GoalKind parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => manual);
}

enum GoalHorizon {
  plan('plan', 'خطة'),
  future('future', 'خطة مستقبلية');

  const GoalHorizon(this.db, this.label);
  final String db;
  final String label;
  static GoalHorizon parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => plan);
}

enum GoalStatus {
  planned('planned', 'مخططة', AppColors.muted),
  inProgress('in_progress', 'قيد التنفيذ', AppColors.sky),
  done('done', 'منجزة', AppColors.emerald),
  cancelled('cancelled', 'ملغاة', AppColors.rose);

  const GoalStatus(this.db, this.label, this.color);
  final String db;
  final String label;
  final Color color;
  static GoalStatus parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => planned);
}

/// A plan inside a strategy (server `strategy_goals`).
class StrategyGoal implements Entity {
  StrategyGoal({
    required this.id,
    required this.strategyId,
    required this.title,
    this.description = '',
    this.horizon = GoalHorizon.plan,
    this.kind = GoalKind.manual,
    this.department = '',
    this.branch = '',
    this.deviceType = '',
    this.target,
    this.start,
    this.due,
    this.status = GoalStatus.planned,
    this.sort = 0,
  });

  @override
  final String id;
  final String strategyId;
  final String title;
  final String description;
  final GoalHorizon horizon;
  final GoalKind kind;
  final String department; // criteria: only employees / devices of this department
  final String branch; // criteria: only this site
  final String deviceType; // criteria: DeviceType.db
  final int? target; // null: computed (devices or lessons in scope)
  final DateTime? start;
  final DateTime? due;
  final GoalStatus status;
  final int sort;

  bool get isOpen => status == GoalStatus.planned || status == GoalStatus.inProgress;

  factory StrategyGoal.fromJson(Map<String, dynamic> j) {
    final c = j['criteria'] is Map ? Map<String, dynamic>.from(j['criteria'] as Map) : const <String, dynamic>{};
    return StrategyGoal(
      id: s(j, 'id'),
      strategyId: s(j, 'strategy_id'),
      title: s(j, 'title'),
      description: s(j, 'description'),
      horizon: GoalHorizon.parse(sn(j, 'horizon')),
      kind: GoalKind.parse(sn(j, 'kind')),
      department: OrgData.departmentName(sn(c, 'department_id')),
      branch: sn(c, 'site_id') == null ? '' : OrgData.siteCodeOf(sn(c, 'site_id')),
      deviceType: s(c, 'device_type'),
      target: j['target_count'] == null ? null : int.tryParse('${j['target_count']}'),
      start: _day(j, 'start_date'),
      due: _day(j, 'due_date'),
      status: GoalStatus.parse(sn(j, 'status')),
      sort: int.tryParse('${j['sort_order'] ?? 0}') ?? 0,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'strategy_id': strategyId,
    'title': title,
    'description': description.isEmpty ? null : description,
    'horizon': horizon.db,
    'kind': kind.db,
    'criteria': {
      if (department.isNotEmpty) 'department_id': OrgData.departmentIdOf(department),
      if (branch.isNotEmpty) 'site_id': OrgData.siteIdOf(branch),
      if (deviceType.isNotEmpty) 'device_type': deviceType,
    },
    'target_count': target,
    'start_date': _date(start),
    'due_date': _date(due),
    'status': status.db,
    'sort_order': sort,
  };

  StrategyGoal copyWith({GoalStatus? status}) => StrategyGoal(
    id: id,
    strategyId: strategyId,
    title: title,
    description: description,
    horizon: horizon,
    kind: kind,
    department: department,
    branch: branch,
    deviceType: deviceType,
    target: target,
    start: start,
    due: due,
    status: status ?? this.status,
    sort: sort,
  );
}

/// One line of a plan's progress log (server `strategy_progress`).
class ProgressEntry implements Entity {
  ProgressEntry({
    required this.id,
    required this.goalId,
    this.auto = false,
    this.sourceTable,
    this.sourceId,
    required this.summary,
    this.amount = 1,
    required this.at,
    this.byItUserId,
  });

  @override
  final String id;
  final String goalId;
  final bool auto;
  final String? sourceTable;
  final String? sourceId;
  final String summary;
  final int amount;
  final DateTime at;
  final String? byItUserId;

  factory ProgressEntry.fromJson(Map<String, dynamic> j) => ProgressEntry(
    id: s(j, 'id'),
    goalId: s(j, 'goal_id'),
    auto: s(j, 'source') == 'auto',
    sourceTable: sn(j, 'source_table'),
    sourceId: sn(j, 'source_id'),
    summary: s(j, 'summary'),
    amount: int.tryParse('${j['amount'] ?? 1}') ?? 1,
    at: dt(j, 'occurred_at') ?? DateTime.now(),
    byItUserId: sn(j, 'by_it_id'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'goal_id': goalId,
    'source': auto ? 'auto' : 'manual',
    'source_table': sourceTable,
    'source_id': sourceId,
    'summary': summary,
    'amount': amount,
    'occurred_at': at.toUtc().toIso8601String(),
    'by_it_id': ?byItUserId,
  };
}

/// Lesson level, and which literacy levels need it.
enum LessonLevel {
  basic('basic', 'أساسي'),
  intermediate('intermediate', 'متوسط'),
  advanced('advanced', 'متقدم');

  const LessonLevel(this.db, this.label);
  final String db;
  final String label;
  static LessonLevel parse(String? v) => values.firstWhere((e) => e.db == v, orElse: () => basic);

  /// An employee needs a lesson at or above their technical literacy:
  /// "ضعيف" needs every lesson starting with the basics, "جيد" the
  /// intermediate and advanced ones, "جيد جداً" the advanced ones and
  /// "ممتاز" none.
  bool neededBy(Literacy l) => switch (l) {
    Literacy.weak => true,
    Literacy.good => this != basic,
    Literacy.veryGood => this == advanced,
    Literacy.excellent => false,
  };
}

/// A technical lesson employees must be taught (server `training_lessons`).
class TrainingLesson implements Entity {
  TrainingLesson({
    required this.id,
    required this.title,
    this.content = '',
    this.level = LessonLevel.basic,
    this.required = true,
    this.department = '',
    this.strategyId,
    this.minutes,
    this.sort = 0,
  });

  @override
  final String id;
  final String title;
  final String content;
  final LessonLevel level;
  final bool required;
  final String department; // empty: every employee
  final String? strategyId;
  final int? minutes;
  final int sort;

  bool appliesTo(Employee e) => department.isEmpty || e.department == department;

  /// The employee should take this lesson (department and literacy).
  bool neededBy(Employee e) => required && appliesTo(e) && level.neededBy(e.literacy);

  factory TrainingLesson.fromJson(Map<String, dynamic> j) => TrainingLesson(
    id: s(j, 'id'),
    title: s(j, 'title'),
    content: s(j, 'content'),
    level: LessonLevel.parse(sn(j, 'level')),
    required: j['required'] != false && j['required'] != 0,
    department: OrgData.departmentName(sn(j, 'department_id')),
    strategyId: sn(j, 'strategy_id'),
    minutes: j['duration_minutes'] == null ? null : int.tryParse('${j['duration_minutes']}'),
    sort: int.tryParse('${j['sort_order'] ?? 0}') ?? 0,
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content.isEmpty ? null : content,
    'level': level.db,
    'required': required,
    'department_id': department.isEmpty ? null : OrgData.departmentIdOf(department),
    'strategy_id': strategyId,
    'duration_minutes': minutes,
    'sort_order': sort,
  };
}

/// An employee completed a lesson (server `employee_training`).
class TrainingRecord implements Entity {
  TrainingRecord({required this.id, required this.employeeId, required this.lessonId, required this.at, this.trainer, this.notes = ''});

  @override
  final String id;
  final String employeeId;
  final String lessonId;
  final DateTime at;
  final String? trainer;
  final String notes;

  factory TrainingRecord.fromJson(Map<String, dynamic> j) => TrainingRecord(
    id: s(j, 'id'),
    employeeId: s(j, 'employee_id'),
    lessonId: s(j, 'lesson_id'),
    at: dt(j, 'completed_at') ?? DateTime.now(),
    trainer: sn(j, 'trainer_it_id'),
    notes: s(j, 'notes'),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'employee_id': employeeId,
    'lesson_id': lessonId,
    'completed_at': at.toUtc().toIso8601String(),
    'trainer_it_id': ?trainer,
    'notes': notes.isEmpty ? null : notes,
  };
}
