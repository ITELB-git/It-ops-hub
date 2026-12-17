import 'rbac.dart';

/// One permission the IT manager can grant or revoke per person.
class PermissionDef {
  const PermissionDef(this.code, this.label);
  final String code;
  final String label;
  String get module => code.split('.').first;
}

/// The permission catalogue and role defaults. This mirrors the database
/// seed in backend/supabase/migrations (20261217000001_itms_schema.sql
/// section 16, plus later migrations that add permissions); test/permissions_test.dart fails if the two drift apart.
abstract final class PermissionCatalog {
  static const modules = <String, String>{
    'org': 'الفروع والأقسام',
    'employees': 'الموظفون',
    'vendors': 'الموردون',
    'assets': 'الأجهزة والأصول',
    'network': 'الشبكات والسيرفرات',
    'sims': 'الشرائح',
    'custody': 'العهد والنماذج',
    'systems': 'الأنظمة والحسابات',
    'licenses': 'التراخيص والعقود',
    'security': 'النسخ الاحتياطي والأمن',
    'tickets': 'البلاغات',
    'requests': 'طلبات الموظفين',
    'procurement': 'المشتريات',
    'lifecycle': 'تعيين وإخلاء الموظفين',
    'governance': 'السياسات والتقارير',
    'strategy': 'الاستراتيجية والميزانية',
    'import': 'الاستيراد',
    'export': 'التصدير',
    'vault': 'خزنة كلمات المرور',
    'audit': 'سجل التدقيق',
    'users': 'المستخدمون والصلاحيات',
    'settings': 'إعدادات الجهة',
  };

  static const all = <PermissionDef>[
    PermissionDef('org.read', 'عرض الفروع والأقسام'),
    PermissionDef('org.write', 'تعديل الفروع والأقسام'),
    PermissionDef('org.delete', 'حذف الفروع والأقسام'),
    PermissionDef('employees.read', 'عرض الموظفين'),
    PermissionDef('employees.write', 'تعديل الموظفين'),
    PermissionDef('employees.delete', 'حذف الموظفين'),
    PermissionDef('vendors.read', 'عرض الموردين'),
    PermissionDef('vendors.write', 'تعديل الموردين'),
    PermissionDef('vendors.delete', 'حذف الموردين'),
    PermissionDef('assets.read', 'عرض الأصول'),
    PermissionDef('assets.write', 'تعديل الأصول'),
    PermissionDef('assets.delete', 'حذف الأصول'),
    PermissionDef('network.read', 'عرض الشبكات والسيرفرات'),
    PermissionDef('network.write', 'تعديل الشبكات والسيرفرات'),
    PermissionDef('network.delete', 'حذف الشبكات والسيرفرات'),
    PermissionDef('sims.read', 'عرض الشرائح'),
    PermissionDef('sims.write', 'تعديل الشرائح'),
    PermissionDef('sims.delete', 'حذف الشرائح'),
    PermissionDef('custody.read', 'عرض العهد'),
    PermissionDef('custody.write', 'إصدار ورفع نماذج العهد'),
    PermissionDef('custody.delete', 'حذف نماذج العهد'),
    PermissionDef('custody.verify', 'التحقق من نماذج العهد'),
    PermissionDef('custody.approve', 'اعتماد نماذج العهد'),
    PermissionDef('systems.read', 'عرض الأنظمة والحسابات'),
    PermissionDef('systems.write', 'تعديل الأنظمة والحسابات'),
    PermissionDef('systems.delete', 'حذف الأنظمة والحسابات'),
    PermissionDef('licenses.read', 'عرض التراخيص'),
    PermissionDef('licenses.write', 'تعديل التراخيص'),
    PermissionDef('licenses.delete', 'حذف التراخيص'),
    PermissionDef('security.read', 'عرض النسخ الاحتياطي والحوادث'),
    PermissionDef('security.write', 'تعديل النسخ الاحتياطي والحوادث'),
    PermissionDef('security.delete', 'حذف سجلات الأمن'),
    PermissionDef('tickets.read', 'عرض البلاغات'),
    PermissionDef('tickets.write', 'معالجة البلاغات'),
    PermissionDef('tickets.delete', 'حذف البلاغات'),
    PermissionDef('requests.read', 'عرض طلبات الموظفين'),
    PermissionDef('requests.write', 'تسجيل ومتابعة طلبات الموظفين'),
    PermissionDef('requests.delete', 'حذف طلبات الموظفين'),
    PermissionDef('requests.approve', 'الموافقة على طلبات الموظفين أو رفضها'),
    PermissionDef('procurement.read', 'عرض المشتريات'),
    PermissionDef('procurement.write', 'إنشاء ومتابعة أوامر الشراء'),
    PermissionDef('procurement.delete', 'حذف أوامر الشراء'),
    PermissionDef('procurement.approve', 'اعتماد أوامر الشراء'),
    PermissionDef('lifecycle.read', 'عرض دورة الموظف'),
    PermissionDef('lifecycle.write', 'تنفيذ مهام التعيين والإخلاء'),
    PermissionDef('lifecycle.delete', 'حذف مهام دورة الموظف'),
    PermissionDef('governance.read', 'عرض السياسات والتقارير'),
    PermissionDef('governance.write', 'نشر السياسات والتقارير'),
    PermissionDef('governance.delete', 'حذف السياسات'),
    PermissionDef('strategy.read', 'عرض الاستراتيجية والخطط والميزانية'),
    PermissionDef('strategy.write', 'وضع الاستراتيجية والخطط والدروس'),
    PermissionDef('strategy.delete', 'حذف الاستراتيجية والخطط'),
    PermissionDef('import.read', 'عرض عمليات الاستيراد'),
    PermissionDef('import.write', 'استيراد البيانات'),
    PermissionDef('import.delete', 'حذف عمليات الاستيراد'),
    PermissionDef('export.run', 'تصدير البيانات والتقارير'),
    PermissionDef('vault.read_meta', 'عرض قائمة كلمات المرور (بدون القيم)'),
    PermissionDef('vault.write', 'حفظ كلمات المرور'),
    PermissionDef('vault.reveal', 'كشف كلمات المرور'),
    PermissionDef('audit.read_all', 'عرض سجل التدقيق كاملاً'),
    PermissionDef('users.manage', 'إدارة مستخدمي IT وصلاحياتهم'),
    PermissionDef('settings.manage', 'إدارة إعدادات الجهة'),
  ];

  static final _byCode = {for (final p in all) p.code: p};
  static PermissionDef? of(String code) => _byCode[code];

  /// Permissions grouped by module, in catalogue order.
  static Map<String, List<PermissionDef>> get byModule {
    final m = <String, List<PermissionDef>>{};
    for (final p in all) {
      (m[p.module] ??= []).add(p);
    }
    return m;
  }

  static const _helpDesk = {
    'org.read',
    'employees.read',
    'assets.read',
    'sims.read',
    'custody.read',
    'systems.read',
    'licenses.read',
    'tickets.read',
    'tickets.write',
    'requests.read',
    'requests.write',
    'procurement.read',
    'lifecycle.read',
    'export.run',
  };

  /// Default permissions of a role (same rules as the database seed).
  static Set<String> roleDefaults(AppRole role) => switch (role) {
    AppRole.itManager => {for (final p in all) p.code},
    AppRole.itSpecialist => {
      for (final p in all)
        if ((p.code.endsWith('.read') ||
                p.code.endsWith('.write') ||
                const {'custody.verify', 'export.run', 'vault.read_meta'}.contains(p.code)) &&
            p.module != 'strategy' &&
            p.code != 'org.write')
          p.code,
    },
    AppRole.helpDesk => _helpDesk,
  };

  /// Role defaults with the person's grants added and revocations removed.
  static Set<String> effective(AppRole role, Map<String, bool> overrides) {
    final s = {...roleDefaults(role)};
    overrides.forEach((code, granted) => granted ? s.add(code) : s.remove(code));
    return s;
  }
}
