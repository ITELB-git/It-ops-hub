import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import '../../core/widgets/developer_mark.dart';
import '../../core/config/branches.dart';
import '../../core/di.dart';
import '../../core/layout/app_logo.dart';
import '../../core/security/auth_service.dart';
import '../../core/security/rbac.dart';
import '../../core/theme/app_theme.dart';
import '../settings/settings_page.dart' show NewLocalUserForm;
import 'login_backdrop.dart';
import '../../core/i18n/text.dart';
import '../../core/i18n/language.dart';

/// Interactive sign-in screen shown when the app opens.
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});
  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _login = TextEditingController();
  final _secret = TextEditingController();
  final _secretFocus = FocusNode();
  final _backdrop = BackdropController();
  final _secretKey = GlobalKey();
  final _cardKey = GlobalKey();
  final _computerKey = GlobalKey();
  String? _userId;
  bool _busy = false;
  bool _obscure = true;

  /// Branch to work in after signing in (the branches are created by the
  /// manager in Settings). The last choice is remembered on this device.
  static const _branchKey = 'login.branch';
  late String _branch = () {
    final v = ref.read(storeProvider).meta(_branchKey);
    return v != null && (v == Branches.all || Branches.codes.contains(v)) ? v : Branches.all;
  }();
  bool _capsLock = false;
  String? _error;
  int _shake = 0;
  bool _revealed = false; // the sign-in box stays hidden until the computer is pressed

  static const _features = [
    'تتبّع الأجهزة والعهد لكل موظف',
    'بلاغات الموظفين من التطبيق والواتساب',
    'تنبيهات قبل انتهاء التراخيص والعقود',
    'كلمات مرور الأجهزة مشفّرة ومحمية',
    'يعمل بدون إنترنت ويتزامن تلقائيًا',
  ];

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _login.dispose();
    _secret.dispose();
    _secretFocus.dispose();
    _backdrop.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent _) {
    final caps = HardwareKeyboard.instance.lockModesEnabled.contains(KeyboardLockMode.capsLock);
    if (caps != _capsLock && mounted) setState(() => _capsLock = caps);
    return false;
  }

  /// Sends a ripple through the background from the centre of [key]'s widget.
  void _pulseFrom(GlobalKey key, {Color color = const Color(0xFF38BDF8), double strength = 1}) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    _backdrop.pulse(box.localToGlobal(box.size.center(Offset.zero)), color: color, strength: strength);
  }

  Future<void> _submit() async {
    final auth = ref.read(authServiceProvider);
    final login = auth.isRemote ? _login.text.trim() : _userId;
    if (login == null || login.isEmpty || _secret.text.isEmpty) {
      _fail(auth.isRemote ? 'أدخل البريد الإلكتروني وكلمة المرور' : 'أدخل الرمز السري');
      return;
    }
    _pulseFrom(_cardKey, strength: 1.3);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).signIn(login, _secret.text);
      final user = ref.read(sessionProvider);
      ref.read(storeProvider).setMeta(_branchKey, _branch);
      ref.read(branchFilterProvider); // starts at the user's own branch, if any
      if (user != null && user.branch == null) ref.read(branchFilterProvider.notifier).set(_branch);
    } on AccessDenied catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail('تعذّر تسجيل الدخول، تحقق من البيانات أو الاتصال');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    _pulseFrom(_cardKey, color: AppColors.rose, strength: 1.2);
    setState(() {
      _error = message;
      _shake++;
    });
    _secret.clear();
    _secretFocus.requestFocus();
  }

  String get _greeting {
    final h = DateTime.now().hour;
    return h < 12 ? 'صباح الخير' : 'مساء الخير';
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authServiceProvider);
    final local = auth is LocalAuthService ? auth : null;
    final firstRun = local != null && !local.hasUsers;
    final users = local?.users ?? const [];
    if (local != null && (_userId == null || !users.any((u) => u['id'] == _userId)) && users.isNotEmpty) {
      _userId = users.first['id'] as String;
    }

    return Scaffold(
      backgroundColor: AppColors.navy,
      body: Stack(
        children: [
          Positioned.fill(
            child: NetworkBackdrop(
              controller: _backdrop,
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 920;
                    final card = _card(local, firstRun, users);
                    if (!wide) {
                      return Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Column(
                              children: [
                                const OrbitingLogo(size: 64, child: AppLogo(size: 64)),
                                const SizedBox(height: 6),
                                const EnterFrom(
                                  delay: 150,
                                  child: Text(
                                    AppConfig.appName,
                                    style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 2),
                                  ),
                                ),
                                const EnterFrom(
                                  delay: 250,
                                  child: Text(AppConfig.tagline, style: TextStyle(color: Colors.white70, fontSize: 13)),
                                ),
                                const SizedBox(height: 10),
                                EnterFrom(
                                  delay: 300,
                                  child: SizedBox(
                                    height: 22,
                                    child: TypewriterText(_features, style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 13)),
                                  ),
                                ),
                                const SizedBox(height: 18),
                                EnterFrom(
                                  delay: 400,
                                  dy: 40,
                                  child: _gate(PointerTilt(controller: _backdrop, maxTilt: 0.05, child: card), 120),
                                ),
                                const SizedBox(height: 14),
                                _status(local != null),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          flex: 6,
                          child: PointerTilt(
                            controller: _backdrop,
                            maxTilt: 0,
                            shift: -18,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 64),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const OrbitingLogo(size: 84, child: AppLogo(size: 84)),
                                  const SizedBox(height: 12),
                                  const EnterFrom(
                                    delay: 150,
                                    child: Text(
                                      AppConfig.appName,
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 56,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 4,
                                        height: 1.1,
                                      ),
                                    ),
                                  ),
                                  const EnterFrom(
                                    delay: 250,
                                    child: Text(AppConfig.tagline, style: TextStyle(color: Colors.white70, fontSize: 20)),
                                  ),
                                  const SizedBox(height: 22),
                                  EnterFrom(
                                    delay: 350,
                                    child: SizedBox(
                                      height: 34,
                                      child: TypewriterText(
                                        _features,
                                        style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 20, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 26),
                                  EnterFrom(
                                    delay: 500,
                                    child: Wrap(
                                      spacing: 10,
                                      runSpacing: 10,
                                      children: [
                                        for (final (icon, label) in const [
                                          (Icons.devices_other_rounded, 'الأصول والعهد'),
                                          (Icons.support_agent_rounded, 'البلاغات'),
                                          (Icons.sim_card_rounded, 'الشرائح'),
                                          (Icons.verified_user_rounded, 'التراخيص'),
                                          (Icons.lock_rounded, 'خزنة كلمات المرور'),
                                        ])
                                          _FeatureChip(icon: icon, label: label),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 5,
                          child: Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(32),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 430),
                                child: Column(
                                  children: [
                                    EnterFrom(
                                      delay: 300,
                                      dy: 40,
                                      child: _gate(PointerTilt(controller: _backdrop, maxTilt: 0.07, child: card), 190),
                                    ),
                                    const SizedBox(height: 16),
                                    _status(local != null),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
          const Positioned(left: 0, right: 0, bottom: 6, child: IgnorePointer(child: DeveloperMark())),
          const PositionedDirectional(top: 8, end: 8, child: SafeArea(child: LanguageToggle(light: true))),
        ],
      ),
    );
  }

  /// Shows the computer until it is pressed, then the sign-in box grows out of it.
  Widget _gate(Widget card, double computerSize) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 550),
    reverseDuration: const Duration(milliseconds: 250),
    switchInCurve: Curves.easeOutBack,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, a) => FadeTransition(
      opacity: a,
      child: ScaleTransition(scale: Tween(begin: 0.6, end: 1.0).animate(a), child: child),
    ),
    child: _revealed
        ? KeyedSubtree(key: const ValueKey('login-card'), child: card)
        : KeyedSubtree(
            key: const ValueKey('login-computer'),
            child: ComputerButton(
              key: _computerKey,
              size: computerSize,
              onPress: () => _pulseFrom(_computerKey, strength: 1.4),
              onOpen: _open,
            ),
          ),
  );

  void _open() {
    setState(() => _revealed = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _secretFocus.requestFocus();
    });
  }

  void _close() {
    _pulseFrom(_cardKey, strength: 0.8);
    setState(() {
      _revealed = false;
      _error = null;
    });
    _secret.clear();
  }

  Widget _card(LocalAuthService? local, bool firstRun, List<Map<String, dynamic>> users) {
    final body = firstRun
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Heading(title: 'مرحبًا بك في ITMS', subtitle: 'الإعداد الأول: أنشئ حساب مدير تقنية المعلومات'),
              const SizedBox(height: 16),
              NewLocalUserForm(forceManager: true, onCreated: () => setState(() {})),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Heading(title: _greeting, subtitle: 'سجّل الدخول للمتابعة'),
              const SizedBox(height: 18),
              if (local != null) ...[
                const Text(
                  'اختر حسابك',
                  style: TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final u in users)
                      _UserChip(
                        name: u['name'] as String,
                        role: AppRole.parse(u['role'] as String?).arabicTitle,
                        selected: u['id'] == _userId,
                        onTap: () {
                          setState(() {
                            _userId = u['id'] as String;
                            _error = null;
                          });
                          _secretFocus.requestFocus();
                          _pulseFrom(_secretKey, strength: 0.6);
                        },
                      ),
                  ],
                ),
              ] else
                TextField(
                  controller: _login,
                  onChanged: (_) => _pulseFrom(_cardKey, strength: 0.3),
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => _secretFocus.requestFocus(),
                  decoration: InputDecoration(
                    labelText: tr('البريد الإلكتروني للعمل'),
                    hintText: tr('name@company.com'),
                    prefixIcon: Icon(Icons.alternate_email_rounded),
                  ),
                ),
              const SizedBox(height: 14),
              TextField(
                key: _secretKey,
                controller: _secret,
                focusNode: _secretFocus,
                autofocus: local != null,
                obscureText: _obscure,
                textDirection: TextDirection.ltr,
                keyboardType: local != null ? TextInputType.number : TextInputType.visiblePassword,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  _pulseFrom(_secretKey, strength: 0.35);
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  labelText: tr(local != null ? 'الرمز السري (PIN)' : 'كلمة المرور'),
                  prefixIcon: const Icon(Icons.key_rounded),
                  suffixIcon: IconButton(
                    tooltip: tr(_obscure ? 'إظهار' : 'إخفاء'),
                    icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_capsLock)
                      const _Note(
                        icon: Icons.keyboard_capslock_rounded,
                        text: 'زر الأحرف الكبيرة (Caps Lock) مفعّل',
                        color: AppColors.amber,
                      ),
                    if (_error != null) _Note(icon: Icons.error_outline_rounded, text: _error!, color: AppColors.rose),
                  ],
                ),
              ),
              if (Branches.codes.length > 1) ...[
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: _branch,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('الفرع'), prefixIcon: Icon(Icons.location_on_outlined)),
                  items: [
                    for (final c in [Branches.all, ...Branches.codes]) DropdownMenuItem(value: c, child: Text(Branches.label(c))),
                  ],
                  onChanged: (v) => setState(() => _branch = v ?? Branches.all),
                ),
              ],
              const SizedBox(height: 18),
              _SignInButton(busy: _busy, onPressed: _submit),
              if (local == null && ref.read(supabaseProvider) != null)
                TextButton(
                  onPressed: () async {
                    final email = await showDialog<String>(
                      context: context,
                      builder: (_) => SetPasswordDialog(client: ref.read(supabaseProvider)!, email: _login.text.trim()),
                    );
                    if (email != null && mounted) {
                      _login.text = email;
                      _secretFocus.requestFocus();
                    }
                  },
                  child: const Text('أول دخول / نسيت كلمة المرور'),
                ),
            ],
          );

    return Shake(
      key: _cardKey,
      trigger: _shake,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.6)),
              boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 40, offset: Offset(0, 18))],
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AutofillGroup(child: body),
                PositionedDirectional(
                  top: -10,
                  end: -10,
                  child: IconButton(
                    tooltip: tr('إخفاء'),
                    icon: const Icon(Icons.close_rounded, color: AppColors.muted),
                    onPressed: _close,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _status(bool standalone) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      _PulseDot(color: standalone ? AppColors.amber : AppColors.emerald),
      const SizedBox(width: 8),
      Text(
        standalone ? 'وضع مستقل: البيانات محفوظة على هذا الجهاز' : 'متصل بالخادم المركزي',
        style: const TextStyle(color: Colors.white70, fontSize: 12),
      ),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.subtitle});
  final String title, subtitle;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: AppColors.navy),
      ),
      const SizedBox(height: 2),
      Text(subtitle, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
    ],
  );
}

class _UserChip extends StatefulWidget {
  const _UserChip({required this.name, required this.role, required this.selected, required this.onTap});
  final String name, role;
  final bool selected;
  final VoidCallback onTap;
  @override
  State<_UserChip> createState() => _UserChipState();
}

class _UserChipState extends State<_UserChip> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    final initial = widget.name.trim().isEmpty ? '?' : widget.name.trim().characters.first;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: sel ? const Color(0xFFE0F2FE) : (_hover ? AppColors.surface : Colors.white),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: sel ? AppColors.sky : AppColors.border, width: sel ? 1.6 : 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: sel ? AppColors.sky : AppColors.navy, shape: BoxShape.circle),
                child: Text(
                  initial,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.name,
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy, fontSize: 13),
                  ),
                  Text(widget.role, style: const TextStyle(color: AppColors.muted, fontSize: 11)),
                ],
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: sel
                    ? const Padding(
                        key: ValueKey(1),
                        padding: EdgeInsetsDirectional.only(start: 6),
                        child: Icon(Icons.check_circle_rounded, color: AppColors.sky, size: 18),
                      )
                    : const SizedBox(key: ValueKey(0), width: 0),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SignInButton extends StatefulWidget {
  const _SignInButton({required this.busy, required this.onPressed});
  final bool busy;
  final VoidCallback onPressed;
  @override
  State<_SignInButton> createState() => _SignInButtonState();
}

class _SignInButtonState extends State<_SignInButton> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      onTap: widget.busy ? null : widget.onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(colors: _hover ? const [AppColors.sky, Color(0xFF0369A1)] : const [AppColors.navy, Color(0xFF16406A)]),
          boxShadow: [
            BoxShadow(
              color: (_hover ? AppColors.sky : AppColors.navy).withValues(alpha: _hover ? 0.35 : 0.18),
              blurRadius: _hover ? 18 : 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: widget.busy
              ? const SizedBox(
                  key: ValueKey('busy'),
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                )
              : Row(
                  key: const ValueKey('idle'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'دخول',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                    const SizedBox(width: 8),
                    AnimatedSlide(
                      duration: const Duration(milliseconds: 220),
                      offset: Offset(_hover ? -0.25 : 0, 0),
                      child: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20),
                    ),
                  ],
                ),
        ),
      ),
    ),
  );
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(30),
      border: Border.all(color: const Color(0x5538BDF8)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: const Color(0xFF7DD3FC)),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}

class _PulseDot extends StatefulWidget {
  const _PulseDot({required this.color});
  final Color color;
  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!still && !_c.isAnimating) _c.repeat();
    if (still) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 18,
    height: 18,
    child: AnimatedBuilder(
      animation: _c,
      builder: (_, _) => Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 8 + 10 * _c.value,
            height: 8 + 10 * _c.value,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color.withValues(alpha: 0.4 * (1 - _c.value)),
            ),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
          ),
        ],
      ),
    ),
  );
}

/// First sign-in of an invited person, or a forgotten password: a one-time
/// code is sent to the company e-mail, then the person chooses a password.
/// (The Supabase e-mail template must include {{ .Token }}; see docs/DEPLOYMENT.md.)
class SetPasswordDialog extends StatefulWidget {
  const SetPasswordDialog({super.key, required this.client, this.email = ''});
  final SupabaseClient client;
  final String email;
  @override
  State<SetPasswordDialog> createState() => _SetPasswordDialogState();
}

class _SetPasswordDialogState extends State<SetPasswordDialog> {
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  bool _sent = false;
  bool _busy = false;
  String? _error;

  Future<void> _step(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } on AuthException catch (e) {
      _error = e.message.contains('Signups not allowed') || e.message.contains('not found')
          ? 'هذا البريد غير مدعو. اطلب من مدير تقنية المعلومات إرسال دعوة.'
          : (e.message.contains('expired') || e.message.contains('invalid') ? 'الرمز غير صحيح أو انتهت صلاحيته' : e.message);
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _send() => _step(() async {
    final e = _email.text.trim().toLowerCase();
    if (!e.contains('@')) throw 'أدخل بريد العمل';
    await widget.client.auth.signInWithOtp(email: e, shouldCreateUser: false);
    _sent = true;
  });

  Future<void> _confirm() => _step(() async {
    if (_pass.text.length < 8) throw 'كلمة المرور 8 أحرف على الأقل';
    if (_pass.text != _pass2.text) throw 'كلمتا المرور غير متطابقتين';
    final e = _email.text.trim().toLowerCase();
    await widget.client.auth.verifyOTP(type: OtpType.email, email: e, token: _code.text.trim());
    await widget.client.auth.updateUser(UserAttributes(password: _pass.text));
    await widget.client.auth.signOut();
    if (mounted) Navigator.pop(context, e);
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('أول دخول / نسيت كلمة المرور'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _email,
              enabled: !_sent,
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('البريد الإلكتروني للعمل')),
            ),
            if (_sent) ...[
              const SizedBox(height: 8),
              const Text('أرسلنا رمزاً إلى بريدك. أدخله ثم اختر كلمة المرور.', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: tr('الرمز المرسل إلى البريد')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _pass,
                obscureText: true,
                decoration: InputDecoration(labelText: tr('كلمة المرور الجديدة')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _pass2,
                obscureText: true,
                decoration: InputDecoration(labelText: tr('تأكيد كلمة المرور')),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: AppColors.rose, fontWeight: FontWeight.w700),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(onPressed: _busy ? null : (_sent ? _confirm : _send), child: Text(_sent ? 'حفظ كلمة المرور' : 'إرسال الرمز')),
      ],
    );
  }
}
