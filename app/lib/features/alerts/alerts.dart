import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di.dart';
import '../../core/theme/app_theme.dart';
import '../employees/custody.dart';
import '../employees/domain.dart';
import '../procurement/domain.dart';
import '../procurement/inquiry.dart';
import '../licenses/domain.dart';
import '../tickets/domain.dart';
import '../../core/i18n/text.dart';

enum AlertLevel { critical, warning, info }

class AppAlert {
  const AppAlert(this.level, this.icon, this.title, this.detail, this.route);
  final AlertLevel level;
  final IconData icon;
  final String title;
  final String detail;
  final String route;

  Color get color => switch (level) {
    AlertLevel.critical => AppColors.rose,
    AlertLevel.warning => AppColors.amber,
    AlertLevel.info => AppColors.sky,
  };
}

/// Everything that needs the IT team's attention, most urgent first:
/// expired / expiring licences, overdue and unassigned tickets, incomplete custody.
final alertsProvider = Provider<List<AppAlert>>((ref) {
  final licenses = ref.watch(licensesProvider).value ?? const <License>[];
  final tickets = ref.watch(ticketsProvider).value ?? const <Ticket>[];
  final employees = ref.watch(employeesProvider).value ?? const <Employee>[];
  final custody = ref.watch(custodyMapProvider);
  final out = <AppAlert>[];

  for (final l in [...licenses]..sort((a, b) => a.daysLeft.compareTo(b.daysLeft))) {
    if (l.isExpired) {
      out.add(AppAlert(AlertLevel.critical, Icons.event_busy, 'انتهى الترخيص: ${l.title}', 'منذ ${-l.daysLeft} يوم', '/licenses'));
    } else if (l.isUrgent) {
      out.add(
        AppAlert(
          AlertLevel.warning,
          Icons.timer_outlined,
          'يقترب انتهاء: ${l.title}',
          l.daysLeft == 0 ? 'ينتهي اليوم' : 'متبقٍ ${l.daysLeft} يوم',
          '/licenses',
        ),
      );
    }
  }
  for (final t in tickets.where((t) => t.isOverdue)) {
    out.add(
      AppAlert(AlertLevel.critical, Icons.alarm, 'بلاغ متأخر عن موعده: ${t.code}', '${t.categoryLabel} — ${t.employeeName}', '/tickets'),
    );
  }
  final unassigned = tickets.where((t) => t.isOpen && t.assignedTo == null).length;
  if (unassigned > 0) {
    out.add(AppAlert(AlertLevel.info, Icons.person_add_alt, '$unassigned بلاغ بدون فني مسؤول', 'أسندها من شاشة البلاغات', '/tickets'));
  }
  for (final e in employees) {
    final c = custody[e.id];
    if (c != null && !c.isEmpty && !c.complete) {
      out.add(AppAlert(AlertLevel.info, Icons.inventory_2_outlined, 'عهدة ناقصة: ${e.name}', c.statusText, '/employees/${e.id}'));
    }
  }
  final docs = ref.watch(clearanceDocsProvider).value ?? const <ClearanceDoc>[];
  final toApprove = docs.where((d) => d.status == ClearanceStatus.verified).length;
  final toCheck = docs.where((d) => d.status == ClearanceStatus.uploaded || d.status == ClearanceStatus.extracted).length;
  if (toApprove > 0) {
    out.add(
      AppAlert(
        AlertLevel.warning,
        Icons.verified_outlined,
        '$toApprove نموذج عهدة بانتظار الاعتماد',
        'راجعها واعتمدها لتحديث ملفات الموظفين',
        '/custody',
      ),
    );
  }
  if (toCheck > 0) {
    out.add(
      AppAlert(AlertLevel.info, Icons.fact_check_outlined, '$toCheck نموذج عهدة موقّع بانتظار التحقق', 'طابقها مع المطبوع', '/custody'),
    );
  }
  final me = ref.watch(sessionProvider);
  final requests = ref.watch(requestsProvider).value ?? const <ItRequest>[];
  final purchases = ref.watch(purchasesProvider).value ?? const <Purchase>[];
  final newReq = requests.where((r) => r.status == RequestStatus.submitted).length;
  if (newReq > 0 && (me?.canCode('requests.approve') ?? false)) {
    out.add(
      AppAlert(
        AlertLevel.warning,
        Icons.inbox_rounded,
        '$newReq طلب موظف بانتظار قرارك',
        'وافق أو ارفض من شاشة المشتريات والطلبات',
        '/procurement',
      ),
    );
  }
  final ready = requests.where((r) => r.status == RequestStatus.ready).length;
  if (ready > 0) {
    out.add(
      AppAlert(
        AlertLevel.info,
        Icons.local_shipping_outlined,
        '$ready طلب وصل وبانتظار التسليم للموظف',
        'سلّمه من شاشة المشتريات والطلبات',
        '/procurement',
      ),
    );
  }
  if (me?.canCode('procurement.write') ?? false) {
    final inquiries = ref.watch(inquiriesProvider).value ?? const <VendorInquiry>[];
    final replied = inquiries.where((q) => q.status == InquiryStatus.replied || q.status == InquiryStatus.available).length;
    final invoiced = inquiries.where((q) => q.status == InquiryStatus.invoiced).length;
    if (invoiced > 0) {
      out.add(
        AppAlert(
          AlertLevel.warning,
          Icons.receipt_long_rounded,
          '$invoiced فاتورة مورد وصلت عبر واتساب',
          'جهّز طلب الصرف وأرسله للحسابات',
          '/procurement',
        ),
      );
    }
    if (replied > 0) {
      out.add(
        AppAlert(AlertLevel.info, Icons.mark_chat_read_outlined, '$replied رد من الموردين', 'افتح الطلب لمتابعة الشراء', '/procurement'),
      );
    }
  }
  final toApprovePo = purchases.where((p) => p.status == PurchaseStatus.pending).length;
  if (toApprovePo > 0 && (me?.canCode('procurement.approve') ?? false)) {
    out.add(
      AppAlert(AlertLevel.warning, Icons.approval_rounded, '$toApprovePo أمر شراء بانتظار الاعتماد', 'راجعه واعتمده', '/procurement'),
    );
  }
  for (final p in purchases.where((p) => p.isLate)) {
    out.add(
      AppAlert(
        AlertLevel.warning,
        Icons.alarm_rounded,
        'أمر شراء متأخر: ${p.code}',
        '${p.title}${p.vendor.isEmpty ? '' : ' — ${p.vendor}'}',
        '/procurement',
      ),
    );
  }
  out.sort((a, b) => a.level.index.compareTo(b.level.index));
  return out;
});

/// Bell in the top bar with the number of critical + warning alerts.
class AlertsBell extends ConsumerWidget {
  const AlertsBell({super.key, this.light = false});
  final bool light;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(alertsProvider);
    final n = alerts.where((a) => a.level != AlertLevel.info).length;
    final icon = Icon(Icons.notifications_none_rounded, color: light ? Colors.white : AppColors.navy);
    return IconButton(
      tooltip: tr('التنبيهات'),
      icon: n > 0 ? Badge(label: Text('$n'), backgroundColor: AppColors.rose, child: icon) : icon,
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 560),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'التنبيهات',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: AlertsList(
                    alerts: alerts,
                    onOpen: (a) {
                      Navigator.pop(ctx);
                      context.go(a.route);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AlertsList extends StatelessWidget {
  const AlertsList({super.key, required this.alerts, required this.onOpen, this.limit});
  final List<AppAlert> alerts;
  final void Function(AppAlert) onOpen;
  final int? limit;

  @override
  Widget build(BuildContext context) {
    if (alerts.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.verified_rounded, color: AppColors.emerald),
            SizedBox(width: 8),
            Text(
              'لا توجد تنبيهات، كل شيء على ما يرام',
              style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.muted),
            ),
          ],
        ),
      );
    }
    final shown = limit == null ? alerts : alerts.take(limit!).toList();
    return ListView.separated(
      shrinkWrap: true,
      itemCount: shown.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final a = shown[i];
        return Material(
          color: a.color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onOpen(a),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: a.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                    child: Icon(a.icon, size: 18, color: a.color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.navy),
                        ),
                        Text(
                          a.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
