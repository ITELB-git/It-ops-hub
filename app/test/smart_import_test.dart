import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/io/xlsx.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/features/devices/domain.dart';
import 'package:it_ops_hub/features/reports/data_io.dart';
import 'package:it_ops_hub/features/reports/smart_import.dart';
import 'package:it_ops_hub/features/sims/domain.dart';

Future<ProviderContainer> _manager() async {
  final store = SqliteLocalStore.memory();
  OrgData.attach(store);
  store.putMany('sites', [
    {'id': 'site-main', 'code': 'MAIN', 'name_ar': 'المقر الرئيسي', 'is_active': true},
    {'id': 'site-b2', 'code': 'B2', 'name_ar': 'الفرع الثاني', 'is_active': true},
  ]);
  final auth = LocalAuthService(store);
  await auth.createUser(name: 'u', role: AppRole.itManager, pin: '1234');
  final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
  await c.read(sessionProvider.notifier).signIn(auth.users.single['id'] as String, '1234');
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  test('ERP workbook: finds headers under a title, keeps IT rows, links holders from the same file', () async {
    final c = await _manager();
    final io = c.read(dataIoProvider);
    // An Odoo-like export with English columns and a title row.
    final bytes = Xlsx.write({
      'hr.employee': [
        ['Employees export — 2026'],
        ['Employee Name', 'Badge ID', 'Work Email', 'Department', 'Job Position', 'Work Mobile', 'Branch', 'Active'],
        ['Sara Ali', 'E-100', 'sara@example.com', 'Finance', 'Accountant', '0911000001', 'B2', 'True'],
        ['Omar Hassan', 'E-101', 'not-an-email', 'Sales', 'Sales rep', '0911000002', 'Atlantis', 'True'],
        ['', '', '', '', '', '', '', ''],
      ],
      'Assets': [
        ['Asset Name', 'Category', 'Serial Number', 'Assigned To', 'State', 'Location', 'Purchase Value'],
        ['Dell Latitude 5440', 'Computer / Laptop', 'SN-1', 'E-100', 'In Use', 'Floor 2', '1200'],
        ['Office chair', 'Furniture', 'CH-9', '', 'In Use', 'Floor 2', '90'],
        ['Toyota Hilux', 'Vehicles', 'VIN-1', '', 'Active', 'Yard', '30000'],
        ['HP LaserJet M404', '', 'PR-7', '', 'Available', 'Floor 1', '300'],
        ['Unknown Thing', '', 'X-1', 'Nobody', 'Broken', '', ''],
        ['Total', '', '', '', '', '', '31590'],
      ],
    });
    final sheets = io.analyzeAny('odoo_export.xlsx', bytes);
    expect(sheets.map((s) => s.set), [DataSet.employees, DataSet.devices]);
    final emp = sheets.first;
    expect(emp.headerRow, 1, reason: 'the title row is skipped');
    expect(emp.mapping.values, containsAll(['الاسم', 'الرقم الوظيفي', 'البريد', 'القسم', 'الوظيفة', 'الهاتف', 'الفرع', 'الحالة']));
    final assets = sheets.last;
    expect(assets.mapping.values, containsAll(['الموديل', 'التصنيف', 'السيريال', 'الرقم الوظيفي للموظف', 'الحالة', 'الموقع']));
    expect(assets.mapping[6], isNull, reason: 'purchase value has no place in the app');

    final ep = io.smartPreview('f', emp, defaultBranch: 'MAIN');
    expect(ep.valid, 2);
    expect(ep.rows.last.notes.join(), allOf(contains('Atlantis'), contains('not-an-email')));

    final ap = io.smartPreview('f', assets, defaultBranch: 'MAIN', alsoEmployees: DataIo.employeeKeys(emp));
    expect(ap.skipped.map((s) => s.reason).join('|'), allOf(contains('Furniture'), contains('Vehicles'), contains('إجمالي')));
    expect(ap.valid, 3, reason: '${ap.skipped.map((s) => s.reason)} ${ap.rows.map((r) => r.errors)}');

    // Import in the right order: employees first, so the laptop finds Sara.
    await io.commit(ep);
    await io.commit(io.smartPreview('f', assets, defaultBranch: 'MAIN'));
    final emps = c.read(employeesRepo).list();
    final sara = emps.firstWhere((e) => e.code == 'E-100');
    expect(sara.branch, 'B2');
    expect(emps.firstWhere((e) => e.code == 'E-101').branch, 'MAIN');
    final devices = c.read(devicesRepo).list();
    final laptop = devices.firstWhere((d) => d.serial == 'SN-1');
    expect(laptop.category, 'laptop');
    expect(laptop.assignedEmployeeId, sara.id);
    expect(laptop.status, AssetStatus.assigned);
    final printer = devices.firstWhere((d) => d.serial == 'PR-7');
    expect(printer.category, 'printer');
    expect(printer.status, AssetStatus.inStock);
    final odd = devices.firstWhere((d) => d.serial == 'X-1');
    expect(odd.assignedEmployeeId, isNull);
    expect(odd.status, AssetStatus.maintenance);
    expect(devices.where((d) => d.serial == 'CH-9' || d.serial == 'VIN-1'), isEmpty);
  });

  test('CSV with semicolons (SIMs) and JSON from an ERP (licenses), and the choice is remembered', () async {
    final c = await _manager();
    final io = c.read(dataIoProvider);
    final csv = 'MSISDN;Carrier;Rate Plan;ICCID;Status\n+249 91 234 5678;Zain;Data 50GB;8924900000000001;Active\nN/A;;;;\n';
    final sims = io.analyzeAny('lines.csv', Uint8List.fromList(utf8.encode(csv)));
    expect(sims.single.set, DataSet.sims);
    final sp = io.smartPreview('lines.csv', sims.single, defaultBranch: 'MAIN');
    expect(sp.valid, 1);
    expect(sp.skipped.single.reason, contains('ليس رقم هاتف'));
    await io.commit(sp);
    final sim = c.read(simsRepo).list().single;
    expect(sim.number, '+249912345678');
    expect(sim.status, SimStatus.active);

    final json = jsonEncode({
      'records': [
        {
          'name': 'Microsoft 365 Business',
          'partner_id': [5, 'Microsoft'],
          'date_start': '01/01/2027',
          'date_end': '31/12/2027',
        },
        {'name': 'Old contract', 'partner_id': false, 'date_start': false, 'date_end': false},
      ],
    });
    final lic = io.analyzeAny('contracts.json', Uint8List.fromList(utf8.encode(json)));
    expect(lic.single.set, DataSet.licenses);
    final lp = io.smartPreview('contracts.json', lic.single, defaultBranch: 'MAIN');
    expect(lp.valid, 1);
    expect(lp.skipped.single.reason, contains('تاريخ انتهاء'));
    await io.commit(lp);
    final l = c.read(licensesRepo).list().single;
    expect(l.organization, 'Microsoft');
    expect(l.expiresOn, DateTime(2027, 12, 31));

    // The person maps a column by hand once; the same columns come back mapped.
    final s = lic.single;
    final notes = s.headers.indexOf('partner_id');
    s.mapping[notes] = null;
    io.rememberMapping(s);
    final again = io.analyzeAny('contracts.json', Uint8List.fromList(utf8.encode(json)));
    expect(again.single.mapping[notes], isNull);
    expect(again.single.set, DataSet.licenses);
  });

  test('a sheet that is not about IT is left out', () {
    final sheets = SmartImport.analyze({
      'Payroll': [
        ['Month', 'Gross', 'Net', 'Tax'],
        ['2026-11', '1000', '800', '200'],
      ],
    });
    expect(sheets.single.set, isNull);
    expect(SmartImport.categoryOf('Office Furniture'), '');
    expect(SmartImport.categoryOf('ThinkPad T14'), 'laptop');
    expect(SmartImport.categoryOf('طابعة ليزر'), 'printer');
    expect(SmartImport.isoDate('31.12.2027'), '2027-12-31');
    expect(SmartImport.isoDate('46387'), isNotNull);
  });
}
