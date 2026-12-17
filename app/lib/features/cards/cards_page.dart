import 'dart:typed_data';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/io/stored_files.dart';
import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../employees/badge_label.dart' show showScanEmployee;
import '../employees/domain.dart';
import 'application.dart';
import 'card_pdf.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

final _d = intl.DateFormat('yyyy/MM/dd');

/// Employee cards: issued cards and the templates / settings they print with.
class CardsPage extends ConsumerStatefulWidget {
  const CardsPage({super.key});
  @override
  ConsumerState<CardsPage> createState() => _CardsPageState();
}

class _CardsPageState extends ConsumerState<CardsPage> {
  int _tab = 0;
  String _status = 'active';
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(sessionProvider);
    final canIssue = me?.canCode('employees.write') ?? false;
    final canSettings = me?.canCode('settings.manage') ?? false;
    final cards = ref.watch(employeeCardsProvider).value ?? const <EmployeeCard>[];
    final templates = ref.watch(cardTemplatesProvider).value ?? const <CardTemplate>[];
    final emps = {for (final e in ref.watch(employeesProvider).value ?? const <Employee>[]) e.id: e};
    final tplName = {for (final t in templates) t.id: t.name};

    final active = cards.where((c) => c.status == CardStatus.active).toList();
    final expiring = active.where((c) => (c.daysLeft ?? 999) >= 0 && (c.daysLeft ?? 999) <= 30).length;
    final expired = active.where((c) => c.isExpired).length;
    final lost = cards.where((c) => c.status == CardStatus.lost || c.status == CardStatus.revoked).length;

    final list = cards.where((c) {
      final ok = switch (_status) {
        'ALL' => true,
        'expiring' => c.status == CardStatus.active && (c.daysLeft ?? 999) <= 30,
        _ => c.status.db == _status,
      };
      if (!ok) return false;
      if (_q.isEmpty) return true;
      final e = emps[c.employeeId];
      return '${e?.name} ${e?.code} ${c.number}'.toLowerCase().contains(_q.toLowerCase());
    }).toList()..sort((a, b) => b.issuedAt.compareTo(a.issuedAt));

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'البطاقات',
          subtitle: 'إصدار بطاقات الموظفين وطباعتها، وقوالب البطاقات وإعداداتها',
          actions: [
            OutlinedButton.icon(
              onPressed: () => showScanEmployee(context),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('قراءة بطاقة'),
            ),
            if (canIssue)
              FilledButton.icon(
                onPressed: () => openIssueCard(context),
                icon: const Icon(Icons.add_card),
                label: const Text('إصدار بطاقة'),
              ),
          ],
        ),
        KpiRow([
          KpiCard(
            label: 'بطاقات سارية',
            value: '${active.length - expired}',
            icon: Icons.badge_outlined,
            color: AppColors.emerald,
            onTap: () => setState(() {
              _tab = 0;
              _status = 'active';
            }),
          ),
          KpiCard(
            label: 'تنتهي خلال 30 يوماً',
            value: '$expiring',
            icon: Icons.event_busy_outlined,
            color: AppColors.amber,
            onTap: () => setState(() {
              _tab = 0;
              _status = 'expiring';
            }),
          ),
          KpiCard(label: 'منتهية الصلاحية', value: '$expired', icon: Icons.timer_off_outlined, color: AppColors.rose),
          KpiCard(
            label: 'مفقودة أو ملغاة',
            value: '$lost',
            icon: Icons.report_gmailerrorred_outlined,
            color: AppColors.navy2,
            onTap: () => setState(() {
              _tab = 0;
              _status = 'lost';
            }),
          ),
        ]),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<int>(
            segments: [
              const ButtonSegment(value: 0, label: Text('البطاقات المصدرة'), icon: Icon(Icons.credit_card)),
              ButtonSegment(
                value: 1,
                label: Text('القوالب والإعدادات (${templates.where((t) => t.active).length})'),
                icon: const Icon(Icons.design_services_outlined),
              ),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
        ),
        const SizedBox(height: 14),
        if (_tab == 0) ...[
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: tr('بحث بالاسم أو الرقم')),
                  onChanged: (v) => setState(() => _q = v.trim()),
                ),
              ),
              Select<String>(
                value: _status,
                items: {
                  'active': 'السارية',
                  'expiring': 'تنتهي قريباً',
                  'ALL': 'كل البطاقات',
                  for (final s in CardStatus.values.where((s) => s != CardStatus.active)) s.db: s.label,
                },
                onChanged: (v) => setState(() => _status = v),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (list.isEmpty)
            EmptyState(templates.isEmpty ? 'أنشئ قالب البطاقة أولاً من "القوالب والإعدادات"، ثم أصدر البطاقات' : 'لا توجد بطاقات')
          else
            for (final c in list)
              _CardRow(card: c, employee: emps[c.employeeId], template: tplName[c.templateId] ?? '', canIssue: canIssue),
        ] else
          _Templates(templates: templates.where((t) => t.active).toList(), canEdit: canSettings),
      ],
    );
  }
}

class _CardRow extends ConsumerWidget {
  const _CardRow({required this.card, required this.employee, required this.template, required this.canIssue});
  final EmployeeCard card;
  final Employee? employee;
  final String template;
  final bool canIssue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.read(cardActionsProvider);
    final left = card.daysLeft;
    final pills = <Widget>[
      Pill(card.status.label, color: card.status.color),
      if (card.status == CardStatus.active && card.isExpired) const Pill('منتهية', color: AppColors.rose, icon: Icons.timer_off_outlined),
      if (card.status == CardStatus.active && !card.isExpired && left != null && left <= 30)
        Pill('تنتهي بعد $left يوماً', color: AppColors.amber, icon: Icons.schedule),
      if (card.printedCount > 0) Pill('طُبعت ${card.printedCount}', color: AppColors.muted, icon: Icons.print_outlined),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _Photo(card.photoKey),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      employee?.name ?? 'موظف غير موجود',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                    ),
                    Text(
                      [
                        '\u2066${card.number ?? ''}\u2069',
                        template,
                        card.reason.label,
                        'صدرت ${_d.format(card.issuedAt.toLocal())}',
                        if (card.expiresAt != null) 'حتى ${_d.format(card.expiresAt!)}',
                      ].where((x) => x.trim().isNotEmpty).join(' • '),
                      style: const TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    if (card.statusReason.isNotEmpty) Text(card.statusReason, style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: pills),
                  ],
                ),
              ),
            ],
          ),
          if (card.status == CardStatus.active && employee != null)
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: () => printCards(context, ref, [card]),
                  icon: const Icon(Icons.print, size: 18),
                  label: const Text('طباعة'),
                ),
                if (canIssue) ...[
                  OutlinedButton.icon(
                    onPressed: () => openIssueCard(
                      context,
                      employee: employee,
                      reason: card.isExpired || (left ?? 999) <= 30 ? CardReason.renewal : CardReason.damaged,
                    ),
                    icon: const Icon(Icons.autorenew, size: 18),
                    label: const Text('تجديد / بدل'),
                  ),
                  PopupMenuButton<CardStatus>(
                    tooltip: tr('حالة البطاقة'),
                    onSelected: (s) async {
                      final reason = await askText(
                        context,
                        title: '${s.label}: ${card.number}',
                        label: s == CardStatus.returned ? 'ملاحظة (اختياري)' : 'السبب',
                      );
                      if (reason == null || !context.mounted) return;
                      await runAction(context, () => a.setStatus(card, s, reason: reason), success: 'سُجلت البطاقة ${s.label}');
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: CardStatus.lost, child: Text('تسجيلها مفقودة')),
                      PopupMenuItem(value: CardStatus.returned, child: Text('استلامها (إعادة البطاقة)')),
                      PopupMenuItem(
                        value: CardStatus.revoked,
                        child: Text('إلغاؤها', style: TextStyle(color: AppColors.rose)),
                      ),
                    ],
                    child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.more_vert)),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _Photo extends ConsumerWidget {
  const _Photo(this.photoKey, {this.size = 48});
  final String? photoKey;
  final double size;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = photoKey == null ? null : ref.watch(storedFileProvider(photoKey!)).value;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: size * 0.8,
        height: size,
        color: AppColors.surface,
        child: bytes == null ? const Icon(Icons.person, color: AppColors.muted) : Image.memory(bytes, fit: BoxFit.cover),
      ),
    );
  }
}

/// A short line of text from the person (null when cancelled).
Future<String?> askText(BuildContext context, {required String title, required String label}) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: InputDecoration(labelText: tr(label)),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('تأكيد')),
      ],
    ),
  );
}

/// Choose how to print, then print (each card front and back).
Future<void> printCards(BuildContext context, WidgetRef ref, List<EmployeeCard> cards) async {
  final sheet = await showDialog<CardSheet>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('طريقة الطباعة'),
      children: [
        for (final s in CardSheet.values)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, s),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(s.label)),
          ),
      ],
    ),
  );
  if (sheet == null || !context.mounted) return;
  final bytes = await runAction(context, () => ref.read(cardActionsProvider).print(cards, sheet: sheet));
  if (bytes == null) return;
  await Printing.layoutPdf(
    onLayout: (_) async => bytes,
    name: 'بطاقات.pdf',
    format: sheet == CardSheet.a4 ? PdfPageFormat.a4 : PdfPageFormat.standard,
  );
}

// ───────────────────────── issuing ─────────────────────────

Future<void> openIssueCard(BuildContext context, {Employee? employee, CardReason reason = CardReason.newCard}) => showAdaptiveForm<void>(
  context,
  title: 'إصدار بطاقة موظف',
  builder: (_) => _IssueForm(employee: employee, reason: reason),
);

class _IssueForm extends ConsumerStatefulWidget {
  const _IssueForm({this.employee, required this.reason});
  final Employee? employee;
  final CardReason reason;
  @override
  ConsumerState<_IssueForm> createState() => _IssueFormState();
}

class _IssueFormState extends ConsumerState<_IssueForm> {
  late Employee? _employee = widget.employee;
  late CardReason _reason = widget.reason;
  CardTemplate? _template;
  (String, Uint8List)? _photo;
  final _notes = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final a = ref.read(cardActionsProvider);
    final templates = a.templates();
    _template ??= templates.firstOrNull;
    final emps = (ref.watch(employeesProvider).value ?? const <Employee>[]).where((e) => e.status != EmploymentStatus.resigned).toList()
      ..sort((x, y) => x.name.compareTo(y.name));
    if (templates.isEmpty) {
      return const EmptyState('لا يوجد قالب بطاقة. أنشئه من صفحة البطاقات ← القوالب والإعدادات');
    }
    final existing = _employee == null ? null : a.activeCard(_employee!.id, _template?.id);
    final lastPhoto = _employee == null ? null : a.lastPhotoKey(_employee!.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Autocomplete<Employee>(
          initialValue: TextEditingValue(text: _employee?.name ?? ''),
          optionsBuilder: (v) {
            final q = v.text.trim().toLowerCase();
            return emps.where((e) => q.isEmpty || '${e.name} ${e.code ?? ''}'.toLowerCase().contains(q)).take(30);
          },
          displayStringForOption: (e) => e.name,
          onSelected: (e) => setState(() => _employee = e),
          fieldViewBuilder: (context, c, f, onSubmit) => TextField(
            controller: c,
            focusNode: f,
            decoration: InputDecoration(labelText: tr('الموظف'), prefixIcon: Icon(Icons.person_search)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Select<String>(
                label: 'القالب',
                width: null,
                value: _template!.id,
                items: {for (final t in templates) t.id: t.name},
                onChanged: (v) => setState(() => _template = templates.firstWhere((t) => t.id == v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Select<CardReason>(
                label: 'السبب',
                width: null,
                value: _reason,
                items: {for (final r in CardReason.values) r: r.label},
                onChanged: (v) => setState(() => _reason = v),
              ),
            ),
          ],
        ),
        if (existing != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'للموظف بطاقة سارية ${existing.number ?? ''}: ستُستبدل بالبطاقة الجديدة.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.amber),
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            _photo != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(_photo!.$2, width: 48, height: 60, fit: BoxFit.cover),
                  )
                : _Photo(lastPhoto, size: 60),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final f = await pickBytes(const ['jpg', 'jpeg', 'png'], title: 'صورة الموظف');
                  if (f != null) setState(() => _photo = f);
                },
                icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(_photo != null || lastPhoto != null ? 'تغيير الصورة' : 'إضافة صورة الموظف'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _notes,
          decoration: InputDecoration(labelText: tr('ملاحظات (اختياري)')),
        ),
        if (_employee != null) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 260,
            child: PdfPreview(
              key: ValueKey('${_employee!.id}${_template!.id}${_photo?.$1}'),
              build: (_) async {
                final draft = EmployeeCard(
                  id: newId(),
                  number: 'CARD-${DateTime.now().year}-•••••',
                  employeeId: _employee!.id,
                  templateId: _template!.id,
                  photoKey: lastPhoto,
                  issuedAt: DateTime.now(),
                  expiresAt: DateTime(DateTime.now().year, DateTime.now().month + _template!.validityMonths, DateTime.now().day),
                );
                final r = await a.renderData(draft, template: _template, employee: _employee);
                return buildCardsPdf([
                  CardRender(template: r.template, employee: r.employee, card: draft, photo: _photo?.$2 ?? r.photo, logo: r.logo),
                ]);
              },
              useActions: false,
              canChangeOrientation: false,
              canChangePageFormat: false,
              canDebug: false,
              scrollViewDecoration: const BoxDecoration(color: Color(0xFFE9EEF5)),
            ),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          icon: const Icon(Icons.add_card),
          label: const Padding(padding: EdgeInsets.all(8), child: Text('إصدار ثم طباعة')),
          onPressed: () async {
            final card = await runAction(context, () async {
              if (_employee == null) throw StateError('اختر الموظف');
              return a.issue(
                _employee!,
                _template!,
                reason: _reason,
                photo: _photo?.$2,
                photoName: _photo?.$1 ?? 'photo.jpg',
                notes: _notes.text,
              );
            }, success: 'صدرت البطاقة');
            if (card == null || !context.mounted) return;
            Navigator.pop(context);
            await printCards(context, ref, [card]);
          },
        ),
      ],
    );
  }
}

// ───────────────────────── templates ─────────────────────────

class _Templates extends ConsumerWidget {
  const _Templates({required this.templates, required this.canEdit});
  final List<CardTemplate> templates;
  final bool canEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (canEdit)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: () => openTemplateForm(context),
            icon: const Icon(Icons.add),
            label: Text(templates.isEmpty ? 'إنشاء قالب البطاقة' : 'قالب جديد'),
          ),
        ),
      const SizedBox(height: 12),
      if (templates.isEmpty) const EmptyState('لا توجد قوالب بعد'),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final t in templates)
            InkWell(
              onTap: canEdit ? () => openTemplateForm(context, existing: t) : null,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 280,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 54,
                      color: hexColor(t.primary),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(t.landscape ? Icons.crop_landscape : Icons.crop_portrait, color: hexColor(t.accent)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t.name,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                            ),
                          ),
                          if (t.isDefault) const Pill('الافتراضي', color: AppColors.emerald),
                        ],
                      ),
                    ),
                    Container(height: 6, color: hexColor(t.accent)),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        [
                          t.type.label,
                          t.landscape ? 'أفقية' : 'عمودية',
                          'صلاحية ${t.validityMonths} شهراً',
                          if (t.showQr) 'رمز QR',
                          if (t.company.isNotEmpty) OrgData.label('company', t.company),
                          'الحقول: ${t.fields.map((f) => f.label).join('، ')}',
                        ].join(' • '),
                        style: const TextStyle(fontSize: 12, color: AppColors.muted),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ],
  );
}

Future<void> openTemplateForm(BuildContext context, {CardTemplate? existing}) => showAdaptiveForm<void>(
  context,
  title: existing == null ? 'قالب بطاقة جديد' : 'قالب: ${existing.name}',
  builder: (_) => _TemplateForm(existing: existing),
);

class _TemplateForm extends ConsumerStatefulWidget {
  const _TemplateForm({this.existing});
  final CardTemplate? existing;
  @override
  ConsumerState<_TemplateForm> createState() => _TemplateFormState();
}

class _TemplateFormState extends ConsumerState<_TemplateForm> {
  late CardTemplate _t = widget.existing ?? CardTemplate(id: newId(), name: 'بطاقة موظف', title: 'بطاقة هوية وظيفية', isDefault: true);
  late final _name = TextEditingController(text: _t.name);
  late final _title = TextEditingController(text: _t.title);
  late final _back = TextEditingController(text: _t.backText);
  (String, Uint8List)? _logo;

  CardTemplate get _current => _t.copyWith(name: _name.text, title: _title.text, backText: _back.text);

  Widget _colors(String label, String value, ValueChanged<String> onPick) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final c in [...cardColors, '#38BDF8', '#FBBF24', '#F472B6'])
            InkWell(
              onTap: () => onPick(c),
              customBorder: const CircleBorder(),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: hexColor(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: value.toUpperCase() == c ? AppColors.sky : AppColors.border,
                    width: value.toUpperCase() == c ? 3 : 1,
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final companies = OrgData.options('company');
    final a = ref.read(cardActionsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _name,
                decoration: InputDecoration(labelText: tr('اسم القالب')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Select<CardType>(
                label: 'نوع البطاقة',
                width: null,
                value: _t.type,
                items: {for (final x in CardType.values) x: x.label},
                onChanged: (v) => setState(() => _t = _t.copyWith(type: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Select<String>(
                label: 'الشركة على البطاقة',
                width: null,
                value: companies.containsKey(_t.company) ? _t.company : '',
                items: {'': 'شركة الموظف (أو اسم الجهة)', ...companies},
                onChanged: (v) => setState(() => _t = _t.copyWith(company: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _title,
                decoration: InputDecoration(labelText: tr('العنوان تحت اسم الشركة'), hintText: tr('بطاقة هوية وظيفية')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('عمودية'), icon: Icon(Icons.crop_portrait)),
            ButtonSegment(value: true, label: Text('أفقية'), icon: Icon(Icons.crop_landscape)),
          ],
          selected: {_t.landscape},
          onSelectionChanged: (v) => setState(() => _t = _t.copyWith(landscape: v.first)),
        ),
        const SizedBox(height: 12),
        _colors('اللون الأساسي', _t.primary, (c) => setState(() => _t = _t.copyWith(primary: c))),
        const SizedBox(height: 10),
        _colors('اللون الثانوي', _t.accent, (c) => setState(() => _t = _t.copyWith(accent: c))),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () async {
            final f = await pickBytes(const ['png', 'jpg', 'jpeg'], title: 'شعار الشركة');
            if (f != null) setState(() => _logo = f);
          },
          icon: const Icon(Icons.image_outlined),
          label: Text(_logo != null ? 'الشعار: ${_logo!.$1}' : (_t.logoKey != null ? 'تغيير الشعار' : 'إضافة الشعار (اختياري)')),
        ),
        const SizedBox(height: 12),
        const Text('الحقول على وجه البطاقة', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final f in CardField.values)
              FilterChip(
                label: Text(f.label),
                selected: _t.shows(f),
                onSelected: f == CardField.name
                    ? null
                    : (on) => setState(
                        () => _t = _t.copyWith(
                          fields: [
                            for (final x in CardField.values)
                              if (x == f ? on : _t.shows(x)) x,
                          ],
                        ),
                      ),
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _t.showQr,
          onChanged: (v) => setState(() => _t = _t.copyWith(showQr: v)),
          title: const Text('رمز QR على البطاقة'),
          subtitle: const Text('يُقرأ من البرنامج ويفتح ملف الموظف كاملاً', style: TextStyle(fontSize: 12)),
        ),
        Row(
          children: [
            const Text('مدة الصلاحية'),
            const SizedBox(width: 12),
            Expanded(
              child: Select<int>(
                width: null,
                value: _t.validityMonths,
                items: {
                  for (final m in const [6, 12, 24, 36, 48, 60]) m: '$m شهراً',
                  if (![6, 12, 24, 36, 48, 60].contains(_t.validityMonths)) _t.validityMonths: '${_t.validityMonths} شهراً',
                },
                onChanged: (v) => setState(() => _t = _t.copyWith(validityMonths: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _back,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: tr('نص ظهر البطاقة (اختياري)'),
            hintText: tr('هذه البطاقة ملك الشركة… في حال العثور عليها يرجى إعادتها إلى…'),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _t.isDefault,
          onChanged: (v) => setState(() => _t = _t.copyWith(isDefault: v ?? false)),
          title: const Text('القالب الافتراضي عند الإصدار'),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (widget.existing != null)
              TextButton(
                onPressed: () async {
                  final ok = await runAction(context, () async {
                    await a.deleteTemplate(widget.existing!);
                    return true;
                  }, success: 'حُذف القالب');
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
                child: const Text('حذف القالب', style: TextStyle(color: AppColors.rose)),
              ),
            const Spacer(),
            FilledButton.icon(
              onPressed: () async {
                final ok = await runAction(context, () async {
                  await a.saveTemplate(_current, logo: _logo?.$2, logoName: _logo?.$1 ?? 'logo.png');
                  return true;
                }, success: 'حُفظ القالب');
                if (ok == true && context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.save_outlined),
              label: const Text('حفظ القالب'),
            ),
          ],
        ),
      ],
    );
  }
}
