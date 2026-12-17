import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/org/org_data.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../core/i18n/text.dart';

/// Add, rename or remove branches. Opened from the branch menu in the top
/// bar and from Settings. Codes are generated; people only type names.
Future<void> showBranchesManager(BuildContext context, WidgetRef ref) async {
  final u = ref.read(sessionProvider);
  if (u == null || !u.canCode('settings.manage')) {
    showToast(context, 'إدارة الفروع متاحة لمن يملك صلاحية إدارة إعدادات الجهة', error: true);
    return;
  }
  await showAdaptiveForm<void>(context, title: 'الفروع', builder: (_) => const _BranchesForm());
}

class _Row {
  _Row(this.code, String name) : name = TextEditingController(text: name);
  final String? code; // null for a new branch
  final TextEditingController name;
}

class _BranchesForm extends ConsumerStatefulWidget {
  const _BranchesForm();
  @override
  ConsumerState<_BranchesForm> createState() => _BranchesFormState();
}

class _BranchesFormState extends ConsumerState<_BranchesForm> {
  late final List<_Row> _rows = [for (final e in OrgSettings.branches.entries) _Row(e.key, e.value)];

  @override
  void dispose() {
    for (final r in _rows) {
      r.name.dispose();
    }
    super.dispose();
  }

  /// Records (devices, employees, SIMs, tickets) that point at a branch.
  int _usage(String code) {
    final id = OrgData.siteIdOf(code);
    if (id == null) return 0;
    final store = ref.read(storeProvider);
    var n = 0;
    for (final t in const ['assets', 'employees', 'sim_cards', 'tickets']) {
      n += store.all(t).where((r) => r['deleted_at'] == null && r['site_id'] == id).length;
    }
    return n;
  }

  String _newCode(Set<String> used) {
    var i = 1;
    while (used.contains('BR$i')) {
      i++;
    }
    return 'BR$i';
  }

  Future<void> _save() async {
    final out = <String, String>{};
    final used = {
      for (final r in _rows)
        if (r.code != null) r.code!,
    };
    for (final r in _rows) {
      final name = r.name.text.trim();
      if (name.isEmpty) continue;
      final code = r.code ?? _newCode(used);
      used.add(code);
      out[code] = name;
    }
    if (out.isEmpty) {
      showToast(context, 'أضف فرعاً واحداً على الأقل', error: true);
      return;
    }
    final names = out.values.toList();
    if (names.toSet().length != names.length) {
      showToast(context, 'يوجد فرعان بنفس الاسم', error: true);
      return;
    }
    OrgData.saveSites(out);
    ref.read(orgVersionProvider.notifier).bump();
    ref.read(syncProvider.notifier).syncNow();
    await ref.read(auditServiceProvider).log(ref.read(sessionProvider), 'تحديث الفروع', names.join('، '));
    if (mounted) {
      Navigator.pop(context);
      showToast(context, 'تم حفظ الفروع');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'الفروع تظهر في قائمة التصفية أعلى البرنامج، وتُربط بها الأجهزة والموظفون والشرائح والبلاغات، ويمكن قصر صلاحية أي موظف IT على فروع معينة.',
          style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.6),
        ),
        const SizedBox(height: 12),
        for (final (i, r) in _rows.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: AppColors.sky.withValues(alpha: 0.12),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(color: AppColors.sky, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: r.name,
                    autofocus: r.code == null,
                    decoration: InputDecoration(
                      hintText: tr('اسم الفرع، مثل: فرع الخرطوم'),
                      helperText: trn(r.code == null ? null : 'الرمز: ${r.code}'),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('حذف الفرع'),
                  icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                  onPressed: () {
                    final n = r.code == null ? 0 : _usage(r.code!);
                    if (n > 0) {
                      showToast(context, 'لا يمكن حذف هذا الفرع: مرتبط به $n سجل. انقلها إلى فرع آخر أولاً', error: true);
                      return;
                    }
                    setState(() => _rows.remove(r));
                  },
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => setState(() => _rows.add(_Row(null, ''))),
          icon: const Icon(Icons.add_location_alt_outlined),
          label: const Text('إضافة فرع'),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_outlined), label: const Text('حفظ الفروع')),
      ],
    );
  }
}
