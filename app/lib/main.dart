import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/config/org_settings.dart';
import 'core/di.dart';
import 'core/org/org_data.dart';
import 'core/storage/legacy_migration.dart';
import 'core/storage/local_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ar');

  // 1. Local database (always available, works offline).
  final store = await LocalStore.open();

  // 2. Optional central server: build-time define or Settings screen.
  final url = store.meta('cfg.server_url') ?? AppConfig.supabaseUrl;
  final key = store.meta('cfg.server_key') ?? AppConfig.supabaseAnonKey;
  SupabaseClient? client;
  if (url.isNotEmpty && key.isNotEmpty) {
    try {
      await Supabase.initialize(url: url, publishableKey: key);
      client = Supabase.instance.client;
    } catch (_) {
      client = null; // bad config: fall back to standalone
    }
  }

  // 3. Reference data (branches, lists) and a one-time upgrade of data saved
  //    by earlier versions. In server mode the sync keeps them up to date.
  OrgData.attach(store);
  OrgSettings.load(store);
  LegacyMigration.run(store);

  final container = ProviderContainer(overrides: [
    storeProvider.overrideWithValue(store),
    supabaseProvider.overrideWithValue(client),
  ]);
  await container.read(sessionProvider.notifier).restore();
  container.read(syncProvider.notifier).start(AppConfig.syncInterval);

  runApp(UncontrolledProviderScope(container: container, child: const ItmsApp()));
}
