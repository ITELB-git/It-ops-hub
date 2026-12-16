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
  static const appName = 'IT-Ops Hub';
  static const tagline = 'إدارة قسم تقنية المعلومات';

  /// License counters turn red at or below this number of days.
  static const licenseUrgentDays = 20;

  /// How often the background sync runs when a server is connected.
  static const syncInterval = Duration(minutes: 2);
}
