import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/io/xlsx.dart';
import '../../core/org/org_data.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../devices/domain.dart';
import '../employees/domain.dart';
import '../licenses/domain.dart';
import '../sims/domain.dart';
import 'smart_import.dart';

/// Data sets that can be exported to Excel (and imported, except tickets).
enum DataSet {
  devices('الأجهزة', 'assets', true),
  employees('الموظفون', 'employees', true),
  sims('الشرائح', 'sim_cards', true),
  licenses('التراخيص', 'licenses_contracts', true),
  tickets('البلاغات', 'tickets', false);

  const DataSet(this.label, this.table, this.importable);
  final String label;
  final String table;
  final bool importable;

  static DataSet? ofSheet(String name, List<String> headers) {
    for (final d in values) {
      if (name.trim() == d.label) return d;
    }
    // Fall back to the headers when the sheet was renamed.
    for (final d in values.where((d) => d.importable)) {
      if (d.headers.take(2).every(headers.contains)) return d;
    }
    return null;
  }

  List<String> get headers => switch (this) {
    devices => [
      'الرمز',
      'التصنيف',
      'الماركة',
      'الموديل',
      'السيريال',
      'الفرع',
      'الموقع',
      'النظام',
      'المواصفات',
      'الحالة',
      'الرقم الوظيفي للموظف',
      'ملاحظات',
    ],
    employees => ['الرقم الوظيفي', 'الاسم', 'القسم', 'الوظيفة', 'الفرع', 'الهاتف', 'واتساب', 'البريد', 'الحالة', 'ملاحظات'],
    sims => ['رقم الهاتف', 'المشغل', 'الباقة', 'ICCID', 'الفرع', 'الحالة', 'الرقم الوظيفي للموظف', 'ملاحظات'],
    licenses => ['العنوان', 'المورد', 'التصنيف', 'تاريخ البداية', 'تاريخ الانتهاء', 'المرجع'],
    tickets => ['الرقم', 'التاريخ', 'الموظف', 'الفرع', 'التصنيف', 'الأولوية', 'الحالة', 'الوصف', 'موعد الحل', 'تاريخ الحل', 'ملاحظات الحل'],
  };
}

final _date = intl.DateFormat('yyyy-MM-dd');

/// One row of an import, checked before anything is written.
class ImportRow {
  ImportRow(this.line, this.values, this.entity, this.errors, {this.updates = false, this.notes = const []});
  final int line;

  /// Changes made so the row fits (smart import), shown before saving.
  final List<String> notes;
  final Map<String, String> values;
  final Entity? entity;
  final List<String> errors;
  final bool updates;
  bool get ok => errors.isEmpty && entity != null;
}

class ImportPreview {
  ImportPreview(this.set, this.file, this.rows, {this.skipped = const [], this.sheet});
  final DataSet set;
  final String file;
  final List<ImportRow> rows;

  /// Rows the smart import left out because they do not fit the app.
  final List<SkippedRow> skipped;

  /// Sheet name (smart import), for the review.
  final String? sheet;
  int get valid => rows.where((r) => r.ok).length;
  int get invalid => rows.length - valid;
}

class DataIo {
  DataIo(this.ref);
  final Ref ref;

  // ------------------------------------------------------------------ export
  List<List<Object?>> rowsOf(DataSet set, {String branch = Branches.all}) {
    final emps = {for (final e in ref.read(employeesRepo).list()) e.id: e};
    String empCode(String? id) => id == null ? '' : (emps[id]?.code ?? emps[id]?.name ?? '');
    bool inB(String b) => inBranch(branch, b);
    return switch (set) {
      DataSet.devices => [
        for (final d in ref.read(devicesRepo).list().where((d) => inB(d.branch)))
          [
            d.code,
            d.categoryLabel,
            d.brand,
            d.model,
            d.serial,
            Branches.label(d.branch),
            d.location,
            d.osType,
            d.specs ?? d.adminUrl,
            d.status.label,
            empCode(d.assignedEmployeeId),
            d.notes,
          ],
      ],
      DataSet.employees => [
        for (final e in ref.read(employeesRepo).list().where((e) => inB(e.branch)))
          [e.code, e.name, e.department, e.grade, Branches.label(e.branch), e.phone, e.whatsapp, e.email, e.status.label, e.notes],
      ],
      DataSet.sims => [
        for (final s in ref.read(simsRepo).list().where((s) => inB(s.branch)))
          [s.number, s.providerLabel, s.package, s.iccid, Branches.label(s.branch), s.status.label, empCode(s.employeeId), s.owner],
      ],
      DataSet.licenses => [
        for (final l in ref.read(licensesRepo).list())
          [
            l.title,
            l.organization,
            OrgData.label('license_category', l.category),
            _date.format(l.startsOn),
            _date.format(l.expiresOn),
            l.reference,
          ],
      ],
      DataSet.tickets => [
        for (final t in ref.read(ticketsRepo).list().where((t) => inB(t.branch)))
          [
            t.code,
            _date.format(t.createdAt),
            t.employeeName,
            Branches.label(t.branch),
            t.categoryLabel,
            t.priority.label,
            t.status.label,
            t.description,
            _date.format(t.dueAt),
            t.resolvedAt == null ? '' : _date.format(t.resolvedAt!),
            t.resolutionNotes,
          ],
      ],
    };
  }

  Future<Uint8List> export(Set<DataSet> sets, {String branch = Branches.all}) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode('export.run')) throw AccessDenied('لا تملك صلاحية تصدير البيانات');
    final bytes = Xlsx.write({
      for (final s in sets) s.label: [s.headers, ...rowsOf(s, branch: branch)],
    });
    await ref.read(auditServiceProvider).log(u, 'تصدير بيانات Excel', sets.map((s) => s.label).join('، '));
    return bytes;
  }

  /// Empty workbook with the expected columns, plus one example row per sheet.
  Uint8List template() => Xlsx.write({
    for (final s in DataSet.values.where((s) => s.importable))
      s.label: [
        s.headers,
        switch (s) {
          DataSet.devices => [
            'LT-001',
            'لابتوب',
            'Dell',
            'Latitude 5420',
            'SN12345',
            Branches.codes.firstOrNull ?? 'MAIN',
            'الطابق الأول',
            'Windows 11',
            'i5 / 16GB',
            'بالمخزن',
            '',
            '',
          ],
          DataSet.employees => [
            'EMP-001',
            'اسم الموظف',
            'المالية',
            'محاسب',
            Branches.codes.firstOrNull ?? 'MAIN',
            '0500000000',
            '',
            'name@company.com',
            'على رأس العمل',
            '',
          ],
          DataSet.sims => ['0500000000', 'المشغل 1', 'باقة بيانات', '', Branches.codes.firstOrNull ?? 'MAIN', 'نشط', 'EMP-001', ''],
          DataSet.licenses => ['Microsoft 365', 'Microsoft', 'ترخيص برمجيات', '2026-01-01', '2027-01-01', ''],
          DataSet.tickets => <String>[],
        },
      ],
  });

  // ------------------------------------------------------------------ import
  List<ImportPreview> parse(String fileName, Uint8List bytes) {
    final lower = fileName.toLowerCase();
    final Map<String, List<List<String>>> sheets;
    if (lower.endsWith('.csv')) {
      final text = String.fromCharCodes(bytes);
      sheets = {fileName: Xlsx.readCsv(_utf8(bytes) ?? text)};
    } else {
      sheets = Xlsx.read(bytes);
    }
    final out = <ImportPreview>[];
    for (final e in sheets.entries) {
      if (e.value.isEmpty) continue;
      final headers = e.value.first.map((h) => h.trim()).toList();
      final set = DataSet.ofSheet(e.key, headers);
      if (set == null || !set.importable) continue;
      final rows = <ImportRow>[];
      for (var i = 1; i < e.value.length; i++) {
        final cells = e.value[i];
        final v = {for (var c = 0; c < headers.length; c++) headers[c]: c < cells.length ? cells[c].trim() : ''};
        if (v.values.every((x) => x.isEmpty)) continue;
        rows.add(_check(set, i + 1, v));
      }
      out.add(ImportPreview(set, fileName, rows));
    }
    return out;
  }

  static String? _utf8(Uint8List b) {
    try {
      return const Utf8Decoder().convert(b);
    } catch (_) {
      return null;
    }
  }

  T? _enum<T extends Enum>(List<T> values, String text, String Function(T) label, String Function(T) db) {
    if (text.isEmpty) return null;
    for (final v in values) {
      if (label(v) == text || db(v) == text) return v;
    }
    return null;
  }

  DateTime? _parseDate(String s) {
    if (s.isEmpty) return null;
    final n = num.tryParse(s);
    if (n != null && n > 20000 && n < 80000) return DateTime(1899, 12, 30).add(Duration(days: n.toInt())); // Excel serial date
    return DateTime.tryParse(s.replaceAll('/', '-'));
  }

  // ------------------------------------------------------------ smart import
  static const _smartMeta = 'import.smart.maps';

  Map<String, Map<String, dynamic>> _remembered() {
    final raw = ref.read(storeProvider).meta(_smartMeta);
    if (raw == null) return {};
    try {
      return {for (final e in (jsonDecode(raw) as Map).entries) '${e.key}': Map<String, dynamic>.from(e.value as Map)};
    } catch (_) {
      return {};
    }
  }

  /// Reads any Excel / CSV / JSON file and guesses what each sheet holds.
  List<SmartSheet> analyzeAny(String fileName, Uint8List bytes) =>
      SmartImport.analyze(SmartImport.readAny(fileName, bytes), remembered: _remembered());

  /// Keeps the person's column choices for the next file with the same columns.
  void rememberMapping(SmartSheet sheet) {
    final all = _remembered();
    all[sheet.signature] = {
      'set': sheet.set?.name,
      'map': {for (final e in sheet.mapping.entries) '${e.key}': e.value},
    };
    while (all.length > 30) {
      all.remove(all.keys.first);
    }
    ref.read(storeProvider).setMeta(_smartMeta, jsonEncode(all));
  }

  /// Checks a smart sheet as an import. [alsoEmployees] are employee codes or
  /// names that another sheet of the same file adds.
  ImportPreview smartPreview(String file, SmartSheet sheet, {required String defaultBranch, Set<String> alsoEmployees = const {}}) {
    final emps = ref.read(employeesRepo).list();
    final existing = {
      for (final e in emps) ...[e.name, if (e.code != null) e.code!],
    };
    final known = {...existing, ...alsoEmployees};
    final built = SmartImport.build(sheet, defaultBranch: defaultBranch, branchOf: OrgData.siteCodeFor, hasEmployee: known.contains);
    final set = sheet.set!;
    final rows = <ImportRow>[];
    for (final (line, v) in built.rows) {
      final notes = [...?built.notes[line]];
      final holder = v['الرقم الوظيفي للموظف'];
      // A holder this file adds is linked when the employees are saved first.
      final later = holder != null && holder.isNotEmpty && !existing.contains(holder);
      if (later) notes.add('يُربط بالموظف «$holder» بعد استيراده من نفس الملف');
      final r = _check(set, line, later ? {...v, 'الرقم الوظيفي للموظف': ''} : v);
      rows.add(ImportRow(r.line, r.values, r.entity, r.errors, updates: r.updates, notes: notes));
    }
    return ImportPreview(set, file, rows, skipped: built.skipped, sheet: sheet.name);
  }

  /// Employee codes and names a smart sheet of employees would add.
  static Set<String> employeeKeys(SmartSheet sheet) {
    if (sheet.set != DataSet.employees) return const {};
    final out = <String>{};
    for (final r in sheet.rows) {
      sheet.mapping.forEach((c, f) {
        if ((f == 'الرقم الوظيفي' || f == 'الاسم') && c < r.length && r[c].trim().isNotEmpty) out.add(r[c].trim());
      });
    }
    return out;
  }

  ImportRow _check(DataSet set, int line, Map<String, String> v) {
    final errors = <String>[];
    String g(String k) => v[k] ?? '';
    final emps = ref.read(employeesRepo).list();
    String? empId(String code) {
      if (code.isEmpty) return null;
      final e = emps.where((e) => e.code == code || e.name == code).firstOrNull;
      if (e == null) errors.add('موظف غير موجود: $code');
      return e?.id;
    }

    String branch() {
      final b = OrgData.siteCodeFor(g('الفرع'));
      if (b == null) {
        if (g('الفرع').isNotEmpty) errors.add('فرع غير معروف: ${g('الفرع')}');
        return Branches.first;
      }
      return b;
    }

    switch (set) {
      case DataSet.devices:
        if (g('الموديل').isEmpty) errors.add('الموديل مطلوب');
        final existing = ref
            .read(devicesRepo)
            .list()
            .where((d) => (g('الرمز').isNotEmpty && d.code == g('الرمز')) || (g('السيريال').isNotEmpty && d.serial == g('السيريال')))
            .firstOrNull;
        final holder = empId(g('الرقم الوظيفي للموظف'));
        var status =
            _enum(AssetStatus.values, g('الحالة'), (s) => s.label, (s) => s.db) ??
            (holder != null ? AssetStatus.assigned : AssetStatus.inStock);
        if (holder != null) status = AssetStatus.assigned;
        if (holder == null && status == AssetStatus.assigned) status = AssetStatus.inStock;
        final b = branch();
        if (errors.isNotEmpty) return ImportRow(line, v, null, errors);
        return ImportRow(
          line,
          v,
          Device(
            id: existing?.id ?? newId(),
            code: g('الرمز').isEmpty ? existing?.code : g('الرمز'),
            category: OrgData.codeForLabel('asset_category', g('التصنيف').isEmpty ? 'أخرى' : g('التصنيف')),
            brand: g('الماركة'),
            model: g('الموديل'),
            serial: g('السيريال'),
            branch: b,
            location: g('الموقع'),
            osType: g('النظام').isEmpty ? null : g('النظام'),
            specs: g('المواصفات').isEmpty ? null : g('المواصفات'),
            ssid: existing?.ssid,
            adminUrl: existing?.adminUrl,
            assignedEmployeeId: holder,
            status: status,
            notes: g('ملاحظات'),
            hw: existing?.hw ?? const {},
            condition: existing?.condition ?? 'good',
          ),
          errors,
          updates: existing != null,
        );
      case DataSet.employees:
        if (g('الاسم').isEmpty) errors.add('الاسم مطلوب');
        final existing = emps.where((e) => g('الرقم الوظيفي').isNotEmpty && e.code == g('الرقم الوظيفي')).firstOrNull;
        final b = branch();
        if (g('البريد').isNotEmpty && !g('البريد').contains('@')) errors.add('بريد غير صحيح');
        if (errors.isNotEmpty) return ImportRow(line, v, null, errors);
        return ImportRow(
          line,
          v,
          Employee(
            id: existing?.id ?? newId(),
            code: g('الرقم الوظيفي').isEmpty ? null : g('الرقم الوظيفي'),
            name: g('الاسم'),
            department: g('القسم'),
            grade: g('الوظيفة'),
            branch: b,
            phone: g('الهاتف'),
            whatsapp: g('واتساب'),
            email: g('البريد'),
            literacy: existing?.literacy ?? Literacy.good,
            status: _enum(EmploymentStatus.values, g('الحالة'), (s) => s.label, (s) => s.db) ?? EmploymentStatus.active,
            notes: g('ملاحظات'),
          ),
          errors,
          updates: existing != null,
        );
      case DataSet.sims:
        if (g('رقم الهاتف').isEmpty) errors.add('رقم الهاتف مطلوب');
        final existing = ref.read(simsRepo).list().where((s) => s.number == g('رقم الهاتف')).firstOrNull;
        final holder = empId(g('الرقم الوظيفي للموظف'));
        final b = branch();
        if (errors.isNotEmpty) return ImportRow(line, v, null, errors);
        return ImportRow(
          line,
          v,
          Sim(
            id: existing?.id ?? newId(),
            provider: OrgData.codeForLabel('sim_provider', g('المشغل')),
            number: g('رقم الهاتف'),
            iccid: g('ICCID'),
            package: g('الباقة'),
            owner: g('ملاحظات'),
            employeeId: holder,
            branch: b,
            status: _enum(SimStatus.values, g('الحالة'), (s) => s.label, (s) => s.db) ?? SimStatus.active,
          ),
          errors,
          updates: existing != null,
        );
      case DataSet.licenses:
        if (g('العنوان').isEmpty) errors.add('العنوان مطلوب');
        final start = _parseDate(g('تاريخ البداية')) ?? DateTime.now();
        final end = _parseDate(g('تاريخ الانتهاء'));
        if (end == null) errors.add('تاريخ الانتهاء مطلوب بالصيغة 2027-01-31');
        final existing = ref.read(licensesRepo).list().where((l) => l.title == g('العنوان')).firstOrNull;
        if (errors.isNotEmpty) return ImportRow(line, v, null, errors);
        return ImportRow(
          line,
          v,
          License(
            id: existing?.id ?? newId(),
            title: g('العنوان'),
            organization: g('المورد'),
            category: OrgData.codeForLabel('license_category', g('التصنيف')),
            startsOn: start,
            expiresOn: end!,
            reference: g('المرجع'),
          ),
          errors,
          updates: existing != null,
        );
      case DataSet.tickets:
        return ImportRow(line, v, null, ['البلاغات لا تُستورد']);
    }
  }

  Repository<Entity> _repo(DataSet s) => switch (s) {
    DataSet.devices => ref.read(devicesRepo),
    DataSet.employees => ref.read(employeesRepo),
    DataSet.sims => ref.read(simsRepo),
    DataSet.licenses => ref.read(licensesRepo),
    DataSet.tickets => ref.read(ticketsRepo),
  };

  /// Writes the valid rows and records the batch so it can be undone.
  Future<int> commit(ImportPreview p) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode('import.write')) throw AccessDenied('لا تملك صلاحية استيراد البيانات');
    final store = ref.read(storeProvider);
    final created = <String>[];
    var n = 0;
    for (final r in p.rows.where((r) => r.ok)) {
      if (!r.updates) created.add(r.entity!.id);
      _repo(p.set).save(r.entity!);
      n++;
    }
    store.put(importsTable, {
      'id': newId(),
      'set': p.set.name,
      'file': p.file,
      'rows': n,
      'created': created,
      'by': u.name,
      'at': DateTime.now().toIso8601String(),
    }, dirty: false);
    await ref.read(auditServiceProvider).log(u, 'استيراد بيانات Excel', '${p.set.label}: $n صف من ${p.file}');
    return n;
  }

  static const importsTable = '_imports';

  List<Map<String, dynamic>> history() => ref.read(storeProvider).all(importsTable)..sort((a, b) => '${b['at']}'.compareTo('${a['at']}'));

  /// Removes the rows an import added (updated rows are kept).
  Future<int> undo(Map<String, dynamic> batch) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode('import.write')) throw AccessDenied('لا تملك صلاحية التراجع عن الاستيراد');
    final set = DataSet.values.byName(batch['set'] as String);
    final ids = List<String>.from(batch['created'] as List? ?? const []);
    for (final id in ids) {
      _repo(set).delete(id);
    }
    ref.read(storeProvider).hardDelete(importsTable, batch['id'] as String);
    await ref.read(auditServiceProvider).log(u, 'تراجع عن استيراد', '${set.label}: ${ids.length} صف');
    return ids.length;
  }
}

final dataIoProvider = Provider((ref) => DataIo(ref));
