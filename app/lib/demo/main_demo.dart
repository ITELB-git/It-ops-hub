import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../app.dart';
import '../core/config/org_settings.dart';
import '../core/di.dart';
import '../core/org/org_data.dart';
import '../core/security/auth_service.dart';
import '../core/security/rbac.dart';
import '../core/storage/memory_local_store.dart';
import '../features/strategy/application.dart';
import 'demo_data.dart';
import '../core/i18n/text.dart';

// Demo build for looking around (web): fictitious data, no server, nothing
// saved. Never part of the real builds (they start from lib/main.dart).
//   flutter build web -t lib/demo/main_demo.dart --no-web-resources-cdn
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting();

  final store = MemoryLocalStore();
  OrgData.attach(store);
  loadSampleData(store);
  addSampleCustodyDocs(store);
  addSampleProcurement(store);
  final auth = LocalAuthService(store);
  await auth.createUser(name: 'مدير تقنية المعلومات', role: AppRole.itManager, pin: '1234');
  await auth.createUser(name: 'أخصائي شبكات تجريبي', role: AppRole.itSpecialist, branch: 'HQ', pin: '1234');
  await auth.createUser(name: 'دعم فني تجريبي', role: AppRole.helpDesk, pin: '1234');
  String id(String n) => auth.users.firstWhere((u) => u['name'] == n)['id'] as String;
  addSampleDeviceHistory(store, registeredBy: id('أخصائي شبكات تجريبي'));
  addSampleEmployeeFile(store, createdBy: id('أخصائي شبكات تجريبي'));
  addSampleStrategy(store);
  addSampleSimDetails(store);
  addSampleBills(store);
  addSampleDeviceFiles(store, by: id('أخصائي شبكات تجريبي'));
  addSampleCards(store);
  addSampleStaffApp(store);
  OrgSettings.load(store);

  final container = ProviderContainer(overrides: [storeProvider.overrideWithValue(store), supabaseProvider.overrideWithValue(null)]);
  await container.read(strategyActionsProvider).syncAutoProgress();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const Directionality(
        textDirection: TextDirection.rtl,
        child: Stack(
          children: [
            ItmsApp(),
            Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: _DemoRibbon())),
          ],
        ),
      ),
    ),
  );
}

class _DemoRibbon extends StatelessWidget {
  const _DemoRibbon();
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(color: const Color(0xE6F59E0B), borderRadius: BorderRadius.circular(20)),
      child: const Text(
        'نسخة اطلاع ببيانات وهمية • الرمز السري لكل الحسابات: 1234 • لا يُحفظ شيء',
        style: TextStyle(
          fontFamily: 'Cairo',
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: Color(0xFF1F2937),
          decoration: TextDecoration.none,
        ),
      ),
    ),
  );
}
