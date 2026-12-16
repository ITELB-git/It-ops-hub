import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../devices/domain.dart';
import '../sims/domain.dart';
import 'domain.dart';

/// What an employee holds right now, derived from the assets, SIMs and
/// accessories assigned to them (never typed twice).
class Custody {
  Custody({required this.devices, required this.sims, required this.accessories, this.lastDoc});

  final List<Device> devices;
  final List<Sim> sims;
  final List<AssetAccessory> accessories;
  final ClearanceDoc? lastDoc;

  static final empty = Custody(devices: const [], sims: const [], accessories: const []);

  Device? get primary =>
      devices.where((d) => d.type == DeviceType.computer).firstOrNull ?? devices.where((d) => d.type != DeviceType.mobile).firstOrNull;
  List<Device> ofType(DeviceType t) => devices.where((d) => d.type == t).toList();
  List<AssetAccessory> get missing => accessories.where((a) => !a.isPresent).toList();
  bool get isEmpty => devices.isEmpty && sims.isEmpty;
  bool get complete => missing.isEmpty;

  String describe(Iterable<Device> list) => list.isEmpty ? '' : list.map((d) => d.label).join('، ');
  String get simsText => sims.map((s) => '${s.providerLabel} ${s.number}').join('، ');

  String get statusText {
    if (isEmpty) return 'لا توجد عهدة';
    if (missing.isNotEmpty) return 'ناقص: ${missing.map((a) => a.label).join('، ')}';
    return 'مكتملة';
  }

  /// Snapshot printed on a custody form (and later compared with what the employee signed).
  Map<String, dynamic> snapshot(Employee e) => {
        'employee': {'id': e.id, 'name': e.name, 'code': e.code, 'department': e.department, 'branch': e.branch},
        'assets': [
          for (final d in devices)
            {'id': d.id, 'tag': d.code, 'category': d.category, 'model': d.model, 'serial': d.serial}
        ],
        'sims': [
          for (final s in sims) {'id': s.id, 'provider': s.provider, 'number': s.number, 'iccid': s.iccid}
        ],
        'accessories': [
          for (final a in accessories) {'asset_id': a.assetId, 'type': a.type, 'present': a.isPresent}
        ],
      };
}

final accessoriesProvider = StreamProvider((ref) => ref.watch(accessoriesRepo).watch());
final clearanceDocsProvider = StreamProvider((ref) => ref.watch(clearanceRepo).watch());
final movementsProvider = StreamProvider((ref) => ref.watch(movementsRepo).watch());

/// Custody of every employee, by employee id.
final custodyMapProvider = Provider<Map<String, Custody>>((ref) {
  final devices = ref.watch(devicesProvider).value ?? const <Device>[];
  final sims = ref.watch(simsProvider).value ?? const <Sim>[];
  final acc = ref.watch(accessoriesProvider).value ?? const <AssetAccessory>[];
  final docs = ref.watch(clearanceDocsProvider).value ?? const <ClearanceDoc>[];
  final out = <String, Custody>{};
  final ids = {...devices.map((d) => d.assignedEmployeeId), ...sims.map((s) => s.employeeId), ...docs.map((d) => d.employeeId)}
      .whereType<String>();
  for (final id in ids) {
    final ds = devices.where((d) => d.assignedEmployeeId == id).toList();
    final assetIds = ds.map((d) => d.id).toSet();
    final myDocs = docs.where((d) => d.employeeId == id).toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    out[id] = Custody(
      devices: ds,
      sims: sims.where((s) => s.employeeId == id).toList(),
      accessories: acc.where((a) => assetIds.contains(a.assetId)).toList(),
      lastDoc: myDocs.firstOrNull,
    );
  }
  return out;
});

final custodyProvider = Provider.family<Custody, String>((ref, id) => ref.watch(custodyMapProvider)[id] ?? Custody.empty);
