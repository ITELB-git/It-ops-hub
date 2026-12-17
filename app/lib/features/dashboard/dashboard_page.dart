import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../alerts/alerts.dart';
import '../devices/devices_page.dart' show openDeviceForm;
import '../tickets/tickets_page.dart' show openTicketForm;
import '../devices/domain.dart';
import '../licenses/domain.dart';
import '../sims/domain.dart';
import '../strategy/strategy_chart.dart';
import '../tickets/domain.dart';
import '../../core/i18n/text.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(branchFilterProvider);
    final devices = (ref.watch(devicesProvider).value ?? const <Device>[]).where((d) => inBranch(branch, d.branch)).toList();
    final sims = (ref.watch(simsProvider).value ?? const <Sim>[]).where((s) => inBranch(branch, s.branch)).toList();
    final tickets = (ref.watch(ticketsProvider).value ?? const <Ticket>[]).where((t) => inBranch(branch, t.branch)).toList();
    final licenses = [...(ref.watch(licensesProvider).value ?? const <License>[])]..sort((a, b) => a.daysLeft.compareTo(b.daysLeft));

    final assigned = devices.where((d) => d.assignedEmployeeId != null).length;
    final warehouse = devices.where((d) => d.inWarehouse).length;
    final activeSims = sims.where((s) => s.status == SimStatus.active).length;
    final open = tickets.where((t) => t.isOpen).length;

    final byCat = <String, int>{};
    final byEmp = <String, int>{};
    for (final t in tickets) {
      byCat[t.categoryLabel] = (byCat[t.categoryLabel] ?? 0) + 1;
      byEmp[t.employeeName] = (byEmp[t.employeeName] ?? 0) + 1;
    }
    MapEntry<String, int>? top(Map<String, int> m) => m.isEmpty ? null : m.entries.reduce((a, b) => a.value >= b.value ? a : b);
    final topIssue = top(byCat);
    final topEmp = top(byEmp);

    final alerts = ref.watch(alertsProvider);
    final user = ref.watch(sessionProvider);
    final overdue = tickets.where((t) => t.isOverdue).length;

    final kpis = [
      KpiCard(
        label: 'أصول بعهدة الموظفين',
        value: '$assigned',
        icon: Icons.devices_other_rounded,
        sub: 'من ${devices.length} جهاز',
        color: AppColors.violet,
        onTap: () => context.go('/devices'),
      ),
      KpiCard(
        label: 'أصول بالمخزن',
        value: '$warehouse',
        icon: Icons.inventory_2_rounded,
        color: AppColors.sky,
        sub: 'جاهزة للتسليم',
        onTap: () => context.go('/devices'),
      ),
      KpiCard(
        label: 'شرائح نشطة',
        value: '$activeSims',
        sub: 'من ${sims.length} شريحة',
        icon: Icons.sim_card_rounded,
        color: AppColors.emerald,
        onTap: () => context.go('/sims'),
      ),
      KpiCard(
        label: 'بلاغات مفتوحة',
        value: '$open',
        sub: overdue > 0 ? '$overdue متأخرة عن موعدها' : 'لا توجد بلاغات متأخرة',
        icon: Icons.support_agent_rounded,
        color: overdue > 0 ? AppColors.rose : AppColors.amber,
        onTap: () => context.go('/tickets'),
      ),
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _Hero(name: user?.name ?? '', branch: Branches.label(branch), alerts: alerts.where((a) => a.level != AlertLevel.info).length),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 1100 ? 4 : (c.maxWidth > 560 ? 2 : 1);
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final k in kpis) SizedBox(width: (c.maxWidth - 12 * (cols - 1)) / cols, child: k)],
            );
          },
        ),
        const SizedBox(height: 16),
        const StrategyDashboardPanel(),
        LayoutBuilder(
          builder: (context, c) {
            final wide = c.maxWidth > 900;
            final assets = Panel(
              title: 'توزيع الأصول حسب النوع',
              icon: Icons.bar_chart_rounded,
              child: SizedBox(height: 260, child: _AssetsChart(devices: devices)),
            );
            final alertPanel = Panel(
              title: 'يحتاج انتباهك',
              icon: Icons.notifications_active_rounded,
              trailing: alerts.isEmpty ? null : Pill('${alerts.length}', color: AppColors.rose),
              child: SizedBox(
                height: 260,
                child: AlertsList(alerts: alerts, onOpen: (a) => context.go(a.route)),
              ),
            );
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: assets),
                      const SizedBox(width: 12),
                      Expanded(flex: 2, child: alertPanel),
                    ],
                  )
                : Column(children: [alertPanel, const SizedBox(height: 12), assets]);
          },
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            final wide = c.maxWidth > 900;
            final tck = Panel(
              title: 'البلاغات حسب التصنيف',
              icon: Icons.donut_large_rounded,
              child: SizedBox(height: 230, child: _TicketsDonut(byCat: byCat)),
            );
            final lic = Panel(
              title: 'التراخيص والتجديدات القادمة',
              icon: Icons.workspace_premium_rounded,
              trailing: TextButton(onPressed: () => context.go('/licenses'), child: const Text('عرض الكل')),
              child: Column(
                children: [
                  for (final l in licenses.take(4)) _LicenseRow(l),
                  if (licenses.isEmpty) const EmptyState('لا توجد تراخيص مسجلة'),
                ],
              ),
            );
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: tck),
                      const SizedBox(width: 12),
                      Expanded(child: lic),
                    ],
                  )
                : Column(children: [tck, const SizedBox(height: 12), lic]);
          },
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _Insight(
              icon: Icons.bug_report_rounded,
              title: 'المشكلة الأكثر تكراراً',
              value: topIssue?.key ?? '-',
              sub: '${topIssue?.value ?? 0} بلاغات مسجلة',
            ),
            _Insight(
              icon: Icons.person_search_rounded,
              title: 'الموظف الأكثر إرسالاً للبلاغات',
              value: topEmp?.key ?? '-',
              sub: '${topEmp?.value ?? 0} بلاغات مرسلة',
            ),
          ],
        ),
      ],
    );
  }
}

/// Welcome banner in the login screen's style, with quick actions.
class _Hero extends StatelessWidget {
  const _Hero({required this.name, required this.branch, required this.alerts});
  final String name;
  final String branch;
  final int alerts;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final greet = now.hour < 12 ? 'صباح الخير' : 'مساء الخير';
    final date = intl.DateFormat('EEEE d MMMM y', I18n.lang).format(now);
    Widget action(IconData i, String t, VoidCallback f) => OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: const Color(0x1AFFFFFF),
        side: const BorderSide(color: Color(0x33FFFFFF)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      onPressed: f,
      icon: Icon(i, size: 18, color: AppColors.cyan),
      label: Text(t),
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(gradient: AppColors.darkGradient, borderRadius: BorderRadius.circular(22), boxShadow: AppColors.cardShadow),
      child: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: _HeroMesh())),
          Padding(
            padding: const EdgeInsets.all(22),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 16,
              spacing: 16,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$greet، $name',
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 4),
                    Text('$date • $branch', style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 13)),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          alerts > 0 ? Icons.warning_amber_rounded : Icons.verified_rounded,
                          size: 18,
                          color: alerts > 0 ? AppColors.amber : AppColors.emerald,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          alerts > 0 ? '$alerts تنبيه يحتاج متابعة' : 'كل الأنظمة على ما يرام',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    action(Icons.add_comment_rounded, 'بلاغ جديد', () => openTicketForm(context)),
                    action(Icons.add_to_queue_rounded, 'إضافة جهاز', () => openDeviceForm(context)),
                    action(Icons.assignment_ind_rounded, 'تسليم عهدة', () => context.go('/employees')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroMesh extends CustomPainter {
  const _HeroMesh();
  @override
  void paint(Canvas canvas, Size size) {
    final pts = <Offset>[];
    for (var i = 0; i < 18; i++) {
      pts.add(Offset(size.width * (0.35 + 0.65 * ((i * 37) % 100) / 100), size.height * (((i * 53) % 100) / 100)));
    }
    final line = Paint()
      ..color = const Color(0x2238BDF8)
      ..strokeWidth = 1;
    final dot = Paint()..color = const Color(0x5538BDF8);
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        if ((pts[i] - pts[j]).distance < 120) canvas.drawLine(pts[i], pts[j], line);
      }
      canvas.drawCircle(pts[i], 2.2, dot);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Insight extends StatelessWidget {
  const _Insight({required this.icon, required this.title, required this.value, required this.sub});
  final IconData icon;
  final String title;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 380,
    child: Card(
      child: ListTile(
        contentPadding: const EdgeInsets.all(14),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(gradient: AppColors.tile(AppColors.navy2), borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: Colors.white),
        ),
        title: Text(title, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy, fontSize: 15),
            ),
            Text(sub, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    ),
  );
}

class _LicenseRow extends StatelessWidget {
  const _LicenseRow(this.l);
  final License l;

  @override
  Widget build(BuildContext context) {
    final color = l.isUrgent ? AppColors.rose : AppColors.emerald;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(l.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              Pill(l.isExpired ? 'منتهي' : 'متبقي ${l.daysLeft} يوم', color: color),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: l.remainingRatio.clamp(0.04, 1.0),
              minHeight: 8,
              color: color,
              backgroundColor: AppColors.border,
            ),
          ),
        ],
      ),
    );
  }
}

class _AssetsChart extends StatelessWidget {
  const _AssetsChart({required this.devices});
  final List<Device> devices;

  @override
  Widget build(BuildContext context) {
    final types = DeviceType.values;
    final groups = <BarChartGroupData>[];
    for (var i = 0; i < types.length; i++) {
      final ofType = devices.where((d) => d.type == types[i]);
      final a = ofType.where((d) => d.assignedEmployeeId != null).length.toDouble();
      final w = ofType.where((d) => d.inWarehouse).length.toDouble();
      groups.add(
        BarChartGroupData(
          x: i,
          barsSpace: 4,
          barRods: [
            BarChartRodData(toY: a, color: AppColors.violet, width: 16, borderRadius: BorderRadius.circular(4)),
            BarChartRodData(toY: w, color: AppColors.sky, width: 16, borderRadius: BorderRadius.circular(4)),
          ],
        ),
      );
    }
    const short = ['شبكات', 'حواسيب', 'هواتف', 'طابعات', 'أخرى'];
    return Column(
      children: [
        Expanded(
          child: BarChart(
            BarChartData(
              barGroups: groups,
              gridData: const FlGridData(drawVerticalLine: false),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 28, interval: 1)),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    getTitlesWidget: (v, meta) => SideTitleWidget(
                      meta: meta,
                      child: Text(short[v.toInt()], style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [_Legend(AppColors.violet, 'بعهدة الموظفين'), SizedBox(width: 16), _Legend(AppColors.sky, 'بالمخزن')],
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.text);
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
      Flexible(
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

class _TicketsDonut extends StatelessWidget {
  const _TicketsDonut({required this.byCat});
  final Map<String, int> byCat;

  @override
  Widget build(BuildContext context) {
    const colors = [AppColors.sky, AppColors.violet, AppColors.amber, AppColors.emerald, AppColors.rose, AppColors.navy2, AppColors.muted];
    final entries = byCat.entries.toList();
    if (entries.isEmpty) return const EmptyState('لا توجد بلاغات');
    return Row(
      children: [
        Expanded(
          child: PieChart(
            PieChartData(
              centerSpaceRadius: 48,
              sectionsSpace: 2,
              sections: [
                for (var i = 0; i < entries.length; i++)
                  PieChartSectionData(
                    value: entries[i].value.toDouble(),
                    color: colors[i % colors.length],
                    title: '${entries[i].value}',
                    radius: 40,
                    titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < entries.length; i++)
                Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: _Legend(colors[i % colors.length], entries[i].key)),
            ],
          ),
        ),
      ],
    );
  }
}
