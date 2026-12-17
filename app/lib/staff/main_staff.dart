import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/staff_app/domain.dart';
import '../features/staff_app/staff_ui.dart';

// The employees' app (reports, tickets and requests).
//
// Built from the same code base with the settings file the manager downloads
// from "برنامج الموظفين":
//   flutter build web|apk|windows -t lib/staff/main_staff.dart --dart-define-from-file=staff_app.json
// The name, logo, colours and services come from the server at every start
// (staff_app_config()), so a published change needs no new installation.

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment('SUPABASE_ANON_KEY');
const _name = String.fromEnvironment('STAFF_APP_NAME', defaultValue: 'خدمات تقنية المعلومات');
const _primary = String.fromEnvironment('STAFF_PRIMARY', defaultValue: '#0F2942');
const _accent = String.fromEnvironment('STAFF_ACCENT', defaultValue: '#38BDF8');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ar');
  if (_url.isEmpty || _key.isEmpty) {
    runApp(const _Message('هذه النسخة بدون إعدادات الخادم. ابنها بملف staff_app.json من صفحة "برنامج الموظفين".'));
    return;
  }
  await Supabase.initialize(url: _url, publishableKey: _key);
  runApp(StaffRoot(client: Supabase.instance.client));
}

/// Loads the published design, then shows sign-in or the app.
class StaffRoot extends StatefulWidget {
  const StaffRoot({super.key, required this.client});
  final SupabaseClient client;
  @override
  State<StaffRoot> createState() => _StaffRootState();
}

class _StaffRootState extends State<StaffRoot> {
  StaffConfig? _config;
  Uint8List? _logo;
  String? _error;
  late final StreamSubscription<AuthState> _auth;

  SupabaseClient get c => widget.client;

  @override
  void initState() {
    super.initState();
    _auth = c.auth.onAuthStateChange.listen((_) => mounted ? setState(() {}) : null);
    _load();
  }

  @override
  void dispose() {
    _auth.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final j = await c.rpc('staff_app_config');
      if (j == null) {
        setState(() => _error = 'البرنامج غير متاح حالياً. تواصل مع قسم تقنية المعلومات');
        return;
      }
      final cfg = StaffConfig(Map<String, dynamic>.from(j as Map));
      Uint8List? logo;
      if (cfg.logoKey != null) {
        try {
          logo = await c.storage.from('signed-forms').download(cfg.logoKey!);
        } catch (_) {}
      }
      setState(() {
        _config = cfg;
        _logo = logo;
        _error = null;
      });
    } catch (_) {
      setState(() => _error = 'تعذر الاتصال بالخادم. تحقق من الإنترنت ثم أعد المحاولة');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _config;
    if (cfg == null) {
      return _Message(_error ?? '', loading: _error == null, onRetry: _error == null ? null : _load);
    }
    final backend = SupabaseStaffBackend(c);
    if (c.auth.currentSession == null) {
      return StaffAppView(
        config: cfg,
        backend: backend,
        logo: _logo,
        home: StaffSignIn(
          config: cfg,
          logo: _logo,
          sendCode: (email) => c.auth.signInWithOtp(email: email, shouldCreateUser: false),
          verify: (email, code) => c.auth.verifyOTP(email: email, token: code, type: OtpType.email),
        ),
      );
    }
    return StaffAppView(key: ValueKey(c.auth.currentUser?.id), config: cfg, backend: backend, logo: _logo);
  }
}

/// The staff app talking to the server (every call checked there).
class SupabaseStaffBackend implements StaffBackend {
  SupabaseStaffBackend(this.c);
  final SupabaseClient c;

  @override
  Future<Map<String, dynamic>?> me() async {
    final j = await c.rpc('staff_me');
    return j == null ? null : Map<String, dynamic>.from(j as Map);
  }

  @override
  Future<String> submitTicket({
    required String category,
    String? title,
    required String description,
    Uint8List? photo,
    String? photoName,
    String? assetId,
  }) async {
    String? key;
    if (photo != null) {
      if (photo.length > 5 * 1024 * 1024) throw StateError('الصورة أكبر من 5 ميجابايت');
      final ext = (photoName ?? 'photo.jpg').toLowerCase().endsWith('.png') ? 'png' : 'jpg';
      key = 'staff-uploads/${c.auth.currentUser!.id}/${DateTime.now().millisecondsSinceEpoch}.$ext';
      await c.storage
          .from('signed-forms')
          .uploadBinary(key, photo, fileOptions: FileOptions(contentType: ext == 'png' ? 'image/png' : 'image/jpeg'));
    }
    final r = await c.rpc(
      'staff_submit_ticket',
      params: {'p_category': category, 'p_title': title, 'p_description': description, 'p_photo_key': key, 'p_asset_id': assetId},
    );
    return '${(r as Map)['number']}';
  }

  @override
  Future<String> submitRequest({required String type, required String title, String? details, String? system, int quantity = 1}) async {
    final r = await c.rpc(
      'staff_submit_request',
      params: {'p_type': type, 'p_title': title, 'p_details': details, 'p_target_system': system, 'p_quantity': quantity},
    );
    return '${(r as Map)['number']}';
  }

  @override
  Future<(List<StaffItem>, List<StaffItem>)> myItems() async {
    final j = Map<String, dynamic>.from(await c.rpc('staff_my_items') as Map);
    List<StaffItem> list(String k, bool t) => [
      for (final x in (j[k] as List?) ?? const []) StaffItem(Map<String, dynamic>.from(x as Map), ticket: t),
    ];
    return (list('tickets', true), list('requests', false));
  }

  @override
  Future<List<Map<String, dynamic>>> myDevices() async => [
    for (final x in (await c.rpc('staff_my_devices') as List?) ?? const []) Map<String, dynamic>.from(x as Map),
  ];

  @override
  Future<void> rate(String ticketId, int stars, String comment) =>
      c.rpc('staff_rate_ticket', params: {'p_ticket': ticketId, 'p_stars': stars, 'p_comment': comment});

  @override
  Future<void> signOut() => c.auth.signOut();
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.loading = false, this.onRetry});
  final String text;
  final bool loading;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: _name,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData(useMaterial3: true, fontFamily: 'Cairo', colorSchemeSeed: staffColor(_primary)),
    home: Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: [staffColor(_primary), staffColor(_accent)])),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _name,
              style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 20),
            if (loading) const CircularProgressIndicator(color: Colors.white),
            if (!loading)
              Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: onRetry, child: const Text('إعادة المحاولة')),
            ],
          ],
        ),
      ),
    ),
  );
}
