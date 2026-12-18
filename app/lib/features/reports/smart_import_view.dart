import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/branches.dart';
import '../../core/i18n/text.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'data_io.dart';
import 'smart_import.dart';

/// Review of a smart import: what each sheet holds, which column goes where,
/// which rows are kept or left out, then import into the right places.
class SmartImportView extends ConsumerStatefulWidget {
  const SmartImportView({super.key, required this.file, required this.sheets});
  final String file;
  final List<SmartSheet> sheets;

  @override
  ConsumerState<SmartImportView> createState() => _SmartImportViewState();
}

class _SmartImportViewState extends ConsumerState<SmartImportView> {
  late String _branch = Branches.first;
  bool _busy = false;
  int _rev = 0;

  Set<String> get _fileEmployees => {for (final s in widget.sheets) ...DataIo.employeeKeys(s)};

  Map<SmartSheet, ImportPreview> _previews() {
    final io = ref.read(dataIoProvider);
    final also = _fileEmployees;
    return {
      for (final s in widget.sheets)
        if (s.set != null) s: io.smartPreview(widget.file, s, defaultBranch: _branch, alsoEmployees: also),
    };
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    final io = ref.read(dataIoProvider);
    var n = 0;
    // Employees first, so devices and SIMs in the same file find their holder.
    final order = [...widget.sheets.where((s) => s.set == DataSet.employees), ...widget.sheets.where((s) => s.set != DataSet.employees)];
    for (final s in order) {
      if (s.set == null) continue;
      io.rememberMapping(s);
      final p = io.smartPreview(widget.file, s, defaultBranch: _branch);
      if (p.valid == 0 || !mounted) continue;
      n += await runAction(context, () => io.commit(p)) ?? 0;
    }
    if (!mounted) return;
    Navigator.pop(context, n);
    showToast(context, 'تم استيراد $n صف');
  }

  @override
  Widget build(BuildContext context) {
    final previews = _previews();
    final total = previews.values.fold<int>(0, (a, p) => a + p.valid);
    final branches = {for (final c in Branches.codes) c: Branches.label(c)};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'تعرّف البرنامج على الأعمدة ونوع البيانات في كل ورقة، وأبقى فقط الصفوف المناسبة للتطبيق. راجع الربط وغيّره إن لزم، ثم استورد.',
          style: TextStyle(fontSize: 12.5, color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        if (branches.isNotEmpty)
          Select<String>(
            label: 'الفرع الافتراضي (للصفوف بدون فرع معروف)',
            width: null,
            value: branches.containsKey(_branch) ? _branch : branches.keys.first,
            items: branches,
            onChanged: (v) => setState(() => _branch = v),
          ),
        const SizedBox(height: 12),
        for (final s in widget.sheets) ...[_sheetCard(s, previews[s]), const SizedBox(height: 12)],
        FilledButton.icon(
          icon: const Icon(Icons.download_done_rounded),
          label: Text('استيراد $total صف إلى أماكنها'),
          onPressed: _busy || total == 0 ? null : _import,
        ),
      ],
    );
  }

  Widget _sheetCard(SmartSheet s, ImportPreview? p) {
    final setItems = <String, String>{'': 'تجاهل هذه الورقة', for (final d in DataSet.values.where((d) => d.importable)) d.name: d.label};
    final kept = p?.rows.length ?? 0;
    final skipped = p?.skipped ?? const <SkippedRow>[];
    final errors = p?.rows.where((r) => !r.ok).toList() ?? const <ImportRow>[];
    final noted = p?.rows.where((r) => r.ok && r.notes.isNotEmpty).toList() ?? const <ImportRow>[];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Icon(Icons.table_chart_outlined, color: AppColors.navy),
                Text(
                  s.name,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.navy),
                ),
                Pill('${s.rows.length} صف في الملف', color: AppColors.muted),
                if (s.set == null) const Pill('لا تناسب التطبيق', color: AppColors.amber, icon: Icons.block_rounded),
              ],
            ),
            const SizedBox(height: 10),
            Select<String>(
              key: ValueKey('set-${s.name}-$_rev'),
              label: 'نوع البيانات',
              width: null,
              value: s.set?.name ?? '',
              items: setItems,
              onChanged: (v) => setState(() {
                s.set = v.isEmpty ? null : DataSet.values.byName(v);
                if (s.set != null) {
                  final (m, _) = SmartImport.mappingFor(s, s.set!);
                  s.mapping
                    ..clear()
                    ..addAll(m);
                }
                _rev++;
              }),
            ),
            if (p != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Pill('${p.rows.where((r) => r.ok && !r.updates).length} جديد', color: AppColors.emerald),
                  Pill('${p.rows.where((r) => r.ok && r.updates).length} تحديث', color: AppColors.sky),
                  if (skipped.isNotEmpty) Pill('${skipped.length} صف لا يناسب التطبيق (لن يُستورد)', color: AppColors.amber),
                  if (errors.isNotEmpty) Pill('${errors.length} به أخطاء', color: AppColors.rose),
                  if (kept == 0) const Pill('لا توجد صفوف مناسبة', color: AppColors.rose),
                ],
              ),
              for (final r in skipped.take(4))
                Text('سطر ${r.line}: ${r.reason}', style: const TextStyle(fontSize: 12, color: AppColors.amber)),
              if (skipped.length > 4)
                Text('… و${skipped.length - 4} صفوف أخرى', style: const TextStyle(fontSize: 12, color: AppColors.amber)),
              for (final r in errors.take(4))
                Text('سطر ${r.line}: ${r.errors.join('، ')}', style: const TextStyle(fontSize: 12, color: AppColors.rose)),
              for (final r in noted.take(3))
                Text('سطر ${r.line}: ${r.notes.join('، ')}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 6),
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'ربط الأعمدة (${s.mapping.values.whereType<String>().length} من ${s.headers.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  children: [for (var c = 0; c < s.headers.length; c++) _columnRow(s, c)],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _columnRow(SmartSheet s, int c) {
    final fields = {'': '— تجاهل العمود —', for (final f in smartFields[s.set]!) f.header: f.header};
    final samples = s.samples(c).join('، ');
    final header = s.headers[c].isEmpty ? 'عمود ${c + 1}' : s.headers[c];
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          header,
          style: const TextStyle(fontWeight: FontWeight.w700),
          overflow: TextOverflow.ellipsis,
        ),
        if (samples.isNotEmpty)
          Text(
            samples,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
      ],
    );
    final pick = Select<String>(
      key: ValueKey('map-${s.name}-$c-$_rev'),
      width: null,
      value: s.mapping[c] ?? '',
      items: fields,
      onChanged: (v) => setState(() => s.mapping[c] = v.isEmpty ? null : v),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 420
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 4), pick])
            : Row(
                children: [
                  Expanded(child: name),
                  const Icon(Icons.arrow_forward_rounded, size: 16, color: AppColors.muted),
                  const SizedBox(width: 8),
                  Expanded(child: pick),
                ],
              ),
      ),
    );
  }
}
