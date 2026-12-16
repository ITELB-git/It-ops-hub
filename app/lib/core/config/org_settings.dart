import 'dart:convert';

import '../storage/local_store.dart';

/// Organization-specific settings, so the same product fits any IT department.
/// Edited by the IT Manager in Settings and kept in the local store
/// (branches also live in the server's `branches` table in server mode).
class OrgSettings {
  static const _key = 'cfg.org';

  /// Optional. Printed on forms only; empty means "IT Department".
  static String orgName = '';
  static Map<String, String> branches = Map.of(defaultBranches);
  static List<String> ticketCategories = List.of(defaultTicketCategories);
  static List<String> simProviders = List.of(defaultSimProviders);

  static const defaultBranches = {'MAIN': 'الفرع الرئيسي'};
  static const defaultTicketCategories = [
    'أعطال الأجهزة (لابتوب / حاسوب)',
    'الطابعات والماسحات',
    'الشبكة والإنترنت',
    'البريد الإلكتروني والحسابات',
    'الأنظمة والتطبيقات (ERP)',
    'الهواتف والشرائح',
    'أخرى',
  ];
  static const defaultSimProviders = ['المشغل 1', 'المشغل 2'];

  static String get printedHeader => orgName.trim().isEmpty ? 'قسم تقنية المعلومات' : orgName.trim();

  static void load(LocalStore store) {
    final raw = store.meta(_key);
    if (raw == null) return;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    orgName = (j['org_name'] ?? '') as String;
    final b = Map<String, String>.from((j['branches'] ?? const {}) as Map);
    branches = b.isEmpty ? Map.of(defaultBranches) : b;
    final t = List<String>.from((j['ticket_categories'] ?? const []) as List);
    ticketCategories = t.isEmpty ? List.of(defaultTicketCategories) : t;
    final p = List<String>.from((j['sim_providers'] ?? const []) as List);
    simProviders = p.isEmpty ? List.of(defaultSimProviders) : p;
  }

  static void save(LocalStore store) => store.setMeta(
        _key,
        jsonEncode({
          'org_name': orgName,
          'branches': branches,
          'ticket_categories': ticketCategories,
          'sim_providers': simProviders,
        }),
      );

  static void reset() {
    orgName = '';
    branches = Map.of(defaultBranches);
    ticketCategories = List.of(defaultTicketCategories);
    simProviders = List.of(defaultSimProviders);
  }
}
