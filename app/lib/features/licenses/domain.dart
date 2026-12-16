import '../../core/config/app_config.dart';
import '../../core/storage/repository.dart';
import '../../core/utils/json.dart';

class License implements Entity {
  License({
    required this.id,
    required this.title,
    this.organization = '',
    required this.startsOn,
    required this.expiresOn,
  });

  @override
  final String id;
  final String title;
  final String organization;
  final DateTime startsOn;
  final DateTime expiresOn;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  int get daysLeft => expiresOn.difference(_today()).inDays;
  int get totalDays => expiresOn.difference(startsOn).inDays.clamp(1, 100000);
  double get remainingRatio => (daysLeft / totalDays).clamp(0.0, 1.0);
  bool get isUrgent => daysLeft <= AppConfig.licenseUrgentDays;
  bool get isExpired => daysLeft < 0;

  factory License.fromJson(Map<String, dynamic> j) => License(
        id: s(j, 'id'),
        title: s(j, 'title'),
        organization: s(j, 'organization'),
        startsOn: DateTime.parse(s(j, 'starts_on')),
        expiresOn: DateTime.parse(s(j, 'expires_on')),
      );

  static String _d(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'organization': organization,
        'starts_on': _d(startsOn),
        'expires_on': _d(expiresOn),
      };

  License renewed([int days = 365]) {
    final t = _today();
    return License(id: id, title: title, organization: organization, startsOn: t, expiresOn: t.add(Duration(days: days)));
  }
}
