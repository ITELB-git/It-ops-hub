import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/io/xlsx.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/storage/repository.dart';
import 'package:it_ops_hub/features/alerts/alerts.dart';
import 'package:it_ops_hub/features/custody/application.dart';
import 'package:it_ops_hub/features/devices/application.dart';
import 'package:it_ops_hub/features/devices/domain.dart';
import 'package:it_ops_hub/features/employees/domain.dart';
import 'package:it_ops_hub/features/reports/data_io.dart';
import 'package:it_ops_hub/features/tickets/application.dart';
import 'package:it_ops_hub/features/tickets/domain.dart';

import 'fixtures/sample_data.dart';

Future<ProviderContainer> _signedIn(AppRole role) async {
  final store = SqliteLocalStore.memory();
  loadSampleData(store);
  final auth = LocalAuthService(store);
  await auth.createUser(name: 'u', role: role, pin: '1234');
  final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
  await c.read(sessionProvider.notifier).signIn(auth.users.single['id'] as String, '1234');
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  test('xlsx writes and reads back Arabic text, numbers and empty cells', () {
    final bytes = Xlsx.write({
      'الأجهزة': [
        ['الرمز', 'الموديل', 'العدد'],
        ['A-1', 'لابتوب <i5> & "Pro"', 3],
        ['A-2', null, ''],
      ],
    });
    final back = Xlsx.read(bytes);
    expect(back.keys, ['الأجهزة']);
    expect(back['الأجهزة']![1], ['A-1', 'لابتوب <i5> & "Pro"', '3']);
    expect(back['الأجهزة']![2].first, 'A-2');
    expect(Xlsx.readCsv('a,"b, c"\n1,"say ""hi"""'), [
      ['a', 'b, c'],
      ['1', 'say "hi"'],
    ]);
  });

  test('export → import round trip updates instead of duplicating, and undo removes new rows', () async {
    final c = await _signedIn(AppRole.itManager);
    final io = c.read(dataIoProvider);
    final before = c.read(employeesRepo).list().length;
    final file = await io.export({DataSet.employees});
    var previews = io.parse('employees.xlsx', file);
    expect(previews.single.set, DataSet.employees);
    expect(previews.single.invalid, 0);
    expect(previews.single.rows.every((r) => r.updates), isTrue);
    await io.commit(previews.single);
    expect(c.read(employeesRepo).list().length, before);

    // A new employee in a CSV, then undo.
    final headers = DataSet.employees.headers.join(',');
    final csv = '$headers\nEMP-99,موظف مستورد${',' * (DataSet.employees.headers.length - 2)}';
    previews = io.parse('new.csv', Uint8List.fromList(utf8.encode(csv)));
    expect(previews.single.valid, 1);
    expect(previews.single.rows.single.updates, isFalse);
    await io.commit(previews.single);
    expect(c.read(employeesRepo).list().length, before + 1);
    final batch = io.history().first;
    await io.undo(batch);
    expect(c.read(employeesRepo).list().length, before);
  });

  test('help desk can export but not import', () async {
    final c = await _signedIn(AppRole.helpDesk);
    final io = c.read(dataIoProvider);
    expect(await io.export({DataSet.devices}), isNotEmpty);
    final p = io.parse('devices.xlsx', io.template());
    await expectLater(io.commit(p.first), throwsA(isA<AccessDenied>()));
  });

  test('assigning a received ticket starts work; overdue tickets raise an alert', () async {
    final c = await _signedIn(AppRole.itManager);
    final e = c.read(employeesRepo).list().first;
    final t = await c.read(ticketActionsProvider).open(e, 'printer', 'لا يطبع', priority: TicketPriority.critical);
    final me = c.read(sessionProvider)!.id;
    await c.read(ticketActionsProvider).assign(t, me);
    final saved = c.read(ticketsRepo).byId(t.id)!;
    expect(saved.assignedTo, me);
    expect(saved.status, TicketStatus.inProgress);

    // Move its due time into the past.
    final store = c.read(storeProvider);
    store.put('tickets', {
      ...store.get('tickets', t.id)!,
      'sla_due_at': DateTime.now().subtract(const Duration(hours: 1)).toUtc().toIso8601String(),
    });
    final sub = c.listen(alertsProvider, (_, _) {});
    await pumpEventQueue();
    expect(sub.read().any((a) => a.route == '/tickets' && a.level == AlertLevel.critical), isTrue);
  });

  group('signed custody forms', () {
    Map<String, dynamic> expected() => {
      'employee': {'name': 'موظف تجريبي 1', 'code': 'EMP-01'},
      'assets': [
        {'id': 'a1', 'tag': 'LT-1', 'model': 'Laptop', 'serial': 'SN-ABC-1'},
        {'id': 'a2', 'tag': 'PH-1', 'model': 'Phone', 'serial': '3522110'},
      ],
      'sims': [
        {'id': 's1', 'number': '+249 912 345 678', 'iccid': ''},
      ],
    };

    test('a faithful reading has no differences', () {
      final found = {
        'employee': {'name': 'موظف تجريبي 1', 'code': 'emp 01'},
        'assets': [
          {'serial': 'sn abc 1'},
          {'tag': 'PH-1', 'serial': '35-22-110'},
        ],
        'sims': [
          {'number': '0912345678'},
        ],
        'accessories': [],
        'signature_present': true,
      };
      expect(compareCustody(expected(), found), isEmpty);
    });

    test('missing signature, changed serial and extra device are reported', () {
      final found = {
        'employee': {'name': 'شخص آخر', 'code': 'EMP-01'},
        'assets': [
          {'tag': 'LT-1', 'serial': 'SN-XYZ-9'},
          {'serial': 'NEW-1', 'model': 'Tablet'},
        ],
        'sims': [],
        'accessories': [
          {'asset_tag': 'LT-1', 'type': 'bag', 'present': false},
        ],
        'signature_present': false,
      };
      final d = compareCustody(expected(), found);
      final fields = d.map((m) => m.field).toList();
      expect(fields, containsAll(['signature', 'employee.name', 'assets[a1].serial', 'assets[a2]', 'sims[s1]']));
      expect(
        d.where((m) => m.blocking).map((m) => m.field),
        containsAll(['signature', 'employee.name', 'assets[a1].serial', 'assets[a2]']),
      );
      expect(d.any((m) => m.label == 'جهاز في النموذج غير مسجل'), isTrue);
      expect(d.any((m) => m.label == 'ملحق ناقص'), isTrue);
    });

    test('upload → manual reading → verify → approve applies returns to the employee file', () async {
      final c = await _signedIn(AppRole.itManager);
      final emp = c.read(employeesRepo).list().firstWhere((e) => c.read(devicesRepo).list().any((d) => d.assignedEmployeeId == e.id));
      final a = c.read(custodyDocActionsProvider);
      var doc = await a.uploadSigned(
        employee: emp,
        kind: ClearanceKind.clearance,
        fileName: 'scan.jpg',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(doc.status, ClearanceStatus.uploaded);
      expect(doc.signedFileSha256, hasLength(64));
      expect(await a.signedFile(doc), [1, 2, 3]);
      expect(await a.extract(doc), isFalse); // standalone: manual reading

      // Without a signature it cannot be verified.
      final exp = doc.expected;
      final reading = {
        'employee': exp['employee'],
        'assets': [
          for (final x in exp['assets'] as List) {...(x as Map<String, dynamic>), 'returned': true},
        ],
        'sims': exp['sims'],
        'accessories': [],
        'signature_present': false,
      };
      doc = await a.saveReading(doc, reading, provider: 'manual');
      await expectLater(a.verify(doc), throwsStateError);
      doc = await a.saveReading(doc, {...reading, 'signature_present': true}, provider: 'manual');
      await expectLater(a.approve(doc), throwsStateError); // must be verified first
      doc = await a.verify(doc);
      expect(doc.status, ClearanceStatus.verified);
      doc = await a.approve(doc);
      expect(doc.status, ClearanceStatus.approved);
      expect(c.read(devicesRepo).list().where((d) => d.assignedEmployeeId == emp.id), isEmpty);
      expect(c.read(movementsRepo).list().any((m) => m.docId == doc.id && m.action == 'clearance'), isTrue);
    });

    test('help desk cannot approve', () async {
      final c = await _signedIn(AppRole.helpDesk);
      final emp = c.read(employeesRepo).list().first;
      final doc = ClearanceDoc(
        id: newId(),
        employeeId: emp.id,
        kind: ClearanceKind.handover,
        status: ClearanceStatus.verified,
        createdAt: DateTime.now(),
      );
      await expectLater(c.read(custodyDocActionsProvider).approve(doc), throwsA(isA<AccessDenied>()));
    });
  });

  test('laptop specs are kept, and a transfer between employees is logged', () async {
    final c = await _signedIn(AppRole.itManager);
    final emps = c.read(employeesRepo).list();
    final d = Device(
      id: newId(),
      category: 'laptop',
      model: 'ThinkPad',
      branch: c.read(employeesRepo).list().first.branch,
      hw: const {'cpu': 'Core i5', 'ram': '8GB', 'storage': '256GB SSD', 'gpu': 'dedicated', 'gpu_model': 'MX550', 'screen': '14'},
      condition: 'new',
    );
    final a = c.read(deviceActionsProvider);
    await a.save(d);
    final saved = c.read(devicesRepo).byId(d.id)!;
    expect(saved.hwSummary, 'Core i5 · 8GB RAM · 256GB SSD · كرت شاشة MX550 · شاشة 14 بوصة');
    expect(saved.condition, 'new');
    await a.save(saved.copyWith(assignedEmployeeId: emps[0].id));
    await a.save(c.read(devicesRepo).byId(d.id)!.copyWith(assignedEmployeeId: emps[1].id));
    final moves = c.read(movementsRepo).list().where((m) => m.assetId == d.id).map((m) => '${m.action}:${m.employeeId}').toList();
    expect(moves, containsAll(['handover:${emps[0].id}', 'return:${emps[0].id}', 'transfer:${emps[1].id}']));
    expect(c.read(devicesRepo).byId(d.id)!.hw['cpu'], 'Core i5');
  });
}
