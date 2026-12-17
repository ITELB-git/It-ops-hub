import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/io/xlsx.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/signing/e_signature.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/storage/repository.dart';
import 'package:it_ops_hub/features/alerts/alerts.dart';
import 'package:it_ops_hub/features/custody/application.dart';
import 'package:it_ops_hub/features/devices/application.dart';
import 'package:it_ops_hub/features/devices/device_files.dart';
import 'package:it_ops_hub/features/devices/domain.dart';
import 'package:it_ops_hub/core/config/org_settings.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/features/employees/application.dart';
import 'package:it_ops_hub/features/employees/domain.dart';
import 'package:it_ops_hub/features/procurement/application.dart';
import 'package:it_ops_hub/features/procurement/domain.dart';
import 'package:it_ops_hub/features/procurement/inquiry.dart';
import 'package:it_ops_hub/features/procurement/payment_request.dart';
import 'package:it_ops_hub/features/procurement/vendor.dart';
import 'package:it_ops_hub/features/reports/data_io.dart';
import 'package:it_ops_hub/features/sims/bills.dart';
import 'package:it_ops_hub/features/strategy/application.dart';
import 'package:it_ops_hub/features/strategy/domain.dart';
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

    test('an approved return form puts the devices back in the IT store of their branch', () async {
      final c = await _signedIn(AppRole.itManager);
      final emp = c.read(employeesRepo).list().firstWhere((e) => c.read(devicesRepo).list().any((d) => d.assignedEmployeeId == e.id));
      final held = c.read(devicesRepo).list().where((d) => d.assignedEmployeeId == emp.id).toList();
      final a = c.read(custodyDocActionsProvider);
      var doc = await a.uploadSigned(employee: emp, kind: ClearanceKind.returned, fileName: 'r.jpg', bytes: Uint8List.fromList([1]));
      final exp = doc.expected;
      // The signed copy lists the devices without ticking anything: a return form returns them.
      doc = await a.saveReading(doc, {
        'employee': exp['employee'],
        'assets': [
          for (final d in held) {'id': d.id, 'tag': d.code, 'serial': d.serial, 'model': d.model},
        ],
        'sims': exp['sims'],
        'accessories': [],
        'missing_items_notes': 'شاحن',
        'signature_present': true,
      }, provider: 'manual');
      doc = await a.verify(doc);
      doc = await a.approve(doc);
      for (final d0 in held) {
        final d = c.read(devicesRepo).byId(d0.id)!;
        expect(d.assignedEmployeeId, isNull);
        expect(d.status, AssetStatus.inStock);
        expect(d.location, itStoreLocation);
        expect(d.branch, d0.branch);
        final ev = c.read(assetEventsRepo).list().where((e) => e.assetId == d.id && e.type == AssetEventType.returned).single;
        expect(ev.summary, contains(emp.name));
        expect(ev.summary, contains('النواقص: شاحن'));
      }
    });

    test('signed on the screen: employee live, IT with the saved signature; evidence kept', () async {
      final c = await _signedIn(AppRole.itManager);
      final emp = c.read(employeesRepo).list().firstWhere((e) => c.read(devicesRepo).list().any((d) => d.assignedEmployeeId == e.id));
      final png = base64Decode(_png1x1);
      final sig = c.read(eSignaturesProvider);
      await expectLater(sig.savedMark(SignerRole.itStaff), throwsStateError); // nothing saved yet
      await sig.saveMine(png);
      expect(await sig.mine(), png);
      final it = await sig.savedMark(SignerRole.itStaff);
      expect(it.method, SignMethod.saved);
      final employee = SignatureMark(png: png, signer: emp.name, role: SignerRole.employee, method: SignMethod.live);
      final a = c.read(custodyDocActionsProvider);
      var doc = await a.signOnScreen(e: emp, kind: ClearanceKind.clearance, employee: employee, it: it);
      expect(doc.status, ClearanceStatus.extracted);
      expect(doc.signedFileMime, 'application/pdf');
      expect(doc.extracted!['signature_present'], isTrue);
      expect(String.fromCharCodes((await a.signedFile(doc))!.take(4)), '%PDF');
      final marks = sig.forDoc('custody', doc.id);
      expect(marks.map((m) => m.role), unorderedEquals([SignerRole.employee, SignerRole.itStaff]));
      final byEmployee = marks.firstWhere((m) => m.role == SignerRole.employee);
      expect(byEmployee.employeeId, emp.id);
      expect(byEmployee.method, SignMethod.live);
      expect(byEmployee.imageSha256, employee.sha256);
      expect(marks.firstWhere((m) => m.role == SignerRole.itStaff).method, SignMethod.saved);
      // Straight to verification and approval: the devices come back.
      doc = await a.verify(doc);
      doc = await a.approve(doc);
      expect(c.read(devicesRepo).list().where((d) => d.assignedEmployeeId == emp.id), isEmpty);
      await sig.deleteMine();
      expect(await sig.mine(), isNull);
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

  test('employee request → approval → purchase order → receive into stock → hand over', () async {
    final c = await _signedIn(AppRole.helpDesk);
    final store = c.read(storeProvider);
    final auth = LocalAuthService(store);
    Future<void> as(AppRole role) async {
      final name = 'u-${role.name}';
      if (!auth.users.any((u) => u['name'] == name)) await auth.createUser(name: name, role: role, pin: '1234');
      await c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == name)['id'] as String, '1234');
    }

    final a = c.read(procurementActionsProvider);
    final emp = c.read(employeesRepo).list().first;

    // Help desk records the request but cannot approve it or create orders.
    final r = await a.createRequest(
      ItRequest(
        id: newId(),
        employeeId: emp.id,
        branch: emp.branch,
        category: 'laptop',
        title: 'لابتوب للمحاسبة',
        createdAt: DateTime.now(),
      ),
    );
    expect(r.number, startsWith('REQ-${DateTime.now().year}-'));
    await expectLater(a.decide(r, approve: true), throwsA(isA<AccessDenied>()));
    await expectLater(a.savePurchase(a.draftFromRequests([r], branch: emp.branch)), throwsA(isA<AccessDenied>()));

    // Manager sees an alert; rejecting needs a reason; approving works.
    await as(AppRole.itManager);
    final sub = c.listen(alertsProvider, (_, _) {});
    await pumpEventQueue();
    expect(sub.read().any((x) => x.route == '/procurement'), isTrue);
    await expectLater(a.decide(r, approve: false), throwsA(isA<StateError>()));
    await expectLater(a.decide(r, approve: true), throwsA(isA<StateError>())); // not documented, no reason

    // The signed HR form: help desk attaches it, the manager matches the signature.
    await a.saveSigner(
      const RequestSigner(id: 'hr1', name: 'مدير الموارد البشرية'),
      fileName: 'sig.png',
      bytes: Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]),
    );
    expect(a.signers().single.signatureKey, startsWith('reference/signers/'));
    await as(AppRole.helpDesk);
    await a.attachHrForm(r, fileName: 'form.jpg', bytes: Uint8List.fromList([255, 216, 1, 2, 3]));
    expect(c.read(requestsRepo).byId(r.id)!.hrVerification, HrVerification.pending);
    await expectLater(a.verifyHrForm(c.read(requestsRepo).byId(r.id)!, match: true), throwsA(isA<AccessDenied>()));
    await as(AppRole.itManager);
    await a.verifyHrForm(c.read(requestsRepo).byId(r.id)!, match: true, signer: 'مدير الموارد البشرية');
    expect(c.read(requestsRepo).byId(r.id)!.documented, isTrue);

    // Classified as a purchase from a registered vendor, then approved.
    final vendor = Vendor(id: newId(), name: 'مورد الحواسيب', phone: '0100');
    await a.saveVendor(vendor);
    await a.classify(c.read(requestsRepo).byId(r.id)!, Fulfilment.purchase, vendorId: vendor.id);
    await a.decide(c.read(requestsRepo).byId(r.id)!, approve: true);
    expect(c.read(requestsRepo).byId(r.id)!.status, RequestStatus.approved);

    // Specialist drafts the order from the request but cannot approve it.
    await as(AppRole.itSpecialist);
    final draft = a.draftFromRequests([c.read(requestsRepo).byId(r.id)!], branch: emp.branch);
    final line = draft.items.single;
    expect(draft.vendorId, vendor.id); // the vendor chosen on the request
    final po = await a.savePurchase(
      draft.copyWith(
        status: PurchaseStatus.pending,
        items: [
          PurchaseItem(
            description: 'Dell Latitude 5440',
            category: 'laptop',
            quantity: 2,
            unitPrice: 650,
            requestId: line.requestId,
            hw: const {'cpu': 'Core i5', 'ram': '16GB', 'storage': '512GB SSD'},
          ),
          const PurchaseItem(description: 'رخصة Office سنوية', quantity: 2, unitPrice: 20),
        ],
      ),
    );
    expect(po.total, 1340);
    expect(po.status, PurchaseStatus.pending);
    expect(c.read(requestsRepo).byId(r.id)!.status, RequestStatus.ordered);
    await expectLater(a.approvePurchase(po), throwsA(isA<AccessDenied>()));

    await as(AppRole.itManager);
    await a.approvePurchase(c.read(purchasesRepo).byId(po.id)!);
    await as(AppRole.itSpecialist);
    await expectLater(a.savePurchase(c.read(purchasesRepo).byId(po.id)!), throwsA(isA<StateError>())); // locked after approval
    await a.markOrdered(c.read(purchasesRepo).byId(po.id)!, expected: DateTime.now().subtract(const Duration(days: 3)));
    expect(c.read(purchasesRepo).byId(po.id)!.isLate, isTrue);

    final stockBefore = c.read(devicesRepo).list().where((d) => d.status == AssetStatus.inStock).length;
    await expectLater(a.receive(c.read(purchasesRepo).byId(po.id)!), throwsA(isA<StateError>())); // no invoice yet
    final withInvoice = await a.attachInvoice(
      c.read(purchasesRepo).byId(po.id)!,
      fileName: 'inv.pdf',
      bytes: Uint8List.fromList([37, 80, 68, 70]),
    );
    expect(await a.readInvoice(withInvoice), isNull); // standalone: typed by hand
    // The invoice as read: the laptop line matches, the licence line has a different price, one extra line.
    final check = compareInvoice(withInvoice, {
      'total': 1400,
      'lines': [
        {'description': 'Office licence (annual)', 'quantity': 2, 'unit_price': 25, 'serials': []},
        {
          'description': 'DELL Latitude 5440 laptop',
          'quantity': 2,
          'unit_price': 650,
          'serials': ['SN-A1', 'SN-A2'],
        },
        {'description': 'Delivery', 'quantity': 1, 'unit_price': 10, 'serials': []},
      ],
    });
    expect(check.lines.firstWhere((x) => x.line == 0).ok, isTrue);
    expect(check.lines.firstWhere((x) => x.line == 0).serials, ['SN-A1', 'SN-A2']);
    expect(check.lines.firstWhere((x) => x.line == 1).problems.single, contains('السعر'));
    expect(check.lines.where((x) => x.line == null).single.description, 'Delivery');
    expect(check.totals, hasLength(1));
    final created = await a.receive(
      c.read(purchasesRepo).byId(po.id)!,
      invoiceNumber: 'INV-77',
      serials: {
        0: ['SN-A1', 'SN-A2'],
      },
      notes: 'فرق سعر الرخصة مقبول',
    );
    expect(created.map((d) => d.serial), ['SN-A1', 'SN-A2']);
    expect(created, hasLength(2)); // the licence line creates no device
    expect(created.first.hw['ram'], '16GB');
    expect(created.first.condition, 'new');
    expect(c.read(storeProvider).get('assets', created.first.id)!['purchase_cost'], 650);
    expect(c.read(devicesRepo).list().where((d) => d.status == AssetStatus.inStock).length, stockBefore + 2);
    final received = c.read(purchasesRepo).byId(po.id)!;
    expect(received.status, PurchaseStatus.received);
    expect(received.invoiceNumber, 'INV-77');
    expect(received.items.every((i) => i.received), isTrue);
    expect(c.read(requestsRepo).byId(r.id)!.status, RequestStatus.ready);

    // Hand over a received laptop: custody is logged.
    final req = c.read(requestsRepo).byId(r.id)!;
    final device = a.stockFor(req).firstWhere((d) => created.any((x) => x.id == d.id));
    await a.fulfil(req, device: device);
    final done = c.read(requestsRepo).byId(r.id)!;
    expect(done.status, RequestStatus.fulfilled);
    expect(done.fulfilledAssetId, device.id);
    expect(c.read(devicesRepo).byId(device.id)!.assignedEmployeeId, emp.id);
    expect(c.read(movementsRepo).list().where((m) => m.assetId == device.id && m.action == 'handover'), hasLength(1));
  });

  test('cancelling an order returns its requests to "approved"', () async {
    final c = await _signedIn(AppRole.itManager);
    final a = c.read(procurementActionsProvider);
    final emp = c.read(employeesRepo).list().first;
    final r = await a.createRequest(
      ItRequest(id: newId(), employeeId: emp.id, branch: emp.branch, type: RequestType.accessory, title: 'شاحن', createdAt: DateTime.now()),
    );
    await a.decide(r, approve: true, notes: 'ملحق بسيط، لا يحتاج ورقة');
    final po = await a.savePurchase(
      a
          .draftFromRequests([c.read(requestsRepo).byId(r.id)!], branch: emp.branch)
          .copyWith(
            items: [PurchaseItem(description: 'شاحن 65W', unitPrice: 15, requestId: r.id)],
          ),
    );
    expect(c.read(requestsRepo).byId(r.id)!.purchaseId, po.id);
    await a.cancelPurchase(c.read(purchasesRepo).byId(po.id)!);
    final back = c.read(requestsRepo).byId(r.id)!;
    expect(back.status, RequestStatus.approved);
    expect(back.purchaseId, isNull);
    await a.fulfil(back); // handed over without a recorded device
    expect(c.read(requestsRepo).byId(r.id)!.status, RequestStatus.fulfilled);
  });

  test('an account request is an action: done without buying, with what IT did', () async {
    final c = await _signedIn(AppRole.itManager);
    final a = c.read(procurementActionsProvider);
    final emp = c.read(employeesRepo).list().first;
    await expectLater(
      a.createRequest(
        ItRequest(
          id: newId(),
          employeeId: emp.id,
          branch: emp.branch,
          type: RequestType.systemAccount,
          title: 'حساب',
          createdAt: DateTime.now(),
        ),
      ),
      throwsA(isA<StateError>()),
    ); // no system chosen
    final r = await a.createRequest(
      ItRequest(
        id: newId(),
        employeeId: emp.id,
        branch: emp.branch,
        type: RequestType.systemAccount,
        targetSystem: 'odoo',
        title: 'حساب مستخدم في Odoo',
        createdAt: DateTime.now(),
      ),
    );
    expect(r.systemLabel, 'Odoo');
    expect(r.type.usual, Fulfilment.action);
    await a.decide(r, approve: true, notes: 'بتوجيه المدير');
    await a.fulfil(c.read(requestsRepo).byId(r.id)!, notes: 'اسم المستخدم: ahmed.ali');
    final done = c.read(requestsRepo).byId(r.id)!;
    expect(done.status, RequestStatus.fulfilled);
    expect(done.fulfilment, Fulfilment.action);
    expect(done.actionNotes, contains('ahmed.ali'));
  });

  test('vendor WhatsApp inquiry → reply → invoice → payment request e-mailed to accounting', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 'h', role: AppRole.helpDesk, pin: '1234');
    final opened = <Uri>[];
    final drafts = <EmailDraft>[];
    final c = ProviderContainer(
      overrides: [
        storeProvider.overrideWithValue(store),
        urlOpenerProvider.overrideWithValue((u) async {
          opened.add(u);
          return true;
        }),
        emailDraftOpenerProvider.overrideWithValue((d) async => drafts.add(d)),
      ],
    );
    Future<void> as(String name) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == name)['id'] as String, '1234');
    await as('m');
    final a = c.read(procurementActionsProvider);
    final emp = c.read(employeesRepo).list().first;

    // Vendor numbers are kept in international form; a bad number is refused.
    expect(normalizePhone('00249 91-234-5678'), '+249912345678');
    expect(normalizePhone('٠٩١٢٣'), '');
    await expectLater(a.saveVendor(Vendor(id: newId(), name: 'x', whatsapp: '0912')), throwsA(isA<StateError>()));
    final vendor = Vendor(id: newId(), name: 'مؤسسة الحاسوب', phone: '0912345678', whatsapp: '00249912345678');
    await a.saveVendor(vendor);
    expect(c.read(vendorsRepo).byId(vendor.id)!.whatsapp, '+249912345678');

    final r = await a.createRequest(
      ItRequest(
        id: newId(),
        employeeId: emp.id,
        branch: emp.branch,
        category: 'laptop',
        title: 'لابتوب',
        quantity: 2,
        createdAt: DateTime.now(),
      ),
    );
    final v = c.read(vendorsRepo).byId(vendor.id)!;
    await expectLater(a.sendInquiry(r, v, 'x'), throwsA(isA<StateError>())); // not approved yet
    await a.decide(r, approve: true, notes: 'عاجل');

    // No WhatsApp Business server here: WhatsApp opens with the text filled in.
    final text = a.inquiryText(c.read(requestsRepo).byId(r.id)!, v);
    expect(text, contains('الكمية: 2'));
    await as('h');
    await expectLater(a.sendInquiry(c.read(requestsRepo).byId(r.id)!, v, text), throwsA(isA<AccessDenied>()));
    await as('m');
    final q = await a.sendInquiry(c.read(requestsRepo).byId(r.id)!, v, text);
    expect(opened.single.toString(), startsWith('https://wa.me/249912345678?text='));
    expect(q.status, InquiryStatus.sent);
    expect(q.manual, isTrue);

    // The vendor answers: the request is now "being bought" from that vendor.
    await a.recordReply(q, InquiryStatus.available, text: 'متوفر، 650 للجهاز، التسليم غداً');
    final buying = c.read(requestsRepo).byId(r.id)!;
    expect(buying.status, RequestStatus.purchasing);
    expect(buying.vendorId, vendor.id);
    expect(buying.status.toBuy, isTrue);

    // The invoice arrives; no accounts e-mail yet → told to set it.
    final img = Uint8List.fromList(base64Decode(_png1x1));
    await a.attachInquiryInvoice(c.read(inquiriesRepo).byId(q.id)!, 'invoice.png', img);
    final inv = c.read(inquiriesRepo).byId(q.id)!;
    expect(inv.status, InquiryStatus.invoiced);
    expect(inv.replies.length, 2);
    final sub = c.listen(alertsProvider, (_, _) {});
    await pumpEventQueue();
    expect(sub.read().any((x) => x.title.contains('فاتورة مورد')), isTrue);
    await expectLater(a.sendPaymentRequest(inv, amount: 1300), throwsA(isA<StateError>()));
    store.setMeta(PaymentSettings.accountsKey, 'accounts@example.com');

    await expectLater(a.sendPaymentRequest(inv, amount: 1300, currency: 'USD'), throwsStateError); // no company chosen
    OrgData.saveLookupLabels('company', ['الشركة التجريبية للتجارة', 'الشركة التجريبية للخدمات']);
    final company = OrgData.options('company').keys.first;
    await expectLater(a.sendPaymentRequest(inv, amount: 1300, currency: 'USD', company: company), throwsStateError); // no account
    expect(drafts, isEmpty);
    final form = a.paymentRequestFor(inv, amount: 1300, currency: 'USD', company: company, account: '0000-1111 – البنك التجريبي');
    expect(form.company, OrgData.label('company', company));
    expect(form.statement, startsWith('عبارة عن قيمة'));
    final n = await a.sendPaymentRequest(
      inv,
      amount: 1300,
      currency: 'USD',
      notes: 'تحويل بنكي',
      company: company,
      account: '0000-1111 – البنك التجريبي',
    );
    // Remembered on the vendor for the next form.
    expect(c.read(vendorsRepo).byId(vendor.id)!.bankAccount, '0000-1111 – البنك التجريبي');
    expect(c.read(vendorsRepo).byId(vendor.id)!.paymentCompany, company);
    expect(a.paymentRequestFor(c.read(inquiriesRepo).byId(q.id)!).beneficiaryAccount, '0000-1111 – البنك التجريبي');
    expect(n, 'PR-${DateTime.now().year}-00001');
    final mail = drafts.single;
    expect(mail.to, 'accounts@example.com');
    expect(mail.subject, contains(n));
    expect(mail.text, contains('مؤسسة الحاسوب'));
    expect(mail.text, contains('1,300.00 USD'));
    expect(mail.attachments.map((x) => x.mime), ['application/pdf', 'image/png']);
    expect(String.fromCharCodes(mail.attachments.first.bytes.take(4)), '%PDF');
    final eml = utf8.decode(buildEml(mail));
    expect(eml, contains('X-Unsent: 1'));
    expect(eml, contains('To: accounts@example.com'));
    final done = c.read(inquiriesRepo).byId(q.id)!;
    expect(done.status, InquiryStatus.closed);
    expect(done.paymentNumber, n);
    expect(done.paymentTo, 'accounts@example.com');
    await expectLater(a.recordReply(done, InquiryStatus.available), throwsA(isA<StateError>()));

    // The order can still be made from the request, with that vendor.
    final po = await a.savePurchase(a.draftFromRequests([c.read(requestsRepo).byId(r.id)!], branch: emp.branch));
    expect(po.vendorId, vendor.id);
    expect(c.read(requestsRepo).byId(r.id)!.status, RequestStatus.ordered);
  });
  test('shared devices: history of moves, transfers and upgrades; credentials for the manager and the registrant only', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 's1', role: AppRole.itSpecialist, pin: '1234');
    await auth.createUser(name: 's2', role: AppRole.itSpecialist, pin: '1234');
    await auth.createUser(name: 'h', role: AppRole.helpDesk, pin: '1234');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    Future<void> as(String name) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == name)['id'] as String, '1234');
    final a = c.read(deviceActionsProvider);
    final sites = OrgSettings.branches.keys.toList();
    final emps = c.read(employeesRepo).list();

    await as('s1');
    final router = Device(
      id: newId(),
      category: 'router',
      model: 'Archer AX55',
      branch: sites.first,
      location: 'غرفة الشبكات',
      ssid: 'Office-WiFi',
      adminUrl: 'http://192.168.0.1',
      scope: DeviceScope.shared,
    );
    expect(DeviceType.network.usuallyShared, isTrue);
    await expectLater(a.save(router.copyWith(assignedEmployeeId: emps.first.id)), throwsA(isA<StateError>()));
    await a.save(router, credentials: {'admin_username': 'admin', 'admin_password': 'x-123', 'wifi_password': 'w-456'});
    final saved = c.read(devicesRepo).byId(router.id)!;
    expect(saved.shared, isTrue);
    expect(saved.registeredBy, c.read(sessionProvider)!.id);
    expect(saved.toJson().toString(), isNot(contains('x-123'))); // never stored with the device
    expect((await a.revealCredentials(saved))['wifi_password'], 'w-456');

    // Another specialist and the help desk can't; the manager can.
    await as('s2');
    await expectLater(a.revealCredentials(saved), throwsA(isA<AccessDenied>()));
    await as('h');
    await expectLater(a.revealCredentials(saved), throwsA(isA<AccessDenied>()));
    await as('m');
    expect((await a.revealCredentials(saved))['admin_username'], 'admin');

    // Moving it to another site is in its history, and "since" follows it.
    if (sites.length > 1) {
      await a.save(
        Device(
          id: saved.id,
          category: saved.category,
          model: saved.model,
          branch: sites[1],
          location: 'الاستقبال',
          scope: DeviceScope.shared,
          registeredBy: saved.registeredBy,
          createdAt: saved.createdAt,
        ),
      );
    }

    // A laptop: handed over, upgraded, transferred.
    final laptop = Device(id: newId(), category: 'laptop', model: 'Latitude', branch: sites.first, hw: const {'ram': '8GB'});
    await a.save(laptop.copyWith(assignedEmployeeId: emps[0].id));
    final l1 = c.read(devicesRepo).byId(laptop.id)!;
    await a.save(
      Device(
        id: l1.id,
        category: 'laptop',
        model: 'Latitude',
        branch: l1.branch,
        hw: const {'ram': '16GB'},
        assignedEmployeeId: emps[1].id,
        registeredBy: l1.registeredBy,
        createdAt: l1.createdAt,
      ),
    );
    final ev = c.read(assetEventsRepo).list().where((e) => e.assetId == laptop.id).toList()..sort((x, y) => x.at.compareTo(y.at));
    expect(ev.map((e) => e.type), [AssetEventType.registered, AssetEventType.transferred, AssetEventType.upgraded]);
    expect(ev[2].summary, contains('الرام من \u20668GB\u2069 إلى \u206616GB\u2069'));
    expect(deviceSince(c.read(devicesRepo).byId(laptop.id)!, ev), ev[1].at);
    final rv = c.read(assetEventsRepo).list().where((e) => e.assetId == router.id).map((e) => e.type).toList();
    expect(rv, containsAll([AssetEventType.registered, AssetEventType.credentials, if (sites.length > 1) AssetEventType.moved]));
  });
  test('employee file: company, phones and accounts with passwords for the manager and who recorded them', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 's1', role: AppRole.itSpecialist, pin: '1234');
    await auth.createUser(name: 's2', role: AppRole.itSpecialist, pin: '1234');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    Future<void> as(String name) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == name)['id'] as String, '1234');
    final a = c.read(employeeActionsProvider);
    await as('m');
    OrgData.saveLookupLabels('company', ['شركة المجموعة الأولى', 'شركة المجموعة الثانية']);
    final co = OrgData.options('company').keys.first;
    final e0 = c.read(employeesRepo).list().firstWhere((x) => x.email.isEmpty);
    await a.save(
      Employee(
        id: e0.id,
        name: e0.name,
        branch: e0.branch,
        department: e0.department,
        company: co,
        workPhone: '0911000000',
        personalPhone: '0122000000',
      ),
    );
    final e = c.read(employeesRepo).byId(e0.id)!;
    expect(e.companyLabel, 'شركة المجموعة الأولى');
    expect(e.personalPhone, '0122000000');

    await as('s1');
    final mail = await a.saveAccount(
      EmployeeAccount(
        id: newId(),
        employeeId: e.id,
        system: EmployeeAccount.email,
        identifier: 'user1@example.com',
        since: DateTime(2025, 3, 1),
      ),
      password: 'mail-1',
    );
    final odoo = await a.saveAccount(
      EmployeeAccount(id: newId(), employeeId: e.id, system: 'odoo', identifier: 'user1'),
      password: 'odoo-1',
    );
    expect(c.read(employeesRepo).byId(e.id)!.email, 'user1@example.com'); // filled from the e-mail account
    expect(odoo.systemLabel, 'Odoo');
    expect(store.all('employee_accounts').toString(), isNot(contains('odoo-1')));
    expect(await a.revealAccountPassword(odoo), 'odoo-1');
    await as('s2');
    await expectLater(a.revealAccountPassword(mail), throwsA(isA<AccessDenied>()));
    await as('m');
    expect(await a.revealAccountPassword(mail), 'mail-1');
    expect(c.read(accountsRepo).byId(mail.id)!.since, DateTime(2025, 3, 1));
  });

  test('strategy: plans linked to upgrades and training automatically, for the manager only', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 's', role: AppRole.itSpecialist, pin: '1234');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    Future<void> as(String name) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == name)['id'] as String, '1234');
    final a = c.read(strategyActionsProvider);

    await as('s');
    await expectLater(a.saveStrategy(Strategy(id: newId(), title: 'x')), throwsA(isA<AccessDenied>()));

    await as('m');
    final st = Strategy(id: newId(), title: 'تحديث الأجهزة', start: DateTime(2020), end: DateTime.now().add(const Duration(days: 30)));
    await a.saveStrategy(st);
    final goal = StrategyGoal(
      id: newId(),
      strategyId: st.id,
      title: 'ترقية اللابتوبات',
      kind: GoalKind.deviceUpgrade,
      deviceType: 'computer',
      target: 4,
    );
    await a.saveGoal(goal);
    final laptop = c.read(devicesRepo).list().firstWhere((d) => d.type == DeviceType.computer);
    final printer = c.read(devicesRepo).list().firstWhere((d) => d.type != DeviceType.computer);
    for (final d in [laptop, printer]) {
      c
          .read(assetEventsRepo)
          .save(
            AssetEvent(
              id: newId(),
              assetId: d.id,
              type: AssetEventType.upgraded,
              summary: 'ترقية الرام',
              branch: d.branch,
              at: DateTime.now(),
            ),
          );
    }
    expect(await a.syncAutoProgress(), 1); // only the laptop matches
    expect(await a.syncAutoProgress(), 0); // linked once
    final data = StrategyData(
      strategies: c.read(strategiesRepo).list(),
      goals: c.read(goalsRepo).list(),
      entries: c.read(progressRepo).list(),
      lessons: c.read(lessonsRepo).list(),
      records: c.read(trainingRepo).list(),
      devices: c.read(devicesRepo).list(),
      employees: c.read(employeesRepo).list(),
      events: c.read(assetEventsRepo).list(),
    );
    final g = c.read(goalsRepo).byId(goal.id)!;
    expect(data.progress(g).done, 1);
    expect(data.progress(g).ratio, 0.25);
    expect(g.status, GoalStatus.inProgress);

    // Training: who needs it comes from the employee's technical literacy.
    final basic = TrainingLesson(id: newId(), title: 'أساسيات البريد');
    final adv = TrainingLesson(id: newId(), title: 'أعطال الشبكة', level: LessonLevel.advanced);
    await a.saveLesson(basic);
    await a.saveLesson(adv);
    expect(LessonLevel.basic.neededBy(Literacy.good), isFalse);
    expect(LessonLevel.advanced.neededBy(Literacy.veryGood), isTrue);
    expect(LessonLevel.advanced.neededBy(Literacy.excellent), isFalse);
    final emp = c.read(employeesRepo).list().first;
    await c.read(employeeActionsProvider).updateLiteracy(emp, Literacy.weak);
    final tg = StrategyGoal(id: newId(), strategyId: st.id, title: 'تدريب', kind: GoalKind.training, target: 2);
    await a.saveGoal(tg);
    await as('s'); // IT staff record the lessons they teach
    await a.recordTraining(emp.id, basic);
    await expectLater(a.saveLesson(TrainingLesson(id: newId(), title: 'x')), throwsA(isA<AccessDenied>()));
    await as('m');
    await a.syncAutoProgress();
    expect(c.read(progressRepo).list().where((e) => e.goalId == tg.id && e.auto).length, 1);
    final d2 = StrategyData(
      strategies: c.read(strategiesRepo).list(),
      goals: c.read(goalsRepo).list(),
      entries: c.read(progressRepo).list(),
      lessons: c.read(lessonsRepo).list(),
      records: c.read(trainingRepo).list(),
      devices: c.read(devicesRepo).list(),
      employees: c.read(employeesRepo).list(),
      events: c.read(assetEventsRepo).list(),
    );
    final need = d2.needingTraining();
    expect(need.first.$1.literacy, Literacy.weak);
    final mine = need.firstWhere((x) => x.$1.id == emp.id).$2;
    expect(mine.map((l) => l.id), [adv.id]); // basic done, advanced still needed
  });

  test('monthly bills: upload, check, payment request e-mailed to accounting, paid', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 'h', role: AppRole.helpDesk, pin: '1234');
    final drafts = <EmailDraft>[];
    final c = ProviderContainer(
      overrides: [storeProvider.overrideWithValue(store), emailDraftOpenerProvider.overrideWithValue((d) async => drafts.add(d))],
    );
    Future<void> as(String name) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == name)['id'] as String, '1234');
    final a = c.read(billActionsProvider);
    final png = base64Decode(_png1x1);

    await as('h');
    await expectLater(a.upload(fileName: 'b.png', bytes: png), throwsA(isA<AccessDenied>()));

    await as('m');
    final isp = Vendor(id: newId(), name: 'مزود الإنترنت التجريبي', email: 'billing@example.com', billService: 'internet');
    await c.read(procurementActionsProvider).saveVendor(isp);
    expect(c.read(vendorsRepo).byId(isp.id)!.billService, 'internet');
    var b = await a.upload(fileName: 'bill.png', bytes: png, service: BillService.internet, vendorId: isp.id);
    expect(b.status, BillStatus.received);
    expect(b.issuer, 'مزود الإنترنت التجريبي');
    await expectLater(a.upload(fileName: 'again.png', bytes: png), throwsStateError); // same file
    expect(await a.read(b), isFalse); // standalone: typed by hand
    await expectLater(a.check(b), throwsStateError); // no amount yet
    await expectLater(a.requestPayment(b), throwsStateError); // not checked

    b = b.withReading({
      'total_due': 250000,
      'currency': 'sdg',
      'billing_month': '2026-11',
      'account_number': 'ACC-77',
      'due_date': '2026-12-20',
    });
    expect(b.amount, 250000);
    expect(b.currency, 'SDG');
    expect(b.month, DateTime(2026, 11));
    b = await a.check(b);
    expect(b.status, BillStatus.checked);

    await expectLater(a.requestPayment(b), throwsStateError); // no accounts e-mail yet
    store.setMeta(PaymentSettings.accountsKey, 'accounts@example.com');
    await expectLater(a.requestPayment(b), throwsStateError); // company not chosen, no account
    OrgData.saveLookupLabels('company', ['الشركة التجريبية للتجارة', 'الشركة التجريبية للخدمات']);
    final company = OrgData.options('company').keys.last;
    final mark = SignatureMark(png: png, signer: 'm', role: SignerRole.requester, method: SignMethod.live);
    final n = await a.requestPayment(b, company: company, account: '2222-3333 – البنك التجريبي', signature: mark);
    expect((await c.read(eSignaturesProvider).markOf('financial_approval', n, SignerRole.requester))!.sha256, mark.sha256);
    expect(n, startsWith('PR-'));
    final saved = c.read(billsRepo).byId(b.id)!;
    expect(saved.paymentCompany, company);
    expect(saved.paymentAccount, '2222-3333 – البنك التجريبي');
    final form = a.paymentRequestFor(saved);
    expect(form.company, OrgData.label('company', company));
    expect(form.statement, 'عبارة عن فاتورة إنترنت مزود الإنترنت التجريبي لشهر نوفمبر 2026');
    expect(c.read(vendorsRepo).byId(isp.id)!.bankAccount, '2222-3333 – البنك التجريبي');
    final pdf = await a.combinedApprovals([saved]);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    expect(saved.status, BillStatus.paymentRequested);
    expect(saved.paymentNumber, n);
    expect(drafts.single.to, 'accounts@example.com');
    expect(drafts.single.subject, contains('مزود الإنترنت التجريبي'));
    expect(drafts.single.text, contains('سداد فاتورة إنترنت'));
    expect(drafts.single.text, contains('ACC-77'));
    expect(drafts.single.attachments.map((x) => x.mime), containsAll(['application/pdf', 'image/png']));

    // Re-opening keeps the same number.
    expect(await a.requestPayment(saved), n);
    await a.markPaid(c.read(billsRepo).byId(b.id)!);
    expect(c.read(billsRepo).byId(b.id)!.status, BillStatus.paid);
  });

  test('device backups and configuration: sensitive ones for the manager, uploader and registrant only', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 's', role: AppRole.itSpecialist, pin: '1234');
    await auth.createUser(name: 'h', role: AppRole.helpDesk, pin: '1234');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    String id(String n) => auth.users.firstWhere((u) => u['name'] == n)['id'] as String;
    Future<void> as(String n) => c.read(sessionProvider.notifier).signIn(id(n), '1234');
    final a = c.read(deviceFileActionsProvider);
    final router = c.read(devicesRepo).list().first;

    await as('s');
    final cfg = await a.addText(router, text: 'hostname R1\ninterface ether1\n', title: 'running-config');
    expect(cfg.sensitive, isTrue);
    expect(cfg.createdBy, id('s'));
    final file = await a.upload(router, fileName: 'backup.rsc', bytes: Uint8List.fromList(utf8.encode('/ip address add')));
    expect(file.isText, isTrue);
    expect(utf8.decode(await a.open(router, file)), '/ip address add');
    final pub = await a.addText(router, text: 'rack U12', kind: DeviceFileKind.document, sensitive: false);

    await as('h');
    await expectLater(a.open(router, cfg), throwsA(isA<AccessDenied>()));
    expect(utf8.decode(await a.open(router, pub)), 'rack U12');
    await expectLater(a.addText(router, text: 'x'), throwsA(isA<AccessDenied>()));

    await as('m');
    expect(utf8.decode(await a.open(router, cfg)), startsWith('hostname R1'));
    final cfg2 = await a.addText(router, text: 'hostname R1\ninterface ether2\n');
    final d = diffLines(cfg.text!, cfg2.text!);
    expect(d.removed, ['interface ether1']);
    expect(d.added, ['interface ether2']);
    await a.delete(router, pub);
    expect(c.read(deviceFilesRepo).list().where((f) => f.assetId == router.id).length, 3);
  });
}

const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
