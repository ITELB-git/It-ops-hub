import '../../core/config/app_config.dart';
import '../../core/org/org_data.dart';
import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

/// A licence or contract (server `licenses_contracts`). The status
/// (active / expiring / expired) is computed, never stored.
class License implements Entity {
  License({
    required this.id,
    required this.title,
    this.organization = '',
    this.category = 'other',
    required this.startsOn,
    required this.expiresOn,
    this.reference = '',
  });

  @override
  final String id;
  final String title;
  final String organization; // vendor name
  final String category; // lookup license_category
  final DateTime startsOn;
  final DateTime expiresOn;
  final String reference;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  int get daysLeft => expiresOn.difference(_today()).inDays;
  int get totalDays => expiresOn.difference(startsOn).inDays.clamp(1, 100000);
  double get remainingRatio => (daysLeft / totalDays).clamp(0.0, 1.0);
  bool get isUrgent => daysLeft <= AppConfig.licenseUrgentDays;
  bool get isExpired => daysLeft < 0;

  factory License.fromJson(Map<String, dynamic> j) {
    final expires = DateTime.parse(s(j, 'expiry_date'));
    return License(
      id: s(j, 'id'),
      title: s(j, 'title'),
      organization: OrgData.vendorName(sn(j, 'vendor_id')),
      category: s(j, 'category', 'other'),
      startsOn: DateTime.tryParse(s(j, 'start_date')) ?? expires.subtract(const Duration(days: 365)),
      expiresOn: expires,
      reference: s(j, 'reference_number'),
    );
  }

  static String _d(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'vendor_id': OrgData.vendorIdOf(organization),
    'category': category,
    'start_date': _d(startsOn),
    'expiry_date': _d(expiresOn),
    'reference_number': reference.isEmpty ? null : reference,
  };

  License renewed([int days = 365]) {
    final t = _today();
    return License(
      id: id,
      title: title,
      organization: organization,
      category: category,
      reference: reference,
      startsOn: t,
      expiresOn: t.add(Duration(days: days)),
    );
  }
}
