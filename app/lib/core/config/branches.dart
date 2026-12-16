import 'org_settings.dart';

/// Branches are configured per organization (Settings → Organization).
/// `ALL` is only used as a filter value.
class Branches {
  static const all = 'ALL';
  static List<String> get codes => OrgSettings.branches.keys.toList();
  static String get first => codes.isEmpty ? 'MAIN' : codes.first;
  static String label(String code) =>
      code == all ? 'جميع الفروع' : (OrgSettings.branches[code] ?? code);
}
