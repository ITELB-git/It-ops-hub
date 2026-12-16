import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/org/org_data.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/storage/repository.dart';
import 'package:it_ops_hub/core/sync/sync_api.dart';
import 'package:it_ops_hub/core/sync/sync_service.dart';
import 'package:it_ops_hub/features/devices/domain.dart';
import 'package:it_ops_hub/features/employees/custody.dart';
import 'package:it_ops_hub/features/employees/domain.dart';

import 'fixtures/sample_data.dart';

/// In-memory stand-in for the server's sync_push / sync_pull semantics
/// (row_version check, snapshot cursor), see backend/supabase/migrations.
class FakeServer implements SyncApi {
  final tables = <String, Map<String, Map<String, dynamic>>>{};
  final pushed = <String, List<Map<String, dynamic>>>{};
  var xid = 100;

  Map<String, Map<String, dynamic>> t(String name) => tables.putIfAbsent(name, () => {});

  /// A change made by someone else on the server.
  void serverEdit(String table, String id, Map<String, dynamic> patch) {
    final r = t(table)[id]!;
    t(table)[id] = {...r, ...patch, 'row_version': (r['row_version'] as int) + 1, '_xid': ++xid};
  }

  @override
  Future<List<Map<String, dynamic>>> push(String table, List<Map<String, dynamic>> rows) async {
    pushed.putIfAbsent(table, () => []).addAll(rows);
    return [
      for (final r in rows)
        () {
          final cur = t(table)[r['id']];
          if (cur == null) {
            final row = {...r, 'row_version': 1, '_xid': ++xid};
            t(table)[r['id']] = row;
            return {'id': r['id'], 'status': 'ok', 'row': _out(row)};
          }
          if (r['row_version'] != cur['row_version']) {
            return {'id': r['id'], 'status': 'conflict', 'row': _out(cur), 'message': 'sync_conflict'};
          }
          final row = {...cur, ...r, 'row_version': (cur['row_version'] as int) + 1, '_xid': ++xid};
          t(table)[r['id']] = row;
          return {'id': r['id'], 'status': 'ok', 'row': _out(row)};
        }(),
    ];
  }

  Map<String, dynamic> _out(Map<String, dynamic> r) => {...r}..remove('_xid');

  @override
  Future<Map<String, dynamic>> pull(String table, String since, String? afterId, int limit) async {
    final s = int.parse(since);
    final rows = t(table).values.where((r) => (r['_xid'] as int) >= s).map(_out).toList();
    return {'rows': rows, 'has_more': false, 'next_since': '${xid + 1}', 'next_after_id': null};
  }

  @override
  Future<List<Map<String, dynamic>>> lookups() async => const [];
  @override
  Future<Map<String, dynamic>?> orgSettings() async => {
    'org_name': 'جهة تجريبية',
    'allowed_email_domains': ['example.org'],
  };
  @override
  Future<void> audit(String action, Map<String, dynamic> details) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SqliteLocalStore store;
  late FakeServer server;
  late SyncService sync;
  late Repository<Device> devices;

  setUp(() {
    store = SqliteLocalStore.memory();
    OrgData.attach(store);
    server = FakeServer();
    sync = SyncService(store, server);
    devices = Repository<Device>(store, 'assets', Device.fromJson);
  });

  test('new rows are uploaded parents first and come back clean with a version', () async {
    final d = Device(id: newId(), category: 'laptop', model: 'ThinkPad', branch: 'MAIN');
    devices.save(d);
    await sync.run();
    expect(server.t('sites'), hasLength(1), reason: 'the site the asset points to is sent too');
    expect(server.t('assets')[d.id]!['model'], 'ThinkPad');
    expect(store.dirtyRows('assets'), isEmpty);
    expect(store.get('assets', d.id)!['row_version'], 1);
    expect(server.pushed['assets']!.single.containsKey('_changed'), isFalse, reason: 'local bookkeeping is never sent');
  });

  test('an edit sends only the changed columns with the version it was based on', () async {
    final d = Device(id: newId(), category: 'laptop', model: 'ThinkPad', branch: 'MAIN');
    devices.save(d);
    await sync.run();
    server.pushed.clear();
    devices.save(d.copyWith(status: AssetStatus.maintenance));
    await sync.run();
    final sent = server.pushed['assets']!.single;
    expect(sent.keys.toSet(), {'id', 'row_version', 'status'});
    expect(sent['row_version'], 1);
    expect(server.t('assets')[d.id]!['status'], 'maintenance');
  });

  test('conflict: server copy wins for its columns, our changed columns are re-applied', () async {
    final d = Device(id: newId(), category: 'laptop', model: 'ThinkPad', branch: 'MAIN');
    devices.save(d);
    await sync.run();
    server.serverEdit('assets', d.id, {'model': 'ThinkPad T14 (edited on the server)'});
    devices.save(Device.fromJson({...store.get('assets', d.id)!, 'physical_location': 'Room 4'}));
    final r = await sync.run();
    expect(r.conflicts, 1);
    final s = server.t('assets')[d.id]!;
    expect(s['model'], 'ThinkPad T14 (edited on the server)');
    expect(s['physical_location'], 'Room 4');
    expect(store.dirtyRows('assets'), isEmpty);
    expect(store.get('assets', d.id)!['model'], 'ThinkPad T14 (edited on the server)');
  });

  test('pull brings server rows but never overwrites unsent local edits', () async {
    final d = Device(id: newId(), category: 'laptop', model: 'A', branch: 'MAIN');
    devices.save(d);
    await sync.run();
    final other = newId();
    server.t('assets')[other] = {'id': other, 'category': 'phone', 'model': 'From server', 'row_version': 1, '_xid': ++server.xid};
    server.serverEdit('assets', d.id, {'notes': 'server note'});
    // Local edit made while offline: kept, merged with the server change, then sent.
    devices.save(Device.fromJson({...store.get('assets', d.id)!, 'brand': 'Lenovo'}));
    await sync.run();
    expect(store.get('assets', other)!['model'], 'From server');
    expect(store.get('assets', d.id)!['brand'], 'Lenovo');
    expect(store.get('assets', d.id)!['notes'], 'server note');
    expect(server.t('assets')[d.id]!['brand'], 'Lenovo');
    expect(store.meta('sync.cursor.assets'), isNotNull);
  });

  test('deletes travel as soft deletes', () async {
    final d = Device(id: newId(), category: 'laptop', model: 'A', branch: 'MAIN');
    devices.save(d);
    await sync.run();
    devices.delete(d.id);
    await sync.run();
    expect(server.t('assets')[d.id]!['deleted_at'], isNotNull);
    expect(devices.list(), isEmpty);
  });

  test('organization name comes from the server', () async {
    await sync.run();
    expect(store.meta('cfg.org_name'), 'جهة تجريبية');
  });

  test('data from the first app version is upgraded: free-text custody becomes assigned assets', () async {
    loadSampleData(store);
    expect(store.all('devices'), isEmpty);
    final emps = Repository<Employee>(store, 'employees', Employee.fromJson).list();
    expect(emps, isNotEmpty);
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    addTearDown(c.dispose);
    final sub = c.listen(custodyMapProvider, (_, _) {});
    addTearDown(sub.close);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    final custody = c.read(custodyMapProvider);
    expect(custody.values.any((x) => x.devices.isNotEmpty), isTrue);
    expect(custody.values.any((x) => x.accessories.isNotEmpty), isTrue);
    // Every migrated asset satisfies the server rule "assigned <=> has an employee".
    for (final a in store.all('assets')) {
      expect(a['status'] == 'assigned', a['assigned_employee_id'] != null, reason: '${a['model']}');
    }
  });
}
