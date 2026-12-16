import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/di.dart';
import '../../core/layout/app_logo.dart';
import '../../core/security/auth_service.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../settings/settings_page.dart' show NewLocalUserForm;

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});
  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _login = TextEditingController();
  final _secret = TextEditingController();
  String? _userId;
  bool _busy = false;

  Future<void> _submit() async {
    final auth = ref.read(authServiceProvider);
    final login = auth.isRemote ? _login.text : _userId;
    if (login == null || login.isEmpty || _secret.text.isEmpty) return;
    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).signIn(login, _secret.text);
    } on AccessDenied catch (e) {
      if (mounted) showToast(context, e.message, error: true);
    } catch (e) {
      if (mounted) showToast(context, 'فشل تسجيل الدخول: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authServiceProvider);
    final local = auth is LocalAuthService ? auth : null;
    final firstRun = local != null && !local.hasUsers;
    final users = local?.users ?? const [];
    if (local != null && _userId == null && users.isNotEmpty) _userId = users.first['id'] as String;

    return Scaffold(
      backgroundColor: AppColors.navy,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(children: [
              const AppLogo(size: 72),
              const SizedBox(height: 12),
              const Text(AppConfig.appName, style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
              const Text('${AppConfig.companyName} — قسم تقنية المعلومات', style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 24),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: firstRun
                      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          const Text('الإعداد الأول: إنشاء حساب مدير تقنية المعلومات',
                              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                          const SizedBox(height: 12),
                          NewLocalUserForm(forceManager: true, onCreated: () => setState(() {})),
                        ])
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          const Text('تسجيل الدخول', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: AppColors.navy)),
                          const SizedBox(height: 16),
                          if (local != null)
                            Select<String>(
                              label: 'المستخدم',
                              width: null,
                              value: _userId!,
                              items: {
                                for (final u in users) u['id'] as String: '${u['name']} — ${AppRole.parse(u['role'] as String?).title}'
                              },
                              onChanged: (v) => setState(() => _userId = v),
                            )
                          else
                            TextField(
                              controller: _login,
                              keyboardType: TextInputType.emailAddress,
                              textDirection: TextDirection.ltr,
                              decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                            ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _secret,
                            obscureText: true,
                            keyboardType: local != null ? TextInputType.number : TextInputType.visiblePassword,
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(labelText: local != null ? 'الرمز السري (PIN)' : 'كلمة المرور'),
                          ),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: _busy
                                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Text('دخول'),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            local != null ? 'وضع مستقل: البيانات على هذا الجهاز' : 'متصل بالخادم المركزي',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11, color: AppColors.muted),
                          ),
                        ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
