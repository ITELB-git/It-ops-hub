/// Build-time configuration.
///
/// Pass values with `--dart-define`, e.g.
/// `flutter build windows --dart-define=SUPABASE_URL=https://xyz.supabase.co --dart-define=SUPABASE_ANON_KEY=...`
///
/// When no server is configured the app runs in **standalone mode**: all data
/// lives in the encrypted local database on the device. The server address can
/// also be set later from the Settings screen.
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const appName = 'ITMS';
  static const tagline = 'نظام إدارة تقنية المعلومات';

  /// The developer's mark (About, sign-in screen, file properties, installer).
  static const version = String.fromEnvironment('APP_VERSION', defaultValue: '1.3.0');
  static const developer = 'محمد الحسن عمر';
  static const developerEn = 'Mohamed Elhassan Omar';
  static const copyright = '© 2026 محمد الحسن عمر. جميع الحقوق محفوظة.';

  /// License counters turn red at or below this number of days.
  static const licenseUrgentDays = 20;

  /// How often the background sync runs when a server is connected.
  static const syncInterval = Duration(minutes: 2);
}
