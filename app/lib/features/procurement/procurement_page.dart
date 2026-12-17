import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import 'application.dart';
import 'domain.dart';
import 'inquiries_panel.dart';
import 'inquiry.dart';
import 'signers.dart';
import 'vendor.dart';
import '../../core/i18n/text.dart';

final _date = intl.DateFormat('yyyy/MM/dd');
final _money = intl.NumberFormat('#,##0.##');

String money(double v, [String currency = '']) => '${_money.format(v)}${currency.isEmpty ? '' : ' $currency'}';

Color _prioColor(String p) => switch (p) {
  'critical' => AppColors.rose,
  'high' => AppColors.amber,
  'low' => AppColors.muted,
  _ => AppColors.sky,
};

/// "المشتريات والطلبات": what employees ask IT for, and what the department buys.
class ProcurementPage extends ConsumerStatefulWidget {
  const ProcurementPage({super.key, this.initialTab = 0});
  final int initialTab;
  @override
  ConsumerState<ProcurementPage> createState() => _ProcurementPageState();
}

class _ProcurementPageState extends ConsumerState<ProcurementPage> {
  late int _tab = widget.initialTab;
  String _reqStatus = 'open';
  String _poStatus = 'open';
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(sessionProvider);
    final branch = ref.watch(branchFilterProvider);
    final employees = ref.watch(employeeNamesProvider);
    final requests = (ref.watch(requestsProvider).value ?? const <ItRequest>[]).where((r) => inBranch(branch, r.branch)).toList();
    final purchases = (ref.watch(purchasesProvider).value ?? const <Purchase>[]).where((p) => inBranch(branch, p.branch)).toList();
    final canReq = me?.canCode('requests.write') ?? false;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final canPo = me?.canCode('procurement.write') ?? false;
    final waiting = requests
        .where((r) => r.status.toBuy && r.purchaseId == null && (r.fulfilment ?? r.type.usual) == Fulfilment.purchase)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'المشتريات وطلبات الموظفين',
          subtitle: 'طلبات الأجهزة والملحقات من الموظفين، وأوامر الشراء من الطلب حتى الاستلام والتسليم',
          actions: [
            if (me?.canCode('settings.manage') ?? false)
              TextButton.icon(
                onPressed: () => showRequestSigners(context),
                icon: const Icon(Icons.draw_outlined),
                label: const Text('التوقيعات المعتمدة'),
              ),
            if (canReq)
              OutlinedButton.icon(
                onPressed: () => openRequestForm(context),
                icon: const Icon(Icons.post_add_rounded),
                label: const Text('طلب موظف جديد'),
              ),
            if (canPo)
              FilledButton.icon(
                onPressed: () => openPurchaseForm(context),
                icon: const Icon(Icons.add_shopping_cart_rounded),
                label: const Text('أمر شراء جديد'),
              ),
          ],
        ),
        SegmentedButton<int>(
          showSelectedIcon: wide,
          segments: [
            ButtonSegment(
              value: 0,
              icon: const Icon(Icons.inbox_rounded),
              label: Text(
                wide
                    ? 'طلبات الموظفين (${requests.where((r) => r.status.isOpen).length})'
                    : 'الطلبات (${requests.where((r) => r.status.isOpen).length})',
              ),
            ),
            ButtonSegment(
              value: 1,
              icon: const Icon(Icons.shopping_cart_rounded),
              label: Text(
                wide
                    ? 'أوامر الشراء (${purchases.where((p) => p.status.isOpen).length})'
                    : 'الشراء (${purchases.where((p) => p.status.isOpen).length})',
              ),
            ),
            if (me?.canCode('vendors.read') ?? false)
              ButtonSegment(
                value: 2,
                icon: const Icon(Icons.storefront_rounded),
                label: Text('الموردون (${ref.watch(vendorsProvider).value?.length ?? 0})'),
              ),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => setState(() {
            _tab = s.first;
            _q = '';
          }),
        ),
        const SizedBox(height: 16),
        if (_tab == 0)
          ..._requestsTab(requests, employees, waiting, canPo)
        else if (_tab == 1)
          ..._purchasesTab(purchases)
        else
          ..._vendorsTab(purchases, me?.canCode('vendors.write') ?? false),
      ],
    );
  }

  // -------------------------------------------------------------------------
  List<Widget> _requestsTab(List<ItRequest> all, Map<String, Employee> employees, List<ItRequest> waiting, bool canPo) {
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    final list =
        all
            .where(
              (r) =>
                  (_reqStatus == 'ALL' ||
                      (_reqStatus == 'open' ? r.status.isOpen : (_reqStatus == 'tobuy' ? r.status.toBuy : r.status.db == _reqStatus))) &&
                  (_q.isEmpty || '${r.code} ${r.title} ${r.details} ${employees[r.employeeId]?.name ?? ''}'.contains(_q)),
            )
            .toList()
          ..sort((a, b) {
            final o = a.status.index.compareTo(b.status.index);
            return o != 0 ? o : b.createdAt.compareTo(a.createdAt);
          });
    return [
      KpiRow([
        KpiCard(
          label: 'بانتظار القرار',
          value: '${all.where((r) => r.status == RequestStatus.submitted).length}',
          icon: Icons.hourglass_top_rounded,
          color: AppColors.amber,
          onTap: () => setState(() => _reqStatus = RequestStatus.submitted.db),
        ),
        KpiCard(
          label: 'موافق عليها بانتظار الشراء',
          value: '${waiting.length}',
          icon: Icons.shopping_basket_outlined,
          color: AppColors.sky,
          onTap: () => setState(() => _reqStatus = 'tobuy'),
        ),
        KpiCard(
          label: 'وصلت بانتظار التسليم',
          value: '${all.where((r) => r.status == RequestStatus.ready).length}',
          icon: Icons.local_shipping_outlined,
          color: AppColors.cyan,
          onTap: () => setState(() => _reqStatus = RequestStatus.ready.db),
        ),
        KpiCard(
          label: 'سُلّمت هذا الشهر',
          value: '${all.where((r) => r.status == RequestStatus.fulfilled && (r.fulfilledAt ?? r.createdAt).isAfter(month)).length}',
          icon: Icons.task_alt_rounded,
          color: AppColors.emerald,
          onTap: () => setState(() => _reqStatus = RequestStatus.fulfilled.db),
        ),
      ]),
      if (waiting.isNotEmpty && canPo)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Card(
            color: AppColors.sky.withValues(alpha: 0.07),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Icon(Icons.info_outline_rounded, color: AppColors.sky),
                  Text('${waiting.length} طلب موافق عليه لم يُنشأ له أمر شراء بعد', style: const TextStyle(fontWeight: FontWeight.w700)),
                  FilledButton.icon(
                    onPressed: () => openPurchaseFromRequests(context, waiting),
                    icon: const Icon(Icons.receipt_long_rounded),
                    label: const Text('إنشاء أمر شراء منها'),
                  ),
                ],
              ),
            ),
          ),
        ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          SearchField(hint: 'بحث بالرقم أو الموظف أو الطلب', onChanged: (v) => setState(() => _q = v)),
          Select<String>(
            value: _reqStatus,
            width: 220,
            items: {'open': 'الطلبات المفتوحة', 'ALL': 'جميع الطلبات', for (final s in RequestStatus.values) s.db: s.label},
            onChanged: (v) => setState(() => _reqStatus = v),
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (list.isEmpty)
        const EmptyState('لا توجد طلبات مطابقة. سجّل طلبات الموظفين هنا، أو ستصل تلقائياً من تطبيق الموظفين وواتساب لاحقاً')
      else if (isWide(context))
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const Divider(),
                _RequestRow(list[i], employee: employees[list[i].employeeId]),
              ],
            ],
          ),
        )
      else
        for (final r in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(child: _RequestRow(r, employee: employees[r.employeeId], compact: true)),
          ),
    ];
  }

  // -------------------------------------------------------------------------
  List<Widget> _vendorsTab(List<Purchase> purchases, bool canWrite) {
    final all = [...(ref.watch(vendorsProvider).value ?? const <Vendor>[])]..sort((a, b) => a.name.compareTo(b.name));
    final list = all.where((v) => _q.isEmpty || '${v.name} ${v.contact} ${v.typeLabel}'.contains(_q)).toList();
    return [
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SearchField(hint: 'بحث باسم المورد أو جهة الاتصال', onChanged: (v) => setState(() => _q = v)),
          if (canWrite)
            FilledButton.tonalIcon(
              onPressed: () => openVendorForm(context),
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('إضافة مورد'),
            ),
        ],
      ),
      const SizedBox(height: 16),
      if (list.isEmpty)
        const EmptyState('لا يوجد موردون مسجلون. أضف الموردين الذين يشتري منهم القسم ليظهروا عند الشراء')
      else
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const Divider(),
                Builder(
                  builder: (context) {
                    final v = list[i];
                    final done = purchases.where((p) => p.vendorId == v.id && p.status == PurchaseStatus.received);
                    final open = purchases.where((p) => p.vendorId == v.id && p.status.isOpen).length;
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0x1A0EA5E9),
                        child: Icon(Icons.storefront_rounded, color: AppColors.sky),
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(v.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          if (v.whatsapp.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: tr('مربوط بواتساب'),
                              child: Icon(Icons.chat_rounded, size: 16, color: Color(0xFF128C7E)),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        [v.typeLabel, if (v.contact.isNotEmpty) v.contact, if (v.terms.isNotEmpty) v.terms].join(' • '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${done.length} أمر مستلم', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          if (open > 0) Text('$open مفتوح', style: const TextStyle(fontSize: 11, color: AppColors.violet)),
                        ],
                      ),
                      onTap: canWrite ? () => openVendorForm(context, existing: v) : null,
                    );
                  },
                ),
              ],
            ],
          ),
        ),
    ];
  }

  // -------------------------------------------------------------------------
  List<Widget> _purchasesTab(List<Purchase> all) {
    final year = DateTime(DateTime.now().year);
    final list =
        all
            .where(
              (p) =>
                  (_poStatus == 'ALL' ||
                      (_poStatus == 'open' ? p.status.isOpen : (_poStatus == 'late' ? p.isLate : p.status.db == _poStatus))) &&
                  (_q.isEmpty ||
                      '${p.code} ${p.title} ${p.vendor} ${p.invoiceNumber} ${p.items.map((i) => i.description).join(' ')}'.contains(_q)),
            )
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final spent = all.where((p) => p.status == PurchaseStatus.received && (p.receivedDate ?? p.createdAt).isAfter(year));
    final currencies = {for (final p in spent) p.currency}.where((c) => c.isNotEmpty).toList();
    return [
      KpiRow([
        KpiCard(
          label: 'بانتظار الاعتماد',
          value: '${all.where((p) => p.status == PurchaseStatus.pending).length}',
          icon: Icons.approval_rounded,
          color: AppColors.amber,
          onTap: () => setState(() => _poStatus = PurchaseStatus.pending.db),
        ),
        KpiCard(
          label: 'قيد التوريد',
          value: '${all.where((p) => p.status == PurchaseStatus.ordered || p.status == PurchaseStatus.approved).length}',
          icon: Icons.local_shipping_rounded,
          color: AppColors.violet,
          onTap: () => setState(() => _poStatus = PurchaseStatus.ordered.db),
        ),
        KpiCard(
          label: 'متأخرة عن موعد التوريد',
          value: '${all.where((p) => p.isLate).length}',
          icon: Icons.alarm_rounded,
          color: AppColors.rose,
          onTap: () => setState(() => _poStatus = 'late'),
        ),
        KpiCard(
          label: 'مشتريات مستلمة هذا العام',
          value: money(spent.fold(0.0, (a, p) => a + p.total), currencies.length == 1 ? currencies.first : ''),
          icon: Icons.payments_rounded,
          color: AppColors.emerald,
          onTap: () => setState(() => _poStatus = PurchaseStatus.received.db),
        ),
      ]),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          SearchField(hint: 'بحث برقم الأمر أو المورد أو الصنف', onChanged: (v) => setState(() => _q = v)),
          Select<String>(
            value: _poStatus,
            width: 220,
            items: {
              'open': 'الأوامر المفتوحة',
              'late': 'المتأخرة',
              'ALL': 'جميع الأوامر',
              for (final s in PurchaseStatus.values) s.db: s.label,
            },
            onChanged: (v) => setState(() => _poStatus = v),
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (list.isEmpty)
        const EmptyState('لا توجد أوامر شراء مطابقة')
      else if (isWide(context))
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < list.length; i++) ...[if (i > 0) const Divider(), _PurchaseRow(list[i])],
            ],
          ),
        )
      else
        for (final p in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(child: _PurchaseRow(p, compact: true)),
          ),
    ];
  }
}

// ===========================================================================
// Requests
// ===========================================================================

class _RequestRow extends StatelessWidget {
  const _RequestRow(this.r, {this.employee, this.compact = false});
  final ItRequest r;
  final Employee? employee;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final meta = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        Pill(r.status.label, color: r.status.color),
        Pill(r.hrVerification.short, color: r.hrVerification.color, icon: r.hrVerification.icon),
        Pill((r.fulfilment ?? r.type.usual).label, color: AppColors.navy2, icon: (r.fulfilment ?? r.type.usual).icon),
        Pill(requestPriorities[r.priority] ?? r.priority, color: _prioColor(r.priority), icon: Icons.flag_rounded),
        if (r.quantity > 1) Pill('الكمية ${r.quantity}', color: AppColors.navy2),
        if (r.status.isOpen) Pill(r.ageDays == 0 ? 'اليوم' : 'منذ ${r.ageDays} يوم', color: AppColors.muted, icon: Icons.schedule_rounded),
      ],
    );
    final who = '${employee?.name ?? 'موظف'}${employee == null ? '' : ' • ${Branches.label(employee!.branch)}'}';
    final what = [r.type.label, if (r.categoryLabel.isNotEmpty) r.categoryLabel, if (r.systemLabel.isNotEmpty) r.systemLabel].join(' • ');
    return InkWell(
      onTap: () => showRequestDetails(context, r),
      child: Container(
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: r.status.color, width: 4)),
        ),
        padding: const EdgeInsets.all(14),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(r.type.icon, size: 18, color: AppColors.sky),
                      const SizedBox(width: 6),
                      Text(
                        r.code,
                        style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(r.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('$who • $what', style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                  const SizedBox(height: 8),
                  meta,
                ],
              )
            : Row(
                children: [
                  Icon(r.type.icon, size: 20, color: AppColors.sky),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 128,
                    child: Text(
                      r.code,
                      style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '$who • $what',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(flex: 4, child: meta),
                  Text(_date.format(r.createdAt), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                  const Icon(Icons.chevron_right, color: AppColors.muted),
                ],
              ),
      ),
    );
  }
}

/// Form to record what an employee asked for.
void openRequestForm(BuildContext context, {ItRequest? existing, String? employeeId}) => showAdaptiveForm(
  context,
  title: existing == null ? 'تسجيل طلب موظف' : 'تعديل الطلب ${existing.code}',
  builder: (_) => _RequestForm(existing: existing, employeeId: employeeId),
);

class _RequestForm extends ConsumerStatefulWidget {
  const _RequestForm({this.existing, this.employeeId});
  final ItRequest? existing;
  final String? employeeId;
  @override
  ConsumerState<_RequestForm> createState() => _RequestFormState();
}

class _RequestFormState extends ConsumerState<_RequestForm> {
  late String? _emp = widget.existing?.employeeId ?? widget.employeeId;
  late RequestType _type = widget.existing?.type ?? RequestType.newDevice;
  late String? _cat = widget.existing?.category ?? 'laptop';
  late String _prio = widget.existing?.priority ?? 'medium';
  late String _channel = widget.existing?.channel ?? 'it_app';
  late String? _system = widget.existing?.targetSystem;
  String? _file;
  Uint8List? _bytes;
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _details = TextEditingController(text: widget.existing?.details);
  late final _qty = TextEditingController(text: '${widget.existing?.quantity ?? 1}');

  @override
  Widget build(BuildContext context) {
    final employees = [...(ref.watch(employeesProvider).value ?? const <Employee>[])]..sort((a, b) => a.name.compareTo(b.name));
    _emp ??= employees.firstOrNull?.id;
    final cats = OrgData.options('asset_category');
    if (_cat != null && !cats.containsKey(_cat)) _cat = null;
    final systems = OrgData.options('business_system');
    if (_system != null && !systems.containsKey(_system)) _system = null;
    if (_type == RequestType.systemAccount) _system ??= systems.keys.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (employees.isEmpty) const Text('أضف موظفاً أولاً من شاشة الموظفين', style: TextStyle(color: AppColors.rose)),
        if (_emp != null)
          Select<String>(
            label: 'الموظف صاحب الطلب',
            width: null,
            value: _emp!,
            items: {for (final e in employees) e.id: '${e.name} (${Branches.label(e.branch)})'},
            onChanged: (v) => setState(() => _emp = v),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Select<RequestType>(
                label: 'نوع الطلب',
                width: null,
                value: _type,
                items: {for (final t in RequestType.values) t: t.label},
                onChanged: (v) => setState(() {
                  _type = v;
                  if (v.isAccount || v == RequestType.software) _cat = null;
                  if (v == RequestType.phone) _cat = 'phone';
                }),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _type == RequestType.systemAccount
                  ? Select<String?>(
                      label: 'النظام',
                      width: null,
                      value: _system,
                      items: {for (final e in systems.entries) e.key: e.value},
                      onChanged: (v) => setState(() => _system = v),
                    )
                  : Select<String?>(
                      label: 'صنف الجهاز',
                      width: null,
                      value: _cat,
                      items: {null: 'ليس جهازاً', ...cats},
                      onChanged: (v) => setState(() => _cat = v),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('المطلوب'), hintText: tr('مثال: لابتوب للمحاسبة، شاحن، رام إضافية 8GB')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _details,
          maxLines: 3,
          decoration: InputDecoration(labelText: tr('التفاصيل والمبرر (اختياري)')),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 110,
              child: TextField(
                controller: _qty,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: tr('الكمية')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Select<String>(
                label: 'الأولوية',
                width: null,
                value: _prio,
                items: requestPriorities,
                onChanged: (v) => setState(() => _prio = v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Select<String>(
                label: 'وصل الطلب عبر',
                width: null,
                value: _channel,
                items: requestChannels,
                onChanged: (v) => setState(() => _channel = v),
              ),
            ),
          ],
        ),
        if (widget.existing == null) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: Icon(_bytes == null ? Icons.upload_file : Icons.check_circle_rounded, color: _bytes == null ? null : AppColors.emerald),
            label: Text(_file ?? 'إرفاق الورقة الموقعة من الموارد البشرية (صورة أو PDF)'),
            onPressed: () async {
              final f = await pickBytes(const ['jpg', 'jpeg', 'png', 'pdf'], title: 'اختر صورة ورقة الطلب الموقعة');
              if (f == null) return;
              setState(() {
                _file = f.$1;
                _bytes = f.$2;
              });
            },
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(onPressed: _emp == null ? null : _save, child: Text(widget.existing == null ? 'تسجيل الطلب' : 'حفظ التعديل')),
      ],
    );
  }

  Future<void> _save() async {
    final e = ref.read(employeesRepo).byId(_emp!);
    final x = widget.existing;
    final r = ItRequest(
      id: x?.id ?? newId(),
      number: x?.number,
      employeeId: _emp!,
      branch: e?.branch ?? Branches.first,
      type: _type,
      category: _type.isAccount ? null : _cat,
      targetSystem: _type == RequestType.systemAccount ? _system : null,
      title: _title.text.trim(),
      details: _details.text.trim(),
      quantity: int.tryParse(_qty.text) ?? 1,
      priority: _prio,
      status: x?.status ?? RequestStatus.submitted,
      channel: _channel,
      createdAt: x?.createdAt ?? DateTime.now(),
    );
    final a = ref.read(procurementActionsProvider);
    final ok = await runAction(context, () async {
      if (x == null) {
        final saved = await a.createRequest(r);
        if (_bytes != null) await a.attachHrForm(saved, fileName: _file!, bytes: _bytes!);
      } else {
        await a.editRequest(r);
      }
      return true;
    }, success: x == null ? 'تم تسجيل الطلب' : 'تم حفظ التعديل');
    if (ok == true && mounted) Navigator.pop(context);
  }
}

Future<void> showRequestDetails(BuildContext context, ItRequest r) => showAdaptiveForm(
  context,
  title: 'الطلب ${r.code}',
  builder: (_) => _RequestDetails(id: r.id),
);

class _RequestDetails extends ConsumerStatefulWidget {
  const _RequestDetails({required this.id});
  final String id;
  @override
  ConsumerState<_RequestDetails> createState() => _RequestDetailsState();
}

class _RequestDetailsState extends ConsumerState<_RequestDetails> {
  final _notes = TextEditingController();
  String? _device;
  final _action = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final r = (ref.watch(requestsProvider).value ?? const <ItRequest>[]).where((x) => x.id == widget.id).firstOrNull;
    if (r == null) return const EmptyState('الطلب غير موجود');
    ref.watch(devicesProvider);
    final me = ref.watch(sessionProvider);
    final a = ref.read(procurementActionsProvider);
    final emp = ref.watch(employeeNamesProvider)[r.employeeId];
    final po = r.purchaseId == null ? null : ref.read(purchasesRepo).byId(r.purchaseId!);
    final fulfilled = r.fulfilledAssetId == null ? null : ref.read(devicesRepo).byId(r.fulfilledAssetId!);
    final canDecide = me?.canCode('requests.approve') ?? false;
    final canWrite = me?.canCode('requests.write') ?? false;
    final canDeliver = canWrite && (r.status.toBuy || r.status == RequestStatus.ready || r.status == RequestStatus.ordered);
    final how = r.fulfilment ?? r.type.usual;
    final vendors = [...(ref.watch(vendorsProvider).value ?? const <Vendor>[])]..sort((x, y) => x.name.compareTo(y.name));
    final purchases = ref.watch(purchasesProvider).value ?? const <Purchase>[];
    final inquiries = ref.watch(inquiriesProvider).value ?? const <VendorInquiry>[];
    final stock = canDeliver && r.category != null ? a.stockFor(r) : const <Device>[];
    if (_device != null && !stock.any((d) => d.id == _device)) _device = null;
    _device ??= stock.firstOrNull?.id;

    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Pill(r.status.label, color: r.status.color),
            Pill('الأولوية: ${requestPriorities[r.priority] ?? r.priority}', color: _prioColor(r.priority)),
            Pill(r.type.label, color: AppColors.navy2, icon: r.type.icon),
          ],
        ),
        const SizedBox(height: 12),
        Text(r.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        if (r.details.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r.details)),
        const SizedBox(height: 12),
        kv('الموظف', emp == null ? '' : [emp.name, if (emp.department.isNotEmpty) emp.department].join(' — ')),
        kv('الفرع', Branches.label(r.branch)),
        if (r.systemLabel.isNotEmpty) kv('النظام', r.systemLabel) else kv('الصنف', r.categoryLabel),
        kv('الكمية', '${r.quantity}'),
        kv('وصل عبر', requestChannels[r.channel] ?? r.channel),
        kv('تاريخ الطلب', _date.format(r.createdAt)),
        if (r.decidedAt != null) kv('تاريخ القرار', _date.format(r.decidedAt!)),
        if ((r.decisionNotes ?? '').isNotEmpty) kv('ملاحظات القرار', r.decisionNotes!),
        if (po != null) kv('أمر الشراء', '${po.code} — ${po.status.label}'),
        if (fulfilled != null) kv('الجهاز المسلَّم', fulfilled.label),
        if (r.fulfilment != null && !r.status.isOpen) kv('طريقة التنفيذ', r.fulfilment!.label),
        if ((r.actionNotes ?? '').isNotEmpty) kv('ما تم تنفيذه', r.actionNotes!),
        const Divider(height: 24),
        _HrFormSection(r: r, canAttach: canWrite && r.status.isOpen, canVerify: canDecide),
        const Divider(height: 24),
        if (r.status == RequestStatus.submitted && canDecide) ...[
          TextField(
            controller: _notes,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: tr(r.documented ? 'ملاحظات القرار (إلزامية عند الرفض)' : 'ملاحظات القرار (إلزامية: الطلب غير موثق)'),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                icon: const Icon(Icons.check_rounded),
                label: const Text('موافقة'),
                onPressed: () =>
                    runAction(context, () => a.decide(r, approve: true, notes: _notes.text), success: 'تمت الموافقة على الطلب'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.rose),
                icon: const Icon(Icons.close_rounded),
                label: const Text('رفض'),
                onPressed: () => runAction(context, () => a.decide(r, approve: false, notes: _notes.text), success: 'تم رفض الطلب'),
              ),
            ],
          ),
        ] else if (r.status == RequestStatus.submitted)
          const Text('بانتظار قرار مدير القسم (أو من يملك صلاحية الموافقة)', style: TextStyle(color: AppColors.muted)),
        if (r.status.isOpen && canWrite) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'طريقة التنفيذ',
                  style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
              ),
              SegmentedButton<Fulfilment>(
                segments: [for (final f in Fulfilment.values) ButtonSegment(value: f, icon: Icon(f.icon), label: Text(f.label))],
                selected: {how},
                onSelectionChanged: (s) => runAction(context, () => a.classify(r, s.first, vendorId: r.vendorId)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            how == Fulfilment.purchase
                ? 'يُشترى من أحد الموردين المسجلين: اختر المورد ثم أنشئ أمر الشراء بعد الموافقة.'
                : 'ينفذه فريق IT دون شراء (إنشاء حساب، تسليم من المخزن، إعداد...)، ثم سجّل ما تم.',
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          if (how == Fulfilment.purchase && r.purchaseId == null) ...[
            const SizedBox(height: 10),
            if (vendors.isEmpty)
              const Text(
                'لا يوجد موردون مسجلون بعد. أضفهم من تبويب "الموردون".',
                style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w700),
              )
            else
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final v in vendors)
                      ListTile(
                        dense: true,
                        selected: v.id == r.vendorId,
                        selectedTileColor: AppColors.sky.withValues(alpha: 0.08),
                        leading: Icon(
                          v.id == r.vendorId ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: v.id == r.vendorId ? AppColors.sky : AppColors.muted,
                        ),
                        title: Text(v.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text([v.typeLabel, if (v.contact.isNotEmpty) v.contact, if (v.terms.isNotEmpty) v.terms].join(' • ')),
                        trailing: Text(
                          '${purchases.where((p) => p.vendorId == v.id && p.status == PurchaseStatus.received).length} مشتريات سابقة',
                          style: const TextStyle(fontSize: 11, color: AppColors.muted),
                        ),
                        onTap: () => runAction(context, () => a.classify(r, Fulfilment.purchase, vendorId: v.id)),
                      ),
                  ],
                ),
              ),
            if (r.status.toBuy || inquiries.any((q) => q.requestId == r.id)) InquiriesPanel(request: r, vendors: vendors),
            if (r.status.toBuy && (me?.canCode('procurement.write') ?? false)) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                icon: const Icon(Icons.add_shopping_cart_rounded),
                label: Text(
                  r.vendorId == null
                      ? 'إنشاء أمر شراء'
                      : 'إنشاء أمر شراء من ${vendors.where((v) => v.id == r.vendorId).firstOrNull?.name ?? 'المورد'}',
                ),
                onPressed: () {
                  Navigator.pop(context);
                  openPurchaseFromRequests(context, [r]);
                },
              ),
            ] else if (r.status == RequestStatus.submitted)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('يُنشأ أمر الشراء بعد الموافقة على الطلب', style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ),
          ],
          if (canDeliver && (how == Fulfilment.action || r.status == RequestStatus.ready)) ...[
            const SizedBox(height: 10),
            if (stock.isNotEmpty)
              Select<String?>(
                label: 'تسليم جهاز من المخزن',
                width: null,
                value: _device,
                items: {null: 'بدون جهاز', for (final d in stock) d.id: '${d.label} — ${Branches.label(d.branch)} — ${d.conditionLabel}'},
                onChanged: (v) => setState(() => _device = v),
              )
            else if (r.category != null)
              const Text(
                'لا يوجد جهاز مناسب في المخزن حالياً',
                style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w700),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _action,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: tr(r.type.isAccount ? 'ما تم تنفيذه (اسم المستخدم / البريد الذي أُنشئ...)' : 'ما تم تنفيذه (اختياري)'),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                icon: const Icon(Icons.task_alt_rounded),
                label: Text(_device != null ? 'تسليم الجهاز للموظف' : 'تم التنفيذ'),
                onPressed: () async {
                  final d = _device == null ? null : ref.read(devicesRepo).byId(_device!);
                  final ok = await runAction(context, () async {
                    await a.fulfil(r, device: d, notes: _action.text);
                    return true;
                  }, success: d == null ? 'تم تنفيذ الطلب' : 'تم تسليم الجهاز وتسجيله في عهدة الموظف');
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
              ),
            ),
          ],
        ],
        if (r.status.isOpen && canWrite) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              if (r.status == RequestStatus.submitted)
                TextButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('تعديل'),
                  onPressed: () {
                    Navigator.pop(context);
                    openRequestForm(context, existing: r);
                  },
                ),
              TextButton(
                onPressed: () => runAction(context, () => a.cancelRequest(r, reason: _notes.text), success: 'تم إلغاء الطلب'),
                child: const Text('إلغاء الطلب', style: TextStyle(color: AppColors.rose)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

// ===========================================================================
// Purchase orders
// ===========================================================================

class _PurchaseRow extends StatelessWidget {
  const _PurchaseRow(this.p, {this.compact = false});
  final Purchase p;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final meta = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        Pill(p.status.label, color: p.status.color),
        if (p.isLate) const Pill('متأخر', color: AppColors.rose, icon: Icons.alarm_rounded),
        Pill('${p.units} قطعة', color: AppColors.navy2, icon: Icons.inventory_2_outlined),
        if (p.requestIds.isNotEmpty) Pill('${p.requestIds.length} طلب موظف', color: AppColors.sky, icon: Icons.person_outline),
      ],
    );
    final sub = [if (p.vendor.isNotEmpty) p.vendor, Branches.label(p.branch), _date.format(p.createdAt)].join(' • ');
    final total = Text(
      money(p.total, p.currency),
      style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy, fontSize: 14),
    );
    return InkWell(
      onTap: () => showPurchaseDetails(context, p),
      child: Container(
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: p.isLate ? AppColors.rose : p.status.color, width: 4)),
        ),
        padding: const EdgeInsets.all(14),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.code,
                          style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                        ),
                      ),
                      total,
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(p.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(sub, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                  const SizedBox(height: 8),
                  meta,
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      p.code,
                      style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(flex: 4, child: meta),
                  total,
                  const Icon(Icons.chevron_right, color: AppColors.muted),
                ],
              ),
      ),
    );
  }
}

void openPurchaseForm(BuildContext context, {Purchase? existing}) => showAdaptiveForm(
  context,
  title: existing == null ? 'أمر شراء جديد' : 'تعديل أمر الشراء ${existing.code}',
  builder: (_) => _PurchaseForm(existing: existing),
);

/// Opens a new order pre-filled with one line per approved request.
void openPurchaseFromRequests(BuildContext context, List<ItRequest> requests) {
  final ref = ProviderScope.containerOf(context, listen: false);
  final branch = ref.read(branchFilterProvider);
  final b = branch == Branches.all ? (requests.first.branch) : branch;
  final draft = ref.read(procurementActionsProvider).draftFromRequests(requests, branch: b);
  showAdaptiveForm(
    context,
    title: 'أمر شراء من طلبات الموظفين',
    builder: (_) => _PurchaseForm(draft: draft),
  );
}

class _Line {
  _Line(PurchaseItem i)
    : desc = TextEditingController(text: i.description),
      qty = TextEditingController(text: '${i.quantity}'),
      price = TextEditingController(text: i.unitPrice == 0 ? '' : _money.format(i.unitPrice).replaceAll(',', '')),
      category = i.category,
      requestId = i.requestId,
      hw = {...i.hw};
  final TextEditingController desc;
  final TextEditingController qty;
  final TextEditingController price;
  String? category;
  final String? requestId;
  final Map<String, String> hw;

  int get q => int.tryParse(qty.text) ?? 0;
  double get p => double.tryParse(price.text.replaceAll(',', '')) ?? 0;

  PurchaseItem get item => PurchaseItem(
    description: desc.text.trim(),
    category: category,
    quantity: q,
    unitPrice: p,
    requestId: requestId,
    hw: category != null && DeviceType.ofCategory(category!) == DeviceType.computer ? hw : const {},
  );
}

class _PurchaseForm extends ConsumerStatefulWidget {
  const _PurchaseForm({this.existing, this.draft});
  final Purchase? existing;
  final Purchase? draft;
  @override
  ConsumerState<_PurchaseForm> createState() => _PurchaseFormState();
}

class _PurchaseFormState extends ConsumerState<_PurchaseForm> {
  late final Purchase? _base = widget.existing ?? widget.draft;
  late final _title = TextEditingController(text: _base?.title);
  late final _vendor = TextEditingController(text: _base?.vendorId == null ? _base?.vendor : '');
  late String _vendorId = _base?.vendorId ?? '';
  late final _currency = TextEditingController(text: _base?.currency ?? _lastCurrency());
  late final _notes = TextEditingController(text: _base?.notes);
  late String _branch =
      _base?.branch ?? (Branches.codes.contains(ref.read(branchFilterProvider)) ? ref.read(branchFilterProvider) : Branches.first);
  late DateTime? _expected = _base?.expectedDate;
  late final List<_Line> _lines = [for (final i in _base?.items ?? const <PurchaseItem>[]) _Line(i)];

  String _lastCurrency() {
    final l = ref.read(purchasesRepo).list()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return l.where((p) => p.currency.isNotEmpty).firstOrNull?.currency ?? '';
  }

  @override
  void initState() {
    super.initState();
    if (_lines.isEmpty) _lines.add(_Line(const PurchaseItem(description: '', category: 'laptop')));
  }

  @override
  Widget build(BuildContext context) {
    final cats = OrgData.options('asset_category');
    final total = _lines.fold<double>(0, (a, l) => a + l.q * l.p);
    final vendors = [...(ref.watch(vendorsProvider).value ?? const <Vendor>[])]..sort((a, b) => a.name.compareTo(b.name));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('عنوان أمر الشراء'), hintText: tr('مثال: أجهزة الموظفين الجدد — قسم المبيعات')),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: Select<String>(
                label: 'المورد',
                width: null,
                value: vendors.any((v) => v.id == _vendorId) ? _vendorId : '',
                items: {for (final v in vendors) v.id: v.name, '': 'مورد غير مسجل / لاحقاً'},
                onChanged: (v) => setState(() => _vendorId = v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _currency,
                decoration: InputDecoration(labelText: tr('العملة')),
              ),
            ),
          ],
        ),
        if (_vendorId.isEmpty || !vendors.any((v) => v.id == _vendorId)) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _vendor,
            decoration: InputDecoration(labelText: tr('اسم المورد (غير مسجل — اختياري)')),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Select<String>(
                label: 'الفرع المستلم',
                width: null,
                value: Branches.codes.contains(_branch) ? _branch : Branches.first,
                items: {for (final b in Branches.codes) b: Branches.label(b)},
                onChanged: (v) => setState(() => _branch = v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Text(_expected == null ? 'موعد التوريد المتوقع' : 'التوريد: ${_date.format(_expected!)}'),
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _expected ?? DateTime.now().add(const Duration(days: 7)),
                    firstDate: DateTime.now().subtract(const Duration(days: 365)),
                    lastDate: DateTime.now().add(const Duration(days: 730)),
                  );
                  if (d != null) setState(() => _expected = d);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'البنود',
          style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _lines.length; i++) _lineEditor(i, cats),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('إضافة بند'),
            onPressed: () => setState(() => _lines.add(_Line(const PurchaseItem(description: '')))),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.navy.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              const Expanded(
                child: Text('الإجمالي', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              Text(
                money(total, _currency.text.trim()),
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.navy),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('ملاحظات (اختياري)')),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(onPressed: () => _save(submit: false), child: const Text('حفظ كمسودة')),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(onPressed: () => _save(submit: true), child: const Text('حفظ ورفع للاعتماد')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _lineEditor(int i, Map<String, String> cats) {
    final l = _lines[i];
    final computer = l.category != null && DeviceType.ofCategory(l.category!) == DeviceType.computer;
    Widget pick(String key, String label, List<String> options, {String Function(String)? show}) {
      final v = l.hw[key];
      return SizedBox(
        width: 150,
        child: Select<String?>(
          label: label,
          width: null,
          value: v,
          items: {null: '—', for (final o in options) o: show?.call(o) ?? o, if (v != null && !options.contains(v)) v: v},
          onChanged: (x) => setState(() => x == null ? l.hw.remove(key) : l.hw[key] = x),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: l.desc,
                    decoration: InputDecoration(labelText: tr('البند ${i + 1}'), hintText: tr('مثال: Dell Latitude 5440')),
                  ),
                ),
                IconButton(
                  tooltip: tr('حذف البند'),
                  onPressed: _lines.length == 1 ? null : () => setState(() => _lines.removeAt(i)),
                  icon: const Icon(Icons.delete_outline, color: AppColors.rose),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: 200,
                  child: Select<String?>(
                    label: 'الصنف',
                    width: null,
                    value: l.category != null && cats.containsKey(l.category) ? l.category : null,
                    items: {null: 'ليس جهازاً (خدمة / ترخيص)', ...cats},
                    onChanged: (v) => setState(() => l.category = v),
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: l.qty,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(labelText: tr('الكمية')),
                  ),
                ),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: l.price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(labelText: tr('سعر الوحدة')),
                  ),
                ),
                if (computer) ...[
                  pick('cpu', 'المعالج', HwOptions.cpus),
                  pick('ram', 'الرام', HwOptions.rams),
                  pick('storage', 'التخزين', HwOptions.storages),
                  pick('gpu', 'كرت الشاشة', const ['integrated', 'dedicated'], show: (v) => v == 'dedicated' ? 'منفصل' : 'مدمج'),
                  pick('screen', 'الشاشة (بوصة)', l.category == 'desktop' ? HwOptions.desktopScreens : HwOptions.laptopScreens),
                ],
              ],
            ),
            if (l.requestId != null)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('مرتبط بطلب موظف', style: TextStyle(fontSize: 11.5, color: AppColors.sky)),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _save({required bool submit}) async {
    final b = _base;
    final p = Purchase(
      id: b?.id ?? newId(),
      number: b?.number,
      title: _title.text.trim(),
      vendor: ref.read(vendorsRepo).byId(_vendorId)?.name ?? _vendor.text.trim(),
      vendorId: _vendorId.isEmpty ? null : _vendorId,
      branch: _branch,
      status: submit ? PurchaseStatus.pending : (b?.status ?? PurchaseStatus.draft),
      items: [for (final l in _lines) l.item],
      currency: _currency.text.trim(),
      expectedDate: _expected,
      notes: _notes.text.trim(),
      createdAt: b?.createdAt ?? DateTime.now(),
    );
    final ok = await runAction(context, () async {
      await ref.read(procurementActionsProvider).savePurchase(p);
      return true;
    }, success: submit ? 'تم حفظ أمر الشراء ورفعه للاعتماد' : 'تم حفظ المسودة');
    if (ok == true && mounted) Navigator.pop(context);
  }
}

Future<void> showPurchaseDetails(BuildContext context, Purchase p) => showAdaptiveForm(
  context,
  title: 'أمر الشراء ${p.code}',
  builder: (_) => _PurchaseDetails(id: p.id),
);

class _PurchaseDetails extends ConsumerStatefulWidget {
  const _PurchaseDetails({required this.id});
  final String id;
  @override
  ConsumerState<_PurchaseDetails> createState() => _PurchaseDetailsState();
}

class _PurchaseDetailsState extends ConsumerState<_PurchaseDetails> {
  @override
  Widget build(BuildContext context) {
    final p = (ref.watch(purchasesProvider).value ?? const <Purchase>[]).where((x) => x.id == widget.id).firstOrNull;
    if (p == null) return const EmptyState('أمر الشراء غير موجود');
    final me = ref.watch(sessionProvider);
    final a = ref.read(procurementActionsProvider);
    final canWrite = me?.canCode('procurement.write') ?? false;
    final canApprove = me?.canCode('procurement.approve') ?? false;
    final editable = p.status == PurchaseStatus.draft || p.status == PurchaseStatus.pending;

    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ),
          Expanded(
            child: Text(v.isEmpty ? '-' : v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Pill(p.status.label, color: p.status.color),
            if (p.isLate) const Pill('متأخر عن موعد التوريد', color: AppColors.rose, icon: Icons.alarm_rounded),
          ],
        ),
        const SizedBox(height: 12),
        Text(p.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        kv('المورد', p.vendor),
        kv('الفرع المستلم', Branches.label(p.branch)),
        kv('تاريخ الإنشاء', _date.format(p.createdAt)),
        if (p.approvedAt != null) kv('تاريخ الاعتماد', _date.format(p.approvedAt!)),
        if (p.orderDate != null) kv('تاريخ الطلب من المورد', _date.format(p.orderDate!)),
        if (p.expectedDate != null) kv('موعد التوريد', _date.format(p.expectedDate!)),
        if (p.receivedDate != null) kv('تاريخ الاستلام', _date.format(p.receivedDate!)),
        if (p.invoiceNumber.isNotEmpty) kv('رقم الفاتورة', p.invoiceNumber),
        if (p.invoiceTotal != null) kv('إجمالي الفاتورة', money(p.invoiceTotal!, p.currency)),
        if (p.receivedNotes.isNotEmpty) kv('ملاحظات الاستلام', p.receivedNotes),
        if (p.notes.isNotEmpty) kv('ملاحظات', p.notes),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (final i in p.items)
                ListTile(
                  dense: true,
                  leading: Icon(
                    i.received ? Icons.check_circle_rounded : (i.category == null ? Icons.receipt_outlined : Icons.devices_other_rounded),
                    color: i.received ? AppColors.emerald : AppColors.sky,
                  ),
                  title: Text(i.description, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    [
                      if (i.category != null) OrgData.label('asset_category', i.category),
                      if (i.hw.isNotEmpty) Device(id: '', category: i.category ?? 'laptop', model: '', branch: '', hw: i.hw).hwSummary,
                      if (i.requestId != null) 'طلب موظف',
                    ].join(' • '),
                  ),
                  trailing: Text(
                    '${i.quantity} × ${money(i.unitPrice)}\n${money(i.total)}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              const Divider(height: 1),
              ListTile(
                dense: true,
                title: const Text('الإجمالي', style: TextStyle(fontWeight: FontWeight.w800)),
                trailing: Text(
                  money(p.total, p.currency),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: AppColors.navy),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if ((p.status == PurchaseStatus.ordered || p.status == PurchaseStatus.approved) && canWrite) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.emerald.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.emerald.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'الاستلام',
                  style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 4),
                Text(
                  p.invoiceKey == null
                      ? 'عند وصول المشتريات ارفع فاتورة المورد: يقرؤها البرنامج ويطابقها مع أمر الشراء، وبعد تأكيدك تُضاف الأصناف إلى الأصول.'
                      : (p.invoiceReading == null
                            ? 'الفاتورة مرفوعة. راجعها وطابقها ثم أكّد الاستلام.'
                            : 'الفاتورة مرفوعة ومقروءة. راجع المطابقة ثم أكّد الاستلام.'),
                  style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (p.invoiceKey != null)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('مطابقة الفاتورة والاستلام'),
                        onPressed: () => showReceiveReview(context, p.id),
                      ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: Text(p.invoiceKey == null ? 'رفع فاتورة المورد' : 'استبدال الفاتورة'),
                      onPressed: () => uploadInvoiceAndReview(context, p),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (p.status == PurchaseStatus.draft && canWrite)
              OutlinedButton.icon(
                icon: const Icon(Icons.send_rounded),
                label: const Text('رفع للاعتماد'),
                onPressed: () => runAction(context, () => a.submitPurchase(p), success: 'تم رفع أمر الشراء للاعتماد'),
              ),
            if (editable && canApprove)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                icon: const Icon(Icons.verified_rounded),
                label: const Text('اعتماد'),
                onPressed: () => runAction(context, () => a.approvePurchase(p), success: 'تم اعتماد أمر الشراء'),
              ),
            if (p.status == PurchaseStatus.approved && canWrite)
              FilledButton.icon(
                icon: const Icon(Icons.local_shipping_rounded),
                label: const Text('تم الطلب من المورد'),
                onPressed: () => runAction(context, () => a.markOrdered(p, expected: p.expectedDate), success: 'تم تسجيل الطلب من المورد'),
              ),
            if (editable && canWrite)
              TextButton.icon(
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('تعديل'),
                onPressed: () {
                  Navigator.pop(context);
                  openPurchaseForm(context, existing: p);
                },
              ),
            if (p.status.isOpen && canWrite)
              TextButton(
                onPressed: () => runAction(context, () => a.cancelPurchase(p), success: 'تم إلغاء أمر الشراء'),
                child: const Text('إلغاء الأمر', style: TextStyle(color: AppColors.rose)),
              ),
            if ((p.status == PurchaseStatus.draft || p.status == PurchaseStatus.cancelled) && (me?.canCode('procurement.delete') ?? false))
              TextButton(
                onPressed: () async {
                  final ok = await runAction(context, () async {
                    await a.deletePurchase(p);
                    return true;
                  }, success: 'تم حذف أمر الشراء');
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
                child: const Text('حذف', style: TextStyle(color: AppColors.rose)),
              ),
          ],
        ),
      ],
    );
  }
}

/// The paper form signed by HR: upload, then compare its signature with the
/// reference signatures (Settings → التوقيعات المعتمدة).
class _HrFormSection extends ConsumerStatefulWidget {
  const _HrFormSection({required this.r, required this.canAttach, required this.canVerify});
  final ItRequest r;
  final bool canAttach;
  final bool canVerify;
  @override
  ConsumerState<_HrFormSection> createState() => _HrFormSectionState();
}

class _HrFormSectionState extends ConsumerState<_HrFormSection> {
  final _notes = TextEditingController();
  String? _signer;

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    final a = ref.read(procurementActionsProvider);
    final signers = ref.watch(requestSignersProvider);
    _signer ??= signers.firstOrNull?.id;
    final box = BoxDecoration(
      color: Colors.white,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(10),
    );
    final wide = MediaQuery.sizeOf(context).width >= 700;

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('ورقة الطلب الموقعة', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 4),
        Container(
          decoration: box,
          child: StoredImage(r.hrFormKey ?? '', mime: r.hrFormMime, height: 220),
        ),
      ],
    );
    final reference = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('التوقيع المعتمد', style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 4),
        if (signers.isEmpty)
          Container(
            height: 120,
            decoration: box,
            padding: const EdgeInsets.all(8),
            child: const Center(
              child: Text('لم يُحفظ توقيع معتمد بعد. يضيفه مدير القسم من "التوقيعات المعتمدة"', textAlign: TextAlign.center),
            ),
          )
        else ...[
          if (signers.length > 1)
            Select<String>(
              width: null,
              value: _signer!,
              items: {for (final s in signers) s.id: '${s.name}${s.title.isEmpty ? '' : ' — ${s.title}'}'},
              onChanged: (v) => setState(() => _signer = v),
            )
          else
            Text(
              '${signers.first.name}${signers.first.title.isEmpty ? '' : ' — ${signers.first.title}'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          const SizedBox(height: 4),
          for (final s in signers.where((s) => s.id == _signer && s.signatureKey != null))
            Container(decoration: box, child: StoredImage(s.signatureKey!, height: 120)),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(r.hrVerification.icon, color: r.hrVerification.color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                r.hrVerification.label,
                style: TextStyle(fontWeight: FontWeight.w800, color: r.hrVerification.color),
              ),
            ),
            if (widget.canAttach)
              TextButton.icon(
                icon: const Icon(Icons.upload_file, size: 18),
                label: Text(r.hrFormKey == null ? 'إرفاق الورقة الموقعة' : 'استبدال الورقة'),
                onPressed: () async {
                  final f = await pickBytes(const ['jpg', 'jpeg', 'png', 'pdf'], title: 'اختر صورة ورقة الطلب الموقعة');
                  if (f == null || !context.mounted) return;
                  await runAction(
                    context,
                    () => a.attachHrForm(r, fileName: f.$1, bytes: f.$2),
                    success: 'تم إرفاق الورقة',
                  );
                },
              ),
          ],
        ),
        if ((r.hrVerificationNotes ?? '').isNotEmpty || r.hrSigner != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              [
                if (r.hrSigner != null) 'طوبق مع توقيع: ${r.hrSigner}',
                if ((r.hrVerificationNotes ?? '').isNotEmpty) r.hrVerificationNotes!,
              ].join(' — '),
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
        if (r.hrFormKey != null) ...[
          const SizedBox(height: 10),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: form),
                const SizedBox(width: 12),
                Expanded(flex: 2, child: reference),
              ],
            )
          else ...[
            form,
            const SizedBox(height: 10),
            reference,
          ],
          if (widget.canVerify && r.status.isOpen && r.hrVerification == HrVerification.pending) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _notes,
              decoration: InputDecoration(labelText: tr('ملاحظة المطابقة (إلزامية عند عدم التطابق)')),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.emerald),
                  icon: const Icon(Icons.verified_rounded),
                  label: const Text('التوقيع مطابق — طلب موثق'),
                  onPressed: () => runAction(
                    context,
                    () =>
                        a.verifyHrForm(r, match: true, signer: signers.where((s) => s.id == _signer).firstOrNull?.name, notes: _notes.text),
                    success: 'أصبح الطلب موثقاً',
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.rose),
                  icon: const Icon(Icons.gpp_bad_outlined),
                  label: const Text('غير مطابق'),
                  onPressed: () =>
                      runAction(context, () => a.verifyHrForm(r, match: false, notes: _notes.text), success: 'سُجّل الطلب غير موثق'),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

void openVendorForm(BuildContext context, {Vendor? existing}) => showAdaptiveForm(
  context,
  title: existing == null ? 'مورد جديد' : 'تعديل المورد',
  builder: (_) => _VendorForm(existing: existing),
);

class _VendorForm extends ConsumerStatefulWidget {
  const _VendorForm({this.existing});
  final Vendor? existing;
  @override
  ConsumerState<_VendorForm> createState() => _VendorFormState();
}

class _VendorFormState extends ConsumerState<_VendorForm> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late String _type = widget.existing?.type ?? 'hardware';
  late final _contact = TextEditingController(text: widget.existing?.contactName);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late final _email = TextEditingController(text: widget.existing?.email);
  late final _wa = TextEditingController(text: widget.existing?.whatsapp);
  late bool _sameWa =
      widget.existing == null || widget.existing!.whatsapp.isEmpty || widget.existing!.whatsapp == normalizePhone(widget.existing!.phone);
  late final _terms = TextEditingController(text: widget.existing?.terms);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late String _bills = widget.existing?.billService ?? '';
  late final _account = TextEditingController(text: widget.existing?.bankAccount);

  @override
  Widget build(BuildContext context) {
    final types = OrgData.options('vendor_type');
    if (!types.containsKey(_type)) _type = types.keys.firstOrNull ?? 'other';
    final me = ref.watch(sessionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          decoration: InputDecoration(labelText: tr('الاسم التجاري للمورد')),
        ),
        const SizedBox(height: 12),
        Select<String>(label: 'النشاط', width: null, value: _type, items: types, onChanged: (v) => setState(() => _type = v)),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _contact,
                decoration: InputDecoration(labelText: tr('مسؤول التواصل')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: tr('الهاتف'), hintText: tr('+249912345678')),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _sameWa,
          onChanged: (v) => setState(() => _sameWa = v ?? true),
          title: const Text('رقم الواتساب هو نفس رقم الهاتف'),
        ),
        if (!_sameWa)
          TextField(
            controller: _wa,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: tr('رقم الواتساب'),
              hintText: tr('+249912345678'),
              prefixIcon: Icon(Icons.chat_outlined),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Text(
            'يُكتب بالصيغة الدولية (مثل +249...) لتتمكن من مراسلة المورد من صفحة الطلبات بواتساب.',
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
        ),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: tr('البريد الإلكتروني')),
        ),
        const SizedBox(height: 12),
        Select<String>(
          label: 'فواتير شهرية',
          width: null,
          value: _bills,
          items: const {
            '': 'لا يرسل فواتير شهرية',
            'internet': 'مزود إنترنت — فاتورة شهرية',
            'sims': 'شركة اتصالات — فاتورة الشرائح الشهرية',
          },
          onChanged: (v) => setState(() => _bills = v),
        ),
        if (_bills.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'الفاتورة التي يرسلها من رقم الواتساب أو البريد أعلاه تُسجَّل تلقائياً في صفحة الفواتير الشهرية وتُقرأ.',
              style: TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          controller: _account,
          decoration: InputDecoration(
            labelText: tr('رقم حساب المستفيد (للتصديق المالي)'),
            hintText: tr('رقم الحساب – اسم البنك، أو طريقة السداد'),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _terms,
          decoration: InputDecoration(labelText: tr('شروط التوريد (مدة التوريد، الضمان، الدفع)')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _notes,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('ملاحظات')),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            if (widget.existing != null && (me?.canCode('vendors.delete') ?? false))
              TextButton(
                onPressed: () async {
                  final ok = await runAction(context, () async {
                    await ref.read(procurementActionsProvider).deleteVendor(widget.existing!);
                    return true;
                  }, success: 'تم حذف المورد');
                  if (ok == true && context.mounted) Navigator.pop(context);
                },
                child: const Text('حذف المورد', style: TextStyle(color: AppColors.rose)),
              ),
            const Spacer(),
            FilledButton(
              onPressed: () async {
                final v = Vendor(
                  id: widget.existing?.id ?? newId(),
                  name: _name.text.trim(),
                  type: _type,
                  contactName: _contact.text.trim(),
                  phone: _phone.text.trim(),
                  email: _email.text.trim(),
                  whatsapp: _sameWa ? normalizePhone(_phone.text) : _wa.text.trim(),
                  terms: _terms.text.trim(),
                  notes: _notes.text.trim(),
                  billService: _bills,
                  bankAccount: _account.text.trim(),
                  paymentCompany: widget.existing?.paymentCompany ?? '',
                );
                final ok = await runAction(context, () async {
                  await ref.read(procurementActionsProvider).saveVendor(v);
                  return true;
                }, success: 'تم حفظ المورد');
                if (ok == true && context.mounted) Navigator.pop(context);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Picks the vendor's invoice, uploads it, asks the server to read it, then
/// opens the comparison with the order.
Future<void> uploadInvoiceAndReview(BuildContext context, Purchase p) async {
  final f = await pickBytes(const ['jpg', 'jpeg', 'png', 'pdf'], title: 'اختر صورة أو PDF لفاتورة المورد');
  if (f == null || !context.mounted) return;
  final a = ProviderScope.containerOf(context, listen: false).read(procurementActionsProvider);
  final saved = await runAction(
    context,
    () => a.attachInvoice(p, fileName: f.$1, bytes: f.$2),
    success: 'تم رفع الفاتورة، جارٍ قراءتها...',
  );
  if (saved == null || !context.mounted) return;
  await runAction(context, () => a.readInvoice(saved));
  if (context.mounted) await showReceiveReview(context, p.id);
}

Future<void> showReceiveReview(BuildContext context, String purchaseId) => showAdaptiveForm(
  context,
  title: 'مطابقة الفاتورة مع أمر الشراء',
  builder: (_) => _ReceiveReview(id: purchaseId),
);

class _ReceiveReview extends ConsumerStatefulWidget {
  const _ReceiveReview({required this.id});
  final String id;
  @override
  ConsumerState<_ReceiveReview> createState() => _ReceiveReviewState();
}

class _ReceiveReviewState extends ConsumerState<_ReceiveReview> {
  final _number = TextEditingController();
  final _total = TextEditingController();
  final _notes = TextEditingController();
  DateTime? _date;
  final _qty = <int, TextEditingController>{};
  final _serials = <int, TextEditingController>{};
  String? _filledFrom;
  bool _accept = false;
  bool _reading = false;

  /// Fills the fields from the invoice reading (once per reading).
  void _fill(Purchase p, List<InvoiceCheck> checks) {
    final r = p.invoiceReading;
    final sig = '${p.invoiceKey}|${r == null ? '' : jsonEncode(r)}';
    if (sig == _filledFrom) return;
    _filledFrom = sig;
    if (r != null) {
      if ('${r['invoice_number'] ?? ''}'.isNotEmpty) _number.text = '${r['invoice_number']}';
      final tot = r['total'];
      if (tot is num && tot > 0) _total.text = _money.format(tot).replaceAll(',', '');
      _date = DateTime.tryParse('${r['invoice_date'] ?? ''}') ?? _date;
    }
    for (var li = 0; li < p.items.length; li++) {
      final c = checks.where((x) => x.line == li).firstOrNull;
      _qty[li] = TextEditingController(text: '${c?.qty ?? p.items[li].quantity}');
      _serials[li] = TextEditingController(text: (c?.serials ?? const []).join('\n'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = (ref.watch(purchasesProvider).value ?? const <Purchase>[]).where((x) => x.id == widget.id).firstOrNull;
    if (p == null) return const EmptyState('أمر الشراء غير موجود');
    if (p.status == PurchaseStatus.received) return const EmptyState('تم استلام أمر الشراء');
    final a = ref.read(procurementActionsProvider);
    final server = ref.watch(supabaseProvider) != null;
    final cmp = compareInvoice(p, p.invoiceReading);
    _fill(p, cmp.lines);
    final hasReading = p.invoiceReading != null;
    final problems = [for (final c in cmp.lines) ...c.problems, ...cmp.totals];
    final box = BoxDecoration(
      color: Colors.white,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(10),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${p.code} — ${p.title}${p.vendor.isEmpty ? '' : ' — ${p.vendor}'}', style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (p.invoiceKey != null)
          Container(
            decoration: box,
            child: StoredImage(p.invoiceKey!, mime: p.invoiceMime, height: 240),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              hasReading ? (problems.isEmpty ? Icons.verified_rounded : Icons.warning_amber_rounded) : Icons.edit_note_rounded,
              color: hasReading ? (problems.isEmpty ? AppColors.emerald : AppColors.amber) : AppColors.muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                !hasReading
                    ? (server ? 'لم تُقرأ الفاتورة بعد' : 'القراءة التلقائية تحتاج الخادم: أدخل بيانات الفاتورة يدوياً')
                    : (problems.isEmpty ? 'الفاتورة مطابقة لأمر الشراء' : 'توجد فروقات بين الفاتورة وأمر الشراء (${problems.length})'),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: hasReading ? (problems.isEmpty ? AppColors.emerald : AppColors.amber) : AppColors.navy,
                ),
              ),
            ),
            if (server && !hasReading)
              TextButton.icon(
                icon: _reading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome_outlined, size: 18),
                label: const Text('قراءة تلقائية'),
                onPressed: _reading
                    ? null
                    : () async {
                        setState(() => _reading = true);
                        await runAction(context, () => a.readInvoice(p));
                        if (mounted) setState(() => _reading = false);
                      },
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SizedBox(
              width: 190,
              child: TextField(
                controller: _number,
                decoration: InputDecoration(labelText: tr('رقم الفاتورة')),
              ),
            ),
            SizedBox(
              width: 150,
              child: TextField(
                controller: _total,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: tr('إجمالي الفاتورة'), helperText: tr('أمر الشراء: ${money(p.total)}')),
              ),
            ),
            SizedBox(
              width: 170,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Text(_date == null ? 'تاريخ الفاتورة' : _date!.toString().substring(0, 10)),
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _date ?? DateTime.now(),
                    firstDate: DateTime.now().subtract(const Duration(days: 730)),
                    lastDate: DateTime.now().add(const Duration(days: 30)),
                  );
                  if (d != null) setState(() => _date = d);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        for (var li = 0; li < p.items.length; li++) _line(p, li, cmp.lines.where((c) => c.line == li).firstOrNull, hasReading),
        for (final c in cmp.lines.where((c) => c.line == null))
          Card(
            color: AppColors.rose.withValues(alpha: 0.05),
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.add_circle_outline, color: AppColors.rose),
              title: Text(c.description),
              subtitle: Text('${c.problems.join('، ')} — ${c.qty ?? 0} × ${money(c.unitPrice ?? 0)}'),
            ),
          ),
        for (final m in cmp.totals)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '• $m',
              style: const TextStyle(color: AppColors.amber, fontWeight: FontWeight.w700),
            ),
          ),
        if (problems.isNotEmpty) ...[
          const SizedBox(height: 6),
          TextField(
            controller: _notes,
            maxLines: 2,
            decoration: InputDecoration(labelText: tr('سبب قبول الفروقات (إلزامي)')),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _accept,
            onChanged: (v) => setState(() => _accept = v ?? false),
            title: const Text('راجعت الفروقات وأؤكد الاستلام بالكميات المدخلة أعلاه'),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: AppColors.emerald, minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.inventory_rounded),
          label: const Text('تأكيد الاستلام وإضافة الأصناف إلى الأصول'),
          onPressed: () async {
            if (problems.isNotEmpty && (!_accept || _notes.text.trim().isEmpty)) {
              return showToast(context, 'اكتب سبب قبول الفروقات وأكّد المراجعة', error: true);
            }
            if (_number.text.trim().isEmpty) return showToast(context, 'أدخل رقم الفاتورة', error: true);
            final created = await runAction(
              context,
              () => a.receive(
                p,
                invoiceNumber: _number.text,
                invoiceDate: _date,
                invoiceTotal: double.tryParse(_total.text.replaceAll(',', '')),
                receivedQty: {for (final e in _qty.entries) e.key: int.tryParse(e.value.text) ?? 0},
                serials: {for (final e in _serials.entries) e.key: e.value.text.split(RegExp(r'[\n,،]+'))},
                notes: problems.isEmpty ? '' : '${_notes.text.trim()} (${problems.join('؛ ')})',
              ),
            );
            if (created != null && context.mounted) {
              showToast(context, created.isEmpty ? 'تم الاستلام' : 'تم الاستلام وإضافة ${created.length} أصل إلى المخزن');
              Navigator.pop(context);
            }
          },
        ),
      ],
    );
  }

  Widget _line(Purchase p, int li, InvoiceCheck? c, bool hasReading) {
    final i = p.items[li];
    final device = i.category != null;
    final ok = c?.ok ?? false;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  !hasReading ? Icons.radio_button_unchecked : (ok ? Icons.check_circle_rounded : Icons.error_outline_rounded),
                  color: !hasReading ? AppColors.muted : (ok ? AppColors.emerald : AppColors.amber),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(i.description, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                Text('المطلوب: ${i.quantity} × ${money(i.unitPrice)}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
              ],
            ),
            if (hasReading && c != null && c.invoiceLine != null && c.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 28),
                child: Text(
                  'في الفاتورة: ${c.description} — ${c.qty} × ${money(c.unitPrice ?? 0)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.sky),
                ),
              ),
            if (c != null && c.problems.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 28),
                child: Text(
                  c.problems.join('، '),
                  style: const TextStyle(fontSize: 12, color: AppColors.amber, fontWeight: FontWeight.w700),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _qty[li],
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: tr('الكمية المستلمة')),
                  ),
                ),
                const SizedBox(width: 10),
                if (device)
                  Expanded(
                    child: TextField(
                      controller: _serials[li],
                      minLines: 1,
                      maxLines: 4,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(labelText: tr('الأرقام التسلسلية (سطر لكل جهاز)')),
                    ),
                  )
                else
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(top: 14),
                      child: Text('ليس جهازاً: لا يُضاف إلى الأصول', style: TextStyle(fontSize: 12, color: AppColors.muted)),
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
