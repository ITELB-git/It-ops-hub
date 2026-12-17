import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/domain.dart';
import 'application.dart';
import '../../core/i18n/text.dart';

/// Lessons taken and still needed, shown under the employee's technical
/// literacy in the employee file.
List<Widget> trainingSection(BuildContext context, WidgetRef ref, Employee e) {
  final data = ref.watch(strategyDataProvider);
  if (data.lessons.isEmpty) return const [];
  final canRecord = ref.watch(sessionProvider)?.canCode('employees.write') ?? false;
  final records = data.records.where((r) => r.employeeId == e.id).toList()..sort((a, b) => b.at.compareTo(a.at));
  final lessonById = {for (final l in data.lessons) l.id: l};
  final done = {for (final r in records) r.lessonId};
  final missing = data.lessons.where((l) => l.neededBy(e) && !done.contains(l.id)).toList()
    ..sort((a, b) => a.level.index.compareTo(b.level.index));
  final fmt = intl.DateFormat('yyyy/MM/dd');
  return [
    const SizedBox(height: 12),
    Text(
      missing.isEmpty ? 'التدريب: لا يحتاج دروساً حالياً' : 'يحتاج تدريباً على ${missing.length} درس',
      style: TextStyle(fontWeight: FontWeight.w800, color: missing.isEmpty ? AppColors.emerald : AppColors.amber),
    ),
    const SizedBox(height: 6),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final l in missing)
          ActionChip(
            avatar: Icon(canRecord ? Icons.check_circle_outline : Icons.menu_book_outlined, size: 16),
            label: Text('${l.title} (${l.level.label})'),
            onPressed: canRecord
                ? () => runAction(
                    context,
                    () => ref.read(strategyActionsProvider).recordTraining(e.id, l),
                    success: 'سُجّل إتمام "${l.title}"',
                  )
                : null,
          ),
        for (final r in records)
          if (lessonById[r.lessonId] case final l?) Pill('✓ ${l.title} • ${fmt.format(r.at)}', color: AppColors.emerald),
      ],
    ),
  ];
}
