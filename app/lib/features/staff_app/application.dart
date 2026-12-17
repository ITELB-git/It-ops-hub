import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import '../../core/config/org_settings.dart';
import '../../core/di.dart';
import '../../core/io/stored_files.dart';
import '../../core/org/org_data.dart';
import '../../core/security/app_user.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'domain.dart';

final staffAppRepo = Provider(
  (ref) => Repository<StaffAppProfile>(ref.watch(storeProvider), 'staff_app_profiles', StaffAppProfile.fromJson),
);
final staffAppProvider = StreamProvider((ref) => ref.watch(staffAppRepo).watch());

/// The manager designs, publishes and hands out the staff app.
class StaffAppActions {
  StaffAppActions(this.ref);
  final Ref ref;

  Future<AppUser> _need() async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode('settings.manage')) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', 'تصميم برنامج الموظفين');
      throw AccessDenied('تصميم برنامج الموظفين ونشره للمدير فقط');
    }
    return u;
  }

  Future<void> _log(String action, String details) => ref.read(auditServiceProvider).log(ref.read(sessionProvider), action, details);

  /// The saved design, or a starting one (not saved yet).
  StaffAppProfile current() =>
      ref.read(staffAppRepo).list().firstOrNull ??
      StaffAppProfile(id: newId(), companyName: OrgSettings.orgName.trim(), tagline: 'بلاغات الأعطال وطلبات الأجهزة والحسابات');

  void _check(StaffAppProfile p) {
    if (p.appName.trim().length < 2) throw StateError('اكتب اسم البرنامج');
    if (p.appName.trim().length > 40) throw StateError('اسم البرنامج طويل (40 حرفاً على الأكثر)');
    if (p.services.isEmpty) throw StateError('اختر خدمة واحدة على الأقل');
    if (p.offers(StaffService.requests) && p.requestTypes.isEmpty) throw StateError('اختر أنواع الطلبات المتاحة للموظفين');
    if (p.offers(StaffService.contact) && '${p.supportPhone}${p.supportWhatsapp}${p.supportEmail}'.trim().isEmpty) {
      throw StateError('أضف هاتف أو واتساب أو بريد الدعم لخدمة التواصل');
    }
    for (final c in [p.primary, p.accent]) {
      if (!RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(c)) throw StateError('لون غير صحيح: $c');
    }
    if (p.publicUrl.trim().isNotEmpty && !p.publicUrl.trim().startsWith('https://')) {
      throw StateError('رابط البرنامج يجب أن يبدأ بـ https://');
    }
  }

  Future<StaffAppProfile> save(StaffAppProfile p, {Uint8List? logo, String logoName = 'logo.png'}) async {
    await _need();
    _check(p);
    if (logo != null) {
      if (logo.length > 1024 * 1024) throw StateError('الشعار أكبر من 1 ميجابايت');
      final mime = StoredFiles.mimeOf(logoName);
      if (mime == 'application/pdf') throw StateError('الشعار صورة PNG أو JPG');
      final key = 'staff-app/${p.id}/logo-${DateTime.now().millisecondsSinceEpoch}.${StoredFiles.extOf(mime)}';
      await ref.read(storedFilesProvider).put(key, logo, mime);
      p = p.copyWith(logoKey: key);
    }
    ref.read(staffAppRepo).save(p);
    await _log('حفظ تصميم برنامج الموظفين', p.appName);
    return p;
  }

  /// Publishes the design: the staff app shows it the next time it opens.
  Future<StaffAppProfile> publish(StaffAppProfile p, {Uint8List? logo, String logoName = 'logo.png'}) async {
    p = await save(
      p.copyWith(published: true, version: p.version + 1, publishedAt: DateTime.now()),
      logo: logo,
      logoName: logoName,
    );
    await _log('نشر برنامج الموظفين', '${p.appName} (إصدار التصميم ${p.version})');
    return p;
  }

  Future<StaffAppProfile> unpublish(StaffAppProfile p) async {
    p = await save(p.copyWith(published: false));
    await _log('إيقاف برنامج الموظفين', p.appName);
    return p;
  }

  /// The design as the staff app reads it (for the live preview).
  Map<String, dynamic> previewConfig(StaffAppProfile p) => p.publicConfig(
    orgName: OrgSettings.orgName.trim(),
    categories: [for (final e in OrgData.options('ticket_category').entries) (e.key, e.value)],
    systems: [for (final e in OrgData.options('business_system').entries) (e.key, e.value)],
  );

  /// The settings file for building the branded staff app
  /// (`flutter build ... -t lib/staff/main_staff.dart --dart-define-from-file=staff_app.json`).
  /// Only public values: the server address and its public (anon) key.
  Future<Uint8List> buildPackage(StaffAppProfile p) async {
    await _need();
    final store = ref.read(storeProvider);
    final url = store.meta('cfg.server_url') ?? AppConfig.supabaseUrl;
    final key = store.meta('cfg.server_key') ?? AppConfig.supabaseAnonKey;
    if (url.isEmpty || key.isEmpty) throw StateError('اربط البرنامج بالخادم أولاً (الإعدادات ← الخادم)');
    final pkg = {
      'SUPABASE_URL': url,
      'SUPABASE_ANON_KEY': key,
      'STAFF_APP_NAME': p.appName.trim(),
      'STAFF_PRIMARY': p.primary,
      'STAFF_ACCENT': p.accent,
    };
    await _log('تنزيل ملف بناء برنامج الموظفين', p.appName);
    return Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(pkg)));
  }

  /// Employees with a company e-mail who can be invited.
  List<Employee> invitable(List<Employee> all) =>
      all.where((e) => e.email.contains('@') && e.status != EmploymentStatus.resigned).toList()..sort((a, b) => a.name.compareTo(b.name));

  /// Sends the staff-app invitation to each employee's company e-mail.
  /// Returns how many were invited and the failures by name.
  Future<(int, Map<String, String>)> invite(List<Employee> employees) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode('employees.write')) throw AccessDenied('دعوة الموظفين تحتاج صلاحية تعديل الموظفين');
    final client = ref.read(supabaseProvider);
    if (client == null) throw StateError('الدعوات تحتاج الاتصال بالخادم');
    var ok = 0;
    final failed = <String, String>{};
    for (final e in employees) {
      try {
        await client.functions.invoke('invite-user', body: {'kind': 'employee', 'employee_id': e.id});
        ok++;
      } on FunctionException catch (x) {
        final msg = '${x.details is Map ? (x.details as Map)['error'] : x.details}';
        failed[e.name] = msg.contains('domain')
            ? 'البريد ليس من نطاق الشركة'
            : (msg.contains('already') || msg.contains('registered') ? 'مدعو مسبقاً' : msg);
      }
    }
    await _log('دعوة موظفين لبرنامج الموظفين', '$ok مدعو، ${failed.length} لم يُدعَ');
    return (ok, failed);
  }
}

final staffAppActionsProvider = Provider((ref) => StaffAppActions(ref));
