import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'domain.dart';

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
      final rows = await c.from('audit_logs').select().order('at', ascending: false).limit(500);
      setState(() => _server = [
            for (final r in rows)
              AuditEntry(
                id: '${r['id']}',
                at: DateTime.parse(r['at'] as String).toLocal(),
                userName: '${r['user_id'] ?? '-'}'.substring(0, 8),
                role: AppRole.parse(r['user_role'] as String?).title,
                action: r['action'] as String,
                details: (r['details'] ?? '') as String,
              ),
          ]);
    } catch (_) {/* offline: show local log */}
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

    return ListView(padding: const EdgeInsets.all(20), children: [
      PageHeader(
        title: 'سجل التدقيق (Audit Log)',
        subtitle: _server != null ? 'من الخادم المركزي' : 'من هذا الجهاز',
        actions: [SearchField(hint: 'بحث في السجل', onChanged: (v) => setState(() => _q = v))],
      ),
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
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Pill('${e.userName} · ${e.role}', color: AppColors.navy),
              Text(fmt.format(e.at), style: const TextStyle(fontSize: 10, color: AppColors.muted)),
            ]),
          ),
        ),
    ]);
  }
}
