import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

/// Read-only audit trail. Managers see every entry; other roles see their own.
class AuditPage extends ConsumerStatefulWidget {
  const AuditPage({super.key});
  @override
  ConsumerState<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends ConsumerState<AuditPage> {
  String _q = '';
  List<AuditEntry>? _server;

  @override
  void initState() {
    super.initState();
    _loadServer();
  }

  Future<void> _loadServer() async {
    final c = ref.read(supabaseProvider);
    if (c == null) return;
    try {
      final rows = await c.from('audit_logs').select().order('id', ascending: false).limit(500);
      setState(
        () => _server = [
          for (final r in rows)
            AuditEntry(
              id: '${r['id']}',
              at: DateTime.parse(r['created_at'] as String).toLocal(),
              userName: '${r['actor_label'] ?? '-'}',
              role: '',
              action: _actionLabel(r['action'] as String),
              details: _details(r),
            ),
        ],
      );
    } catch (_) {
      /* offline: show local log */
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider);
    final local = (ref.watch(auditProvider).value ?? const <AuditEntry>[]);
    var list = _server ?? local;
    if (!(user?.can(Permission.viewFullAudit) ?? false)) {
      list = list.where((e) => e.userName == user?.name).toList();
    }
    list = list.where((e) => _q.isEmpty || '${e.action} ${e.details} ${e.userName}'.contains(_q)).toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final fmt = intl.DateFormat('yyyy/MM/dd HH:mm');

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'سجل التدقيق (Audit Log)',
          subtitle: _server != null ? 'من الخادم المركزي' : 'من هذا الجهاز',
          actions: [SearchField(hint: 'بحث في السجل', onChanged: (v) => setState(() => _q = v))],
        ),
        KpiRow([
          KpiCard(label: 'كل العمليات', value: '${list.length}', icon: Icons.history, color: AppColors.navy),
          KpiCard(
            label: 'اليوم',
            value: '${list.where((e) => DateUtils.isSameDay(e.at, DateTime.now())).length}',
            icon: Icons.today_outlined,
            color: AppColors.sky,
          ),
          KpiCard(
            label: 'كشف كلمات مرور',
            value: '${list.where((e) => e.action.contains('كشف')).length}',
            icon: Icons.key,
            color: AppColors.violet,
          ),
          KpiCard(
            label: 'محاولات مرفوضة',
            value: '${list.where((e) => e.action.contains('مرفوض')).length}',
            icon: Icons.gpp_bad_outlined,
            color: AppColors.rose,
          ),
        ]),
        if (list.isEmpty) const EmptyState('السجل فارغ'),
        for (final e in list.take(500))
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                e.action.contains('مرفوض') ? Icons.gpp_bad_outlined : (e.action.contains('كشف') ? Icons.key : Icons.history),
                color: e.action.contains('مرفوض') ? AppColors.rose : AppColors.navy,
              ),
              title: Text(e.action, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(e.details),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Pill('${e.userName} · ${e.role}', color: AppColors.navy),
                  Text(fmt.format(e.at), style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Server actions are codes such as ASSETS_UPDATE; app actions are already Arabic text.
String _actionLabel(String a) {
  const verbs = {'CREATE': 'إضافة', 'UPDATE': 'تعديل', 'DELETE': 'حذف'};
  const tables = {
    'ASSETS': 'جهاز',
    'EMPLOYEES': 'موظف',
    'SIM_CARDS': 'شريحة',
    'TICKETS': 'بلاغ',
    'LICENSES_CONTRACTS': 'ترخيص',
    'CLEARANCE_DOCS': 'نموذج عهدة',
    'CUSTODY_MOVEMENTS': 'حركة عهدة',
    'SITES': 'فرع',
    'IT_USERS': 'مستخدم',
    'VAULT_SECRETS': 'كلمة مرور',
    'NETWORK_DEVICES': 'جهاز شبكة',
    'SERVERS': 'سيرفر',
  };
  const special = {
    'VAULT_REVEAL': 'كشف باسويرد من الخزنة',
    'VAULT_REVEAL_DENIED': 'محاولة مرفوضة: كشف باسويرد',
    'VAULT_WRITE': 'حفظ كلمة مرور مشفرة',
    'USER_INVITE': 'دعوة مستخدم',
    'IMPORT_ROLLBACK': 'التراجع عن استيراد',
    'USER_PERMISSION_INSERT': 'منح/سحب صلاحية',
    'USER_PERMISSION_UPDATE': 'تعديل صلاحية',
    'USER_PERMISSION_DELETE': 'إعادة صلاحية للافتراضي',
  };
  if (special.containsKey(a)) return special[a]!;
  final i = a.lastIndexOf('_');
  if (i > 0 && verbs.containsKey(a.substring(i + 1)) && tables.containsKey(a.substring(0, i))) {
    return '${verbs[a.substring(i + 1)]} ${tables[a.substring(0, i)]}';
  }
  return a;
}

String _details(Map<String, dynamic> r) {
  final d = Map<String, dynamic>.from((r['details_json'] ?? const {}) as Map);
  if (d['text'] is String) return d['text'] as String;
  return [if (r['target_table'] != null) '${r['target_table']}', ...d.entries.map((e) => '${e.key}: ${e.value}')].join(' • ');
}
