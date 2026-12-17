import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/security/app_user.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'domain.dart';

/// Who may see a device's credentials: the IT manager (vault.reveal) and the
/// IT member who registered the device. The server applies the same rule.
bool canRevealDevice(AppUser? u, Device d) =>
    u != null && (u.can(Permission.revealSecrets) || (d.registeredBy != null && d.registeredBy == u.id && u.canCode('assets.read')));

/// Use cases for devices: every action checks the role and writes the audit trail.
class DeviceActions {
  DeviceActions(this.ref);
  final Ref ref;

  /// Saves the device. [credentials] maps a kind from [DeviceType.credentials]
  /// to its new value (empty values are ignored); they are encrypted in the
  /// vault, never stored with the device. Changes are written to the device's
  /// history (moved, handed over, upgraded...).
  Future<void> save(Device d, {String? secret, Map<String, String> credentials = const {}}) async {
    final u = await requirePermission(ref, Permission.editAssets, 'إضافة أو تعديل الأجهزة');
    if (d.shared && d.assignedEmployeeId != null) throw StateError('الجهاز المشترك لا يكون بعهدة موظف');
    final before = ref.read(devicesRepo).byId(d.id);
    final isNew = before == null;
    if (isNew) d = d.registered(u.id);
    ref.read(devicesRepo).save(d);
    _recordCustody(before?.assignedEmployeeId, d, u.id);
    if (isNew) _addDefaultAccessories(d);
    final creds = {
      for (final e in {d.type.secretKind: ?secret, ...credentials}.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
    for (final e in creds.entries) {
      await ref.read(vaultProvider).put('devices', d.id, e.key, e.value);
    }
    _history(before, d, u.id, creds.keys);
    await ref
        .read(auditServiceProvider)
        .log(u, isNew ? 'إضافة جهاز جديد' : 'تعديل جهاز', '${d.model} — ${d.branch}${creds.isNotEmpty ? ' (تم تشفير بيانات الدخول)' : ''}');
  }

  String _emp(String? id) => id == null ? '' : (ref.read(employeesRepo).byId(id)?.name ?? '');
  String _place(Device d) => [Branches.label(d.branch), if (d.location.isNotEmpty) d.location].join(' — ');

  void _history(Device? b, Device d, String by, Iterable<String> credKinds) {
    final repo = ref.read(assetEventsRepo);
    final now = DateTime.now();
    var i = 0;
    void add(AssetEventType t, String summary, {Map<String, dynamic> details = const {}, String? employee}) => repo.save(
      AssetEvent(
        id: newId(),
        assetId: d.id,
        type: t,
        summary: summary,
        details: details,
        branch: d.branch,
        employeeId: employee,
        byItUserId: by,
        at: now.add(Duration(milliseconds: i++)), // keeps the order of events saved together
      ),
    );
    if (b == null) {
      add(
        AssetEventType.registered,
        'سُجّل الجهاز (${d.scope.label}) في ${_place(d)}${d.assignedEmployeeId == null ? '' : ' بعهدة ${_emp(d.assignedEmployeeId)}'}',
        employee: d.assignedEmployeeId,
      );
    } else {
      if (b.branch != d.branch || b.location != d.location) {
        add(
          AssetEventType.moved,
          'نُقل من ${_place(b)} إلى ${_place(d)}',
          details: {
            'before': {'site': b.branch, 'location': b.location},
            'after': {'site': d.branch, 'location': d.location},
          },
        );
      }
      if (b.scope != d.scope) add(AssetEventType.status, 'أصبح ${d.scope.label}');
      final from = b.assignedEmployeeId, to = d.assignedEmployeeId;
      if (from != to) {
        if (from == null) {
          add(AssetEventType.handover, 'سُلّم إلى ${_emp(to)}', employee: to);
        } else if (to == null) {
          add(AssetEventType.returned, 'أُرجع من ${_emp(from)} إلى المخزن', employee: from);
        } else {
          add(AssetEventType.transferred, 'حُوّل من ${_emp(from)} إلى ${_emp(to)}', employee: to, details: {'from': from, 'to': to});
        }
      } else if (b.status != d.status) {
        add(AssetEventType.status, 'الوضع من ${b.status.label} إلى ${d.status.label}');
      }
      final changed = <String>[];
      final before = <String, String>{}, after = <String, String>{};
      for (final k in {...b.hw.keys, ...d.hw.keys}) {
        if (b.hw[k] != d.hw[k]) {
          changed.add('${HwOptions.labels[k] ?? k} من ${_ltr(_hwValue(k, b.hw[k]))} إلى ${_ltr(_hwValue(k, d.hw[k]))}');
          before[k] = b.hw[k] ?? '';
          after[k] = d.hw[k] ?? '';
        }
      }
      if ((b.osType ?? '') != (d.osType ?? '')) {
        changed.add(
          'النظام من ${_ltr((b.osType ?? '').isEmpty ? '—' : b.osType!)} إلى ${_ltr((d.osType ?? '').isEmpty ? '—' : d.osType!)}',
        );
        before['os'] = b.osType ?? '';
        after['os'] = d.osType ?? '';
      }
      if (changed.isNotEmpty) {
        add(AssetEventType.upgraded, 'ترقية — ${changed.join('، ')}', details: {'before': before, 'after': after});
      }
      if (b.condition != d.condition) add(AssetEventType.condition, 'الحالة من ${b.conditionLabel} إلى ${d.conditionLabel}');
    }
    if (credKinds.isNotEmpty) {
      final labels = {for (final (k, l) in d.type.credentials) k: l};
      add(AssetEventType.credentials, 'حُفظت مشفّرة: ${credKinds.map((k) => labels[k] ?? k).join('، ')}');
    }
  }

  static String _ltr(String v) => '\u2066$v\u2069';

  static String _hwValue(String k, String? v) {
    if (v == null || v.isEmpty) return '—';
    if (k == 'gpu') return v == 'dedicated' ? 'منفصل' : 'مدمج';
    return v;
  }

  /// Custody log for a change of holder made from the device form:
  /// stock → employee = handover, employee → stock = return,
  /// employee A → employee B = return from A + transfer to B.
  void _recordCustody(String? from, Device d, String by) {
    final to = d.assignedEmployeeId;
    if (from == to) return;
    final acc = {for (final a in ref.read(accessoriesRepo).list().where((a) => a.assetId == d.id)) a.type: a.isPresent};
    void add(String emp, String action, {String missing = ''}) => ref
        .read(movementsRepo)
        .save(
          CustodyMovement(
            id: newId(),
            employeeId: emp,
            assetId: d.id,
            action: action,
            accessories: acc,
            missing: missing,
            byItUserId: by,
            at: DateTime.now(),
          ),
        );
    if (from != null) {
      final toName = to == null ? '' : (ref.read(employeesRepo).byId(to)?.name ?? '');
      add(from, 'return', missing: toName.isEmpty ? '' : 'محوّل إلى $toName');
    }
    if (to != null) add(to, from == null ? 'handover' : 'transfer');
  }

  void _addDefaultAccessories(Device d) {
    final repo = ref.read(accessoriesRepo);
    for (final t in AssetAccessory.defaultsFor(d.category)) {
      repo.save(AssetAccessory(id: newId(), assetId: d.id, type: t));
    }
  }

  Future<void> delete(Device d) async {
    final u = await requirePermission(ref, Permission.deleteRecords, 'حذف الأصول');
    ref.read(devicesRepo).delete(d.id);
    await ref.read(auditServiceProvider).log(u, 'حذف جهاز', d.model);
  }

  /// The device's password (kept for older screens).
  Future<String?> reveal(Device d) async => (await revealCredentials(d))[d.type.secretKind];

  /// All stored credentials of the device, by kind. Only the manager and the
  /// IT member who registered the device; every reveal is audited.
  Future<Map<String, String>> revealCredentials(Device d) async {
    final u = ref.read(sessionProvider);
    if (!canRevealDevice(u, d)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', 'كشف بيانات دخول ${d.model}');
      throw AccessDenied('⛔ بيانات الدخول تظهر لمدير تقنية المعلومات ولمن سجّل الجهاز فقط');
    }
    final vault = ref.read(vaultProvider);
    final out = <String, String>{};
    for (final (k, _) in d.type.credentials) {
      final v = await vault.reveal('devices', d.id, k);
      if (v != null) out[k] = v;
    }
    await ref.read(auditServiceProvider).log(u, 'كشف بيانات دخول من الخزنة', d.model);
    return out;
  }
}

final deviceActionsProvider = Provider((ref) => DeviceActions(ref));

/// When the device came to where it is now (its place or holder), from its history.
DateTime? deviceSince(Device d, Iterable<AssetEvent> events) {
  DateTime? at;
  for (final e in events) {
    if (e.assetId == d.id && e.type.placesDevice && (at == null || e.at.isAfter(at))) at = e.at;
  }
  return at ?? d.createdAt;
}
