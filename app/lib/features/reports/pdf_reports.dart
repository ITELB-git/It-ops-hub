import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/app_config.dart';
import '../../core/config/branches.dart';
import '../../core/config/org_settings.dart';
import '../../core/org/org_data.dart';
import '../devices/domain.dart';
import '../employees/custody.dart';
import '../employees/domain.dart';
import '../licenses/domain.dart';
import '../tickets/domain.dart';

enum PdfReport {
  inventory('جرد الأصول', 'كل الأجهزة بحالتها وفرعها ومن تسلّمها'),
  custody('تقرير العهد', 'ما بعهدة كل موظف من أجهزة وشرائح وملحقات ونواقص'),
  tickets('تقرير البلاغات', 'ملخص البلاغات والالتزام بمواعيد الحل خلال الفترة'),
  licenses('تقرير التراخيص', 'التراخيص والعقود ومواعيد انتهائها');

  const PdfReport(this.title, this.description);
  final String title;
  final String description;
}

final _d = intl.DateFormat('yyyy/MM/dd');
const _navy = PdfColor.fromInt(0xFF0F2942);
const _sky = PdfColor.fromInt(0xFF0284C7);
const _soft = PdfColor.fromInt(0xFFF1F5FA);

class ReportData {
  ReportData({
    required this.devices,
    required this.employees,
    required this.custody,
    required this.tickets,
    required this.licenses,
    required this.branch,
    this.from,
  });
  final List<Device> devices;
  final List<Employee> employees;
  final Map<String, Custody> custody;
  final List<Ticket> tickets;
  final List<License> licenses;
  final String branch;
  final DateTime? from;
}

Future<Uint8List> buildReport(PdfReport r, ReportData data, {String by = ''}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Cairo-700.ttf'));
  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
    title: r.title,
    author: AppConfig.appName,
  );
  final now = DateTime.now();
  final scope = [Branches.label(data.branch), if (data.from != null) 'من ${_d.format(data.from!)} إلى ${_d.format(now)}'].join(' • ');

  pw.Widget header(pw.Context ctx) => pw.Column(
    children: [
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: pw.BoxDecoration(color: _navy, borderRadius: pw.BorderRadius.circular(8)),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  r.title,
                  style: pw.TextStyle(color: PdfColors.white, fontSize: 16, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text('${OrgSettings.printedHeader} • $scope', style: const pw.TextStyle(color: PdfColors.white, fontSize: 9)),
              ],
            ),
            pw.Text(
              '${AppConfig.appName}\n${_d.format(now)}',
              textAlign: pw.TextAlign.left,
              style: const pw.TextStyle(color: PdfColors.white, fontSize: 9),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 12),
    ],
  );

  pw.Widget footer(pw.Context ctx) => pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
    children: [
      pw.Text(by.isEmpty ? '' : 'أعدّه: $by', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
      pw.Text('صفحة ${ctx.pageNumber} من ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
    ],
  );

  pw.Widget kpi(String label, String value, [PdfColor color = _sky]) => pw.Expanded(
    child: pw.Container(
      margin: const pw.EdgeInsets.symmetric(horizontal: 3),
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: _soft,
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border(right: pw.BorderSide(color: color, width: 3)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
          pw.Text(
            value,
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _navy),
          ),
        ],
      ),
    ),
  );

  pw.Widget table(List<String> headers, List<List<String>> rows, {Map<int, pw.TableColumnWidth>? widths}) => rows.isEmpty
      ? pw.Padding(
          padding: const pw.EdgeInsets.all(12),
          child: pw.Text('لا توجد بيانات', style: const pw.TextStyle(color: PdfColors.grey600)),
        )
      : pw.TableHelper.fromTextArray(
          headers: headers,
          data: rows,
          columnWidths: widths,
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white, fontSize: 9),
          headerDecoration: const pw.BoxDecoration(color: _navy),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          cellAlignment: pw.Alignment.centerRight,
          headerAlignment: pw.Alignment.centerRight,
          oddRowDecoration: const pw.BoxDecoration(color: _soft),
          border: null,
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        );

  final empName = {for (final e in data.employees) e.id: e.name};
  final body = <pw.Widget>[];
  switch (r) {
    case PdfReport.inventory:
      final ds = [...data.devices]..sort((a, b) => a.categoryLabel.compareTo(b.categoryLabel));
      int n(AssetStatus s) => ds.where((d) => d.status == s).length;
      body
        ..add(
          pw.Row(
            children: [
              kpi('إجمالي الأجهزة', '${ds.length}'),
              kpi('مسلَّمة لموظفين', '${n(AssetStatus.assigned)}', PdfColors.purple),
              kpi('بالمخزن', '${n(AssetStatus.inStock)}', PdfColors.green),
              kpi('في الصيانة', '${n(AssetStatus.maintenance)}', PdfColors.orange),
              kpi('خارج الخدمة / مفقود', '${n(AssetStatus.retired) + n(AssetStatus.lostStolen)}', PdfColors.red),
            ],
          ),
        )
        ..add(pw.SizedBox(height: 12))
        ..add(
          table(
            ['الرمز', 'التصنيف', 'الجهاز', 'السيريال', 'الفرع', 'الحالة', 'العهدة'],
            [
              for (final d in ds)
                [
                  d.code ?? '-',
                  d.categoryLabel,
                  [d.brand, d.model].where((x) => x.isNotEmpty).join(' '),
                  d.serial,
                  Branches.label(d.branch),
                  d.status.label,
                  empName[d.assignedEmployeeId] ?? '',
                ],
            ],
          ),
        );
    case PdfReport.custody:
      final es = data.employees.where((e) => !(data.custody[e.id]?.isEmpty ?? true)).toList()..sort((a, b) => a.name.compareTo(b.name));
      final missing = es.where((e) => !(data.custody[e.id]?.complete ?? true)).length;
      body
        ..add(
          pw.Row(
            children: [
              kpi('موظفون لديهم عهدة', '${es.length}'),
              kpi('أجهزة مسلَّمة', '${es.fold<int>(0, (n, e) => n + data.custody[e.id]!.devices.length)}', PdfColors.purple),
              kpi('شرائح مسلَّمة', '${es.fold<int>(0, (n, e) => n + data.custody[e.id]!.sims.length)}', PdfColors.green),
              kpi('عهد ناقصة', '$missing', PdfColors.red),
            ],
          ),
        )
        ..add(pw.SizedBox(height: 12))
        ..add(
          table(
            ['الموظف', 'الرقم الوظيفي', 'الفرع', 'الأجهزة', 'الشرائح', 'حالة العهدة'],
            [
              for (final e in es)
                [
                  e.name,
                  e.code ?? '',
                  Branches.label(e.branch),
                  data.custody[e.id]!.devices
                      .map((d) => [d.categoryLabel, d.model, if (d.serial.isNotEmpty) '(${d.serial})'].join(' '))
                      .join('\n'),
                  data.custody[e.id]!.sims.map((s) => '${s.providerLabel} ${s.number}').join('\n'),
                  data.custody[e.id]!.statusText,
                ],
            ],
            widths: {
              0: const pw.FlexColumnWidth(2),
              3: const pw.FlexColumnWidth(3),
              4: const pw.FlexColumnWidth(2),
              5: const pw.FlexColumnWidth(2),
            },
          ),
        );
    case PdfReport.tickets:
      final ts = data.tickets.where((t) => data.from == null || t.createdAt.isAfter(data.from!)).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final closed = ts.where((t) => !t.isOpen && t.resolvedAt != null).toList();
      final onTime = closed.where((t) => !t.resolvedAt!.isAfter(t.dueAt)).length;
      final avgH = closed.isEmpty ? 0 : closed.fold<int>(0, (n, t) => n + t.resolvedAt!.difference(t.createdAt).inHours) ~/ closed.length;
      final byCat = <String, int>{};
      for (final t in ts) {
        byCat[t.categoryLabel] = (byCat[t.categoryLabel] ?? 0) + 1;
      }
      body
        ..add(
          pw.Row(
            children: [
              kpi('عدد البلاغات', '${ts.length}'),
              kpi('مغلقة', '${closed.length}', PdfColors.green),
              kpi('مفتوحة', '${ts.where((t) => t.isOpen).length}', PdfColors.orange),
              kpi('حُلّت في موعدها', closed.isEmpty ? '-' : '${(onTime * 100 / closed.length).round()}%', PdfColors.purple),
              kpi('متوسط مدة الحل', '$avgH ساعة'),
            ],
          ),
        )
        ..add(pw.SizedBox(height: 12))
        ..add(
          pw.Text(
            'حسب التصنيف',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: _navy),
          ),
        )
        ..add(pw.SizedBox(height: 4))
        ..add(
          table(
            ['التصنيف', 'العدد'],
            [
              for (final e in (byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))) [e.key, '${e.value}'],
            ],
          ),
        )
        ..add(pw.SizedBox(height: 12))
        ..add(
          pw.Text(
            'تفاصيل البلاغات',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: _navy),
          ),
        )
        ..add(pw.SizedBox(height: 4))
        ..add(
          table(
            ['الرقم', 'التاريخ', 'الموظف', 'التصنيف', 'الأولوية', 'الحالة', 'الوصف'],
            [
              for (final t in ts)
                [t.code, _d.format(t.createdAt), t.employeeName, t.categoryLabel, t.priority.label, t.status.label, t.description],
            ],
            widths: {6: const pw.FlexColumnWidth(3)},
          ),
        );
    case PdfReport.licenses:
      final ls = [...data.licenses]..sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
      body
        ..add(
          pw.Row(
            children: [
              kpi('عدد التراخيص', '${ls.length}'),
              kpi('منتهية', '${ls.where((l) => l.isExpired).length}', PdfColors.red),
              kpi('تنتهي قريباً', '${ls.where((l) => l.isUrgent && !l.isExpired).length}', PdfColors.orange),
              kpi('سارية', '${ls.where((l) => !l.isUrgent).length}', PdfColors.green),
            ],
          ),
        )
        ..add(pw.SizedBox(height: 12))
        ..add(
          table(
            ['الترخيص', 'المورد', 'التصنيف', 'البداية', 'الانتهاء', 'المتبقي'],
            [
              for (final l in ls)
                [
                  l.title,
                  l.organization,
                  OrgData.label('license_category', l.category),
                  _d.format(l.startsOn),
                  _d.format(l.expiresOn),
                  l.isExpired ? 'منتهٍ' : '${l.daysLeft} يوم',
                ],
            ],
          ),
        );
  }

  doc.addPage(
    pw.MultiPage(
      pageFormat: r == PdfReport.inventory || r == PdfReport.custody || r == PdfReport.tickets
          ? PdfPageFormat.a4.landscape
          : PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(24),
      header: header,
      footer: footer,
      build: (_) => body,
    ),
  );
  return doc.save();
}
