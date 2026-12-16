import '../org/org_data.dart';
import '../storage/local_store.dart';

/// Organization-specific settings, so the same product fits any IT department.
/// Branches and lists live in the synced tables (see [OrgData]); the optional
/// organization name is kept in the local meta table and in `org_settings`
/// on the server.
class OrgSettings {
  static const _key = 'cfg.org_name';

  /// Optional. Printed on forms only; empty means "IT Department".
  static String orgName = '';

  /// Branch code -> name.
  static Map<String, String> get branches => {for (final s in OrgData.sites()) s['code'] as String: s['name_ar'] as String};

  /// Ticket category code -> label.
  static Map<String, String> get ticketCategories => OrgData.options('ticket_category');

  /// SIM operator code -> label.
  static Map<String, String> get simProviders => OrgData.options('sim_provider');

  static String get printedHeader => orgName.trim().isEmpty ? 'قسم تقنية المعلومات' : orgName.trim();

  static void load(LocalStore store) => orgName = store.meta(_key) ?? '';
  static void save(LocalStore store) => store.setMeta(_key, orgName);
  static void reset() => orgName = '';
}
