import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'application.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

/// Dashboard panel for the IT manager only (strategy.read): progress of the
/// current plans against where they should be by today.
class StrategyDashboardPanel extends ConsumerStatefulWidget {
  const StrategyDashboardPanel({super.key});
  @override
  ConsumerState<StrategyDashboardPanel> createState() => _StrategyDashboardPanelState();
}

class _StrategyDashboardPanelState extends ConsumerState<StrategyDashboardPanel> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(strategyActionsProvider).syncAutoProgress();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!(ref.watch(sessionProvider)?.canCode('strategy.read') ?? false)) return const SizedBox.shrink();
    final data = ref.watch(strategyDataProvider);
    final active = {for (final s in data.strategies.where((s) => s.status == StrategyStatus.active)) s.id};
    final goals =
        data.goals.where((g) => active.contains(g.strategyId) && g.horizon == GoalHorizon.plan && g.status != GoalStatus.cancelled).toList()
          ..sort((a, b) => (a.due ?? DateTime(2100)).compareTo(b.due ?? DateTime(2100)));
    final shown = goals.take(8).toList();
    final progress = [for (final g in shown) data.progress(g)];
    final behind = [for (final g in goals) data.progress(g)].where((p) => p.behind).length;
    final needing = data.needingTraining().length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        title: 'تقدم استراتيجية القسم',
        icon: Icons.flag_rounded,
        trailing: TextButton(onPressed: () => context.go('/strategy'), child: const Text('فتح')),
        child: shown.isEmpty
            ? const EmptyState('لا توجد خطط جارية. ضع استراتيجية القسم وخططها من صفحة الاستراتيجية')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (behind > 0 || needing > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (behind > 0) Pill('$behind خطط متأخرة عن الجدول', color: AppColors.rose),
                          if (needing > 0) Pill('$needing موظفين يحتاجون تدريباً', color: AppColors.amber),
                        ],
                      ),
                    ),
                  SizedBox(height: 220, child: _Bars(progress: progress)),
                  const SizedBox(height: 8),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _Key(AppColors.emerald, 'المنجز'),
                      SizedBox(width: 16),
                      _Key(AppColors.border, 'المتوقع حتى اليوم'),
                      SizedBox(width: 16),
                      _Key(AppColors.rose, 'متأخرة'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < shown.length; i++)
                        Text(
                          '${i + 1}. ${shown[i].title} (${((progress[i].ratio ?? 0) * 100).round()}%)',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: progress[i].behind ? AppColors.rose : AppColors.navy,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.progress});
  final List<GoalProgress> progress;

  @override
  Widget build(BuildContext context) => BarChart(
    BarChartData(
      maxY: 100,
      minY: 0,
      barGroups: [
        // Right to left: plan 1 on the right, like the list under the chart.
        for (var i = progress.length - 1; i >= 0; i--)
          BarChartGroupData(
            x: progress.length - 1 - i,
            barsSpace: 4,
            barRods: [
              BarChartRodData(
                toY: ((progress[i].ratio ?? 0) * 100).roundToDouble(),
                color: progress[i].behind ? AppColors.rose : AppColors.emerald,
                width: 16,
                borderRadius: BorderRadius.circular(4),
              ),
              BarChartRodData(
                toY: ((progress[i].expected ?? 0) * 100).roundToDouble(),
                color: AppColors.border,
                width: 16,
                borderRadius: BorderRadius.circular(4),
              ),
            ],
          ),
      ],
      gridData: const FlGridData(drawVerticalLine: false, horizontalInterval: 25),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(),
        rightTitles: const AxisTitles(),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 36,
            interval: 25,
            getTitlesWidget: (v, meta) => SideTitleWidget(
              meta: meta,
              child: Text('${v.toInt()}%', style: const TextStyle(fontSize: 10)),
            ),
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            getTitlesWidget: (v, meta) => SideTitleWidget(
              meta: meta,
              child: Text('${progress.length - v.toInt()}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Key extends StatelessWidget {
  const _Key(this.color, this.text);
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 6),
      Text(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
    ],
  );
}
