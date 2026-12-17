import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;
import 'package:url_launcher/url_launcher.dart';

import '../../core/io/files.dart';
import '../../core/widgets/developer_mark.dart';
import 'domain.dart';

// The staff app's screens. The same widgets run in the published staff app
// (lib/staff/main_staff.dart, talking to the server) and in the manager's
// live preview (an in-memory backend), so what the manager designs is
// exactly what employees get.

/// The published design as the staff app reads it (`staff_app_config()`).
class StaffConfig {
  StaffConfig(this.j);
  final Map<String, dynamic> j;

  String get appName => (j['app_name'] ?? 'خدمات تقنية المعلومات').toString();
  String get company => (j['company_name'] ?? '').toString();
  String get tagline => (j['tagline'] ?? '').toString();
  String? get logoKey => j['logo_key']?.toString();
  Color get primary => staffColor((j['primary_color'] ?? '#0F2942').toString());
  Color get accent => staffColor((j['accent_color'] ?? '#38BDF8').toString());
  bool get dark => j['theme'] == 'dark';
  bool get grid => j['layout'] != 'list';
  double get radius => j['corner_style'] == 'square' ? 4 : 18;
  String get welcome => (j['welcome_text'] ?? '').toString();
  String get phone => (j['support_phone'] ?? '').toString();
  String get whatsapp => (j['support_whatsapp'] ?? '').toString();
  String get email => (j['support_email'] ?? '').toString();
  bool get allowPhoto => j['allow_photo'] != false;
  bool get allowRating => j['allow_rating'] != false;
  List<StaffService> get services => [for (final s in (j['services'] as List?) ?? const []) ?StaffService.parse(s.toString())];
  List<String> get requestTypes => [for (final s in (j['request_types'] as List?) ?? const []) s.toString()];
  List<(String, String)> _pairs(String k) => [
    for (final m in (j[k] as List?) ?? const []) ((m as Map)['code'].toString(), m['label'].toString()),
  ];
  List<(String, String)> get categories => _pairs('ticket_categories');
  List<(String, String)> get systems => _pairs('systems');
  bool get hasContact => phone.isNotEmpty || whatsapp.isNotEmpty || email.isNotEmpty;
}

ThemeData staffTheme(StaffConfig c) {
  final scheme = ColorScheme.fromSeed(
    seedColor: c.primary,
    brightness: c.dark ? Brightness.dark : Brightness.light,
  ).copyWith(primary: c.dark ? c.accent : c.primary, secondary: c.accent);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(c.radius));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Cairo',
    scaffoldBackgroundColor: c.dark ? const Color(0xFF0B1220) : const Color(0xFFF4F6FA),
    cardTheme: CardThemeData(elevation: 0, shape: shape, color: c.dark ? const Color(0xFF141E30) : Colors.white, margin: EdgeInsets.zero),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 48),
        textStyle: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.dark ? const Color(0xFF141E30) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(c.radius * 0.7)),
    ),
    chipTheme: ChipThemeData(shape: shape),
  );
}

/// A ticket or request as the employee sees it.
class StaffItem {
  StaffItem(this.j, {required this.ticket});
  final Map<String, dynamic> j;
  final bool ticket;
  String get id => j['id'].toString();
  String get number => ticket ? '#${j['number'] ?? '—'}' : (j['number'] ?? '—').toString();
  String get title => (j['title'] ?? j['description'] ?? '').toString();
  String get status => j['status'].toString();
  DateTime? get at => DateTime.tryParse((j['created_at'] ?? '').toString())?.toLocal();
  int? get rating => (j['rating'] as num?)?.toInt();
  String get note => (j['resolution_notes'] ?? j['decision_notes'] ?? '').toString();
  bool get rateable => ticket && (status == 'resolved' || status == 'closed') && rating == null;
}

const _ticketStatus = <String, (String, Color)>{
  'pending': ('تم الاستلام', Color(0xFFF59E0B)),
  'in_progress': ('قيد المعالجة', Color(0xFF0EA5E9)),
  'waiting_user': ('بانتظارك', Color(0xFF8B5CF6)),
  'resolved': ('تم الحل', Color(0xFF10B981)),
  'closed': ('مغلق', Color(0xFF10B981)),
  'cancelled': ('ملغى', Color(0xFF94A3B8)),
};
const _requestStatus = <String, (String, Color)>{
  'submitted': ('قيد المراجعة', Color(0xFFF59E0B)),
  'approved': ('موافق عليه', Color(0xFF0EA5E9)),
  'rejected': ('مرفوض', Color(0xFFF43F5E)),
  'purchasing': ('قيد الشراء', Color(0xFF6366F1)),
  'ordered': ('تم طلب الشراء', Color(0xFF8B5CF6)),
  'ready': ('جاهز للاستلام', Color(0xFF06B6D4)),
  'fulfilled': ('تم التسليم', Color(0xFF10B981)),
  'cancelled': ('ملغى', Color(0xFF94A3B8)),
};

/// What the screens need from the server (or from the preview).
abstract class StaffBackend {
  Future<Map<String, dynamic>?> me();
  Future<String> submitTicket({
    required String category,
    String? title,
    required String description,
    Uint8List? photo,
    String? photoName,
    String? assetId,
  });
  Future<String> submitRequest({required String type, required String title, String? details, String? system, int quantity = 1});
  Future<(List<StaffItem>, List<StaffItem>)> myItems();
  Future<List<Map<String, dynamic>>> myDevices();
  Future<void> rate(String ticketId, int stars, String comment);
  Future<void> signOut();
}

/// The whole staff app for a signed-in employee.
class StaffAppView extends StatelessWidget {
  const StaffAppView({super.key, required this.config, required this.backend, this.logo, this.home});
  final StaffConfig config;
  final StaffBackend backend;
  final Uint8List? logo;
  final Widget? home;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: config.appName,
    debugShowCheckedModeBanner: false,
    theme: staffTheme(config),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: home ?? StaffHome(config: config, backend: backend, logo: logo),
  );
}

/// The app's logo or its first letter.
class StaffLogo extends StatelessWidget {
  const StaffLogo({super.key, required this.config, this.logo, this.size = 52});
  final StaffConfig config;
  final Uint8List? logo;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(config.radius * size / 60),
      boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 4))],
    ),
    padding: EdgeInsets.all(size * 0.12),
    child: logo != null
        ? Image.memory(logo!, fit: BoxFit.contain)
        : Center(
            child: Text(
              config.appName.characters.first,
              style: TextStyle(fontSize: size * 0.45, fontWeight: FontWeight.w900, color: config.primary),
            ),
          ),
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.config, this.logo, required this.child});
  final StaffConfig config;
  final Uint8List? logo;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [config.primary, Color.lerp(config.primary, config.accent, 0.45)!],
        begin: AlignmentDirectional.topStart,
        end: AlignmentDirectional.bottomEnd,
      ),
      borderRadius: BorderRadius.vertical(bottom: Radius.circular(config.radius * 1.6)),
    ),
    padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 18, 20, 22),
    child: child,
  );
}

class StaffHome extends StatefulWidget {
  const StaffHome({super.key, required this.config, required this.backend, this.logo});
  final StaffConfig config;
  final StaffBackend backend;
  final Uint8List? logo;
  @override
  State<StaffHome> createState() => _StaffHomeState();
}

class _StaffHomeState extends State<StaffHome> {
  Map<String, dynamic>? _me;
  (List<StaffItem>, List<StaffItem>)? _items;

  StaffConfig get c => widget.config;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await widget.backend.me();
      final items = c.services.contains(StaffService.myItems) ? await widget.backend.myItems() : null;
      if (mounted) {
        setState(() {
          _me = me;
          _items = items;
        });
      }
    } catch (_) {}
  }

  Future<void> _open(StaffService s) async {
    final page = switch (s) {
      StaffService.tickets => TicketFormPage(config: c, backend: widget.backend),
      StaffService.requests => RequestFormPage(config: c, backend: widget.backend),
      StaffService.myItems => MyItemsPage(config: c, backend: widget.backend),
      StaffService.myDevices => MyDevicesPage(config: c, backend: widget.backend),
      StaffService.contact => ContactPage(config: c),
    };
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final services = c.services.where((s) => s != StaffService.contact || c.hasContact).toList();
    final open = _items == null
        ? 0
        : [
            ..._items!.$1.where((t) => !{'resolved', 'closed', 'cancelled'}.contains(t.status)),
            ..._items!.$2.where((r) => !{'fulfilled', 'rejected', 'cancelled'}.contains(r.status)),
          ].length;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            _Header(
              config: c,
              logo: widget.logo,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      StaffLogo(config: c, logo: widget.logo),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.appName,
                              style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900),
                            ),
                            if (c.company.isNotEmpty)
                              Text(
                                c.company,
                                style: TextStyle(color: c.accent, fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'تسجيل الخروج',
                        onPressed: widget.backend.signOut,
                        icon: const Icon(Icons.logout, color: Colors.white70),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'مرحباً${_me?['name'] == null ? '' : '، ${_me!['name']}'}',
                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    c.welcome.isNotEmpty ? c.welcome : (c.tagline.isNotEmpty ? c.tagline : 'كيف نقدر نساعدك اليوم؟'),
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  if (open > 0) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(c.radius)),
                      child: Text(
                        'لديك $open طلب/بلاغ مفتوح',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: c.grid
                  ? GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.85,
                      children: [
                        for (final s in services)
                          Card(
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _open(s),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: scheme.primary.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(c.radius * 0.7),
                                      ),
                                      child: Icon(s.icon, color: scheme.primary, size: 26),
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(s.label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                                        Text(
                                          s.hint,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : Column(
                      children: [
                        for (final s in services)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Card(
                              clipBehavior: Clip.antiAlias,
                              child: ListTile(
                                onTap: () => _open(s),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                leading: CircleAvatar(
                                  backgroundColor: scheme.primary.withValues(alpha: 0.12),
                                  child: Icon(s.icon, color: scheme.primary),
                                ),
                                title: Text(s.label, style: const TextStyle(fontWeight: FontWeight.w800)),
                                subtitle: Text(s.hint, style: const TextStyle(fontSize: 12)),
                                trailing: const Icon(Icons.chevron_left),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            if (_items != null && (_items!.$1.isNotEmpty || _items!.$2.isNotEmpty)) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  'آخر التحديثات',
                  style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onSurface),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Column(
                  children: [
                    for (final i in ([
                      ..._items!.$1,
                      ..._items!.$2,
                    ]..sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)))).take(3))
                      _ItemTile(item: i, config: c),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.config, this.onRate});
  final StaffItem item;
  final StaffConfig config;
  final VoidCallback? onRate;
  @override
  Widget build(BuildContext context) {
    final st = (item.ticket ? _ticketStatus : _requestStatus)[item.status] ?? (item.status, Colors.grey);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(item.ticket ? Icons.support_agent_rounded : Icons.add_shopping_cart_rounded, size: 18, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: st.$2.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
                    child: Text(
                      st.$1,
                      style: TextStyle(color: st.$2, fontWeight: FontWeight.w800, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
              Text(
                '${item.number}${item.at == null ? '' : ' • ${intl.DateFormat('yyyy/MM/dd – HH:mm').format(item.at!)}'}',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
              if (item.note.isNotEmpty) Text(item.note, style: const TextStyle(fontSize: 12.5)),
              if (item.rating != null)
                Row(
                  children: [
                    for (var i = 0; i < 5; i++) Icon(i < item.rating! ? Icons.star : Icons.star_border, size: 16, color: Colors.amber),
                  ],
                ),
              if (onRate != null && item.rateable)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(onPressed: onRate, icon: const Icon(Icons.star_rate_rounded), label: const Text('قيّم الخدمة')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

void _toast(BuildContext context, String m, {bool error = false}) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), backgroundColor: error ? const Color(0xFFE11D48) : null));

String _err(Object e) {
  final s = e.toString();
  if (s.contains('turned off') || s.contains('not offered')) return 'هذه الخدمة غير متاحة حالياً';
  if (s.contains('not an employee')) return 'حسابك غير مرتبط بملف موظف. تواصل مع قسم تقنية المعلومات';
  return s.replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '');
}

class TicketFormPage extends StatefulWidget {
  const TicketFormPage({super.key, required this.config, required this.backend});
  final StaffConfig config;
  final StaffBackend backend;
  @override
  State<TicketFormPage> createState() => _TicketFormPageState();
}

class _TicketFormPageState extends State<TicketFormPage> {
  String? _category;
  final _title = TextEditingController();
  final _desc = TextEditingController();
  (String, Uint8List)? _photo;
  String? _asset;
  List<Map<String, dynamic>> _devices = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.config.services.contains(StaffService.myDevices)) {
      widget.backend.myDevices().then((d) => mounted ? setState(() => _devices = d) : null, onError: (_) {});
    }
  }

  Future<void> _send() async {
    if (_category == null) return _toast(context, 'اختر نوع المشكلة', error: true);
    if (_desc.text.trim().length < 3) return _toast(context, 'اكتب وصفاً للمشكلة', error: true);
    setState(() => _busy = true);
    try {
      final n = await widget.backend.submitTicket(
        category: _category!,
        title: _title.text,
        description: _desc.text,
        photo: _photo?.$2,
        photoName: _photo?.$1,
        assetId: _asset,
      );
      if (!mounted) return;
      _toast(context, 'تم إرسال البلاغ رقم #$n. سيتواصل معك قسم تقنية المعلومات');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) _toast(context, _err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    return Scaffold(
      appBar: AppBar(title: Text(StaffService.tickets.label)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('نوع المشكلة', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final cat in c.categories)
                ChoiceChip(label: Text(cat.$2), selected: _category == cat.$1, onSelected: (_) => setState(() => _category = cat.$1)),
            ],
          ),
          if (_devices.isNotEmpty) ...[
            const SizedBox(height: 14),
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _asset,
              decoration: const InputDecoration(labelText: 'الجهاز (اختياري)'),
              items: [
                const DropdownMenuItem(value: null, child: Text('بدون تحديد')),
                for (final d in _devices)
                  DropdownMenuItem(
                    value: d['id'].toString(),
                    child: Text([d['category'], d['brand'], d['model']].where((x) => x != null).join(' ')),
                  ),
              ],
              onChanged: (v) => setState(() => _asset = v),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'عنوان مختصر (اختياري)'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _desc,
            maxLines: 5,
            decoration: const InputDecoration(labelText: 'صف المشكلة', alignLabelWithHint: true),
          ),
          if (c.allowPhoto) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final f = await pickBytes(const ['jpg', 'jpeg', 'png'], title: 'صورة المشكلة');
                if (f != null) setState(() => _photo = f);
              },
              icon: Icon(_photo == null ? Icons.add_a_photo_outlined : Icons.check_circle),
              label: Text(_photo == null ? 'إرفاق صورة (اختياري)' : _photo!.$1),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy ? null : _send,
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send_rounded),
            label: const Text('إرسال البلاغ'),
          ),
        ],
      ),
    );
  }
}

class RequestFormPage extends StatefulWidget {
  const RequestFormPage({super.key, required this.config, required this.backend});
  final StaffConfig config;
  final StaffBackend backend;
  @override
  State<RequestFormPage> createState() => _RequestFormPageState();
}

class _RequestFormPageState extends State<RequestFormPage> {
  String? _type;
  String? _system;
  final _title = TextEditingController();
  final _details = TextEditingController();
  int _qty = 1;
  bool _busy = false;

  Future<void> _send() async {
    if (_type == null) return _toast(context, 'اختر نوع الطلب', error: true);
    if (_type == 'system_account' && _system == null) return _toast(context, 'اختر النظام', error: true);
    final title = _title.text.trim().isNotEmpty ? _title.text.trim() : staffRequestTypes[_type]!.$1;
    setState(() => _busy = true);
    try {
      final n = await widget.backend.submitRequest(type: _type!, title: title, details: _details.text, system: _system, quantity: _qty);
      if (!mounted) return;
      _toast(context, 'تم إرسال الطلب $n. ستصلك حالته هنا');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) _toast(context, _err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    return Scaffold(
      appBar: AppBar(title: Text(StaffService.requests.label)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('ماذا تحتاج؟', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in c.requestTypes)
                if (staffRequestTypes[t] case final info?)
                  ChoiceChip(
                    avatar: Icon(info.$2, size: 18),
                    label: Text(info.$1),
                    selected: _type == t,
                    onSelected: (_) => setState(() => _type = t),
                  ),
            ],
          ),
          if (_type == 'system_account') ...[
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _system,
              decoration: const InputDecoration(labelText: 'النظام'),
              items: [for (final s in c.systems) DropdownMenuItem(value: s.$1, child: Text(s.$2))],
              onChanged: (v) => setState(() => _system = v),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'الطلب باختصار', hintText: 'مثال: شاحن لابتوب'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _details,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'التفاصيل والسبب (اختياري)', alignLabelWithHint: true),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('الكمية', style: TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: const Icon(Icons.remove_circle_outline)),
              Text('$_qty', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              IconButton(onPressed: _qty < 50 ? () => setState(() => _qty++) : null, icon: const Icon(Icons.add_circle_outline)),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send_rounded), label: const Text('إرسال الطلب')),
          const SizedBox(height: 8),
          Text(
            'بعض الطلبات تحتاج نموذجاً موقعاً من مديرك أو الموارد البشرية، وسيبلغك قسم تقنية المعلومات بذلك.',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class MyItemsPage extends StatefulWidget {
  const MyItemsPage({super.key, required this.config, required this.backend});
  final StaffConfig config;
  final StaffBackend backend;
  @override
  State<MyItemsPage> createState() => _MyItemsPageState();
}

class _MyItemsPageState extends State<MyItemsPage> {
  late Future<(List<StaffItem>, List<StaffItem>)> _f = widget.backend.myItems();

  Future<void> _rate(StaffItem t) async {
    var stars = 5;
    final comment = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('قيّم الخدمة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      onPressed: () => set(() => stars = i),
                      icon: Icon(i <= stars ? Icons.star_rounded : Icons.star_border_rounded, color: Colors.amber, size: 32),
                    ),
                ],
              ),
              TextField(
                controller: comment,
                decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إرسال')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await widget.backend.rate(t.id, stars, comment.text);
      setState(() => _f = widget.backend.myItems());
    } catch (e) {
      if (mounted) _toast(context, _err(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(StaffService.myItems.label),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'البلاغات'),
            Tab(text: 'الطلبات'),
          ],
        ),
      ),
      body: FutureBuilder(
        future: _f,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text(_err(snap.error!)));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          Widget list(List<StaffItem> items) => items.isEmpty
              ? const Center(child: Text('لا يوجد شيء بعد'))
              : RefreshIndicator(
                  onRefresh: () async => setState(() => _f = widget.backend.myItems()),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      for (final i in items)
                        _ItemTile(item: i, config: widget.config, onRate: widget.config.allowRating ? () => _rate(i) : null),
                    ],
                  ),
                );
          return TabBarView(children: [list(snap.data!.$1), list(snap.data!.$2)]);
        },
      ),
    ),
  );
}

class MyDevicesPage extends StatelessWidget {
  const MyDevicesPage({super.key, required this.config, required this.backend});
  final StaffConfig config;
  final StaffBackend backend;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(StaffService.myDevices.label)),
    body: FutureBuilder(
      future: backend.myDevices(),
      builder: (context, snap) {
        if (snap.hasError) return Center(child: Text(_err(snap.error!)));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        if (snap.data!.isEmpty) return const Center(child: Text('لا توجد أجهزة مسلمة لك'));
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final d in snap.data!)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.devices_other_rounded),
                    title: Text([d['brand'], d['model']].where((x) => x != null).join(' ')),
                    subtitle: Text([d['category'], d['tag']].where((x) => x != null).join(' • ')),
                    trailing: config.services.contains(StaffService.tickets)
                        ? TextButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => TicketFormPage(config: config, backend: backend),
                              ),
                            ),
                            child: const Text('أبلغ عن عطل'),
                          )
                        : null,
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class ContactPage extends StatelessWidget {
  const ContactPage({super.key, required this.config});
  final StaffConfig config;
  @override
  Widget build(BuildContext context) {
    final wa = config.whatsapp.replaceAll(RegExp(r'[^0-9]'), '');
    return Scaffold(
      appBar: AppBar(title: Text(StaffService.contact.label)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (config.phone.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.call),
                title: const Text('اتصال'),
                subtitle: Text(config.phone, textDirection: TextDirection.ltr, textAlign: TextAlign.end),
                onTap: () => launchUrl(Uri(scheme: 'tel', path: config.phone)),
              ),
            ),
          if (wa.isNotEmpty) ...[
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.chat),
                title: const Text('واتساب'),
                subtitle: Text(config.whatsapp, textDirection: TextDirection.ltr, textAlign: TextAlign.end),
                onTap: () => launchUrl(Uri.parse('https://wa.me/$wa'), mode: LaunchMode.externalApplication),
              ),
            ),
          ],
          if (config.email.isNotEmpty) ...[
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.mail_outline),
                title: const Text('البريد'),
                subtitle: Text(config.email),
                onTap: () => launchUrl(Uri(scheme: 'mailto', path: config.email)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Sign-in screen of the staff app: company e-mail, then the code it receives.
class StaffSignIn extends StatefulWidget {
  const StaffSignIn({super.key, required this.config, this.logo, required this.sendCode, required this.verify});
  final StaffConfig config;
  final Uint8List? logo;
  final Future<void> Function(String email) sendCode;
  final Future<void> Function(String email, String code) verify;
  @override
  State<StaffSignIn> createState() => _StaffSignInState();
}

class _StaffSignInState extends State<StaffSignIn> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _sent = false;
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    try {
      if (!_sent) {
        if (!_email.text.contains('@')) throw StateError('اكتب بريدك الإلكتروني في الشركة');
        await widget.sendCode(_email.text.trim().toLowerCase());
        setState(() => _sent = true);
      } else {
        await widget.verify(_email.text.trim().toLowerCase(), _code.text.trim());
      }
    } catch (e) {
      if (mounted) {
        final s = e.toString();
        _toast(
          context,
          s.contains('Signups not allowed') || s.contains('not found')
              ? 'هذا البريد غير مسجل. اطلب من قسم تقنية المعلومات دعوتك'
              : (s.contains('expired') || s.contains('invalid') ? 'الرمز غير صحيح أو انتهت صلاحيته' : _err(e)),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    return Scaffold(
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          _Header(
            config: c,
            child: Column(
              children: [
                const SizedBox(height: 20),
                StaffLogo(config: c, logo: widget.logo, size: 84),
                const SizedBox(height: 14),
                Text(
                  c.appName,
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
                ),
                if (c.company.isNotEmpty)
                  Text(
                    c.company,
                    style: TextStyle(color: c.accent, fontWeight: FontWeight.w700),
                  ),
                if (c.tagline.isNotEmpty) Text(c.tagline, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                const SizedBox(height: 20),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _sent ? 'أرسلنا رمز الدخول إلى بريدك' : 'سجّل الدخول ببريدك في الشركة',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _email,
                  enabled: !_sent,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(labelText: 'البريد الإلكتروني', prefixIcon: Icon(Icons.alternate_email)),
                ),
                if (_sent) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _code,
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(labelText: 'رمز الدخول', prefixIcon: Icon(Icons.pin_outlined)),
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton(onPressed: _busy ? null : _go, child: Text(_sent ? 'دخول' : 'إرسال رمز الدخول')),
                if (_sent) TextButton(onPressed: () => setState(() => _sent = false), child: const Text('تغيير البريد')),
                const SizedBox(height: 24),
                DeveloperMark(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// An in-memory backend for the manager's preview and for tests.
class PreviewStaffBackend implements StaffBackend {
  PreviewStaffBackend({this.name = 'موظف تجريبي'});
  final String name;
  final _tickets = <StaffItem>[
    StaffItem({
      'id': 't1',
      'number': 1042,
      'title': 'الطابعة لا تطبع',
      'status': 'resolved',
      'created_at': DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
      'resolution_notes': 'تم تغيير الحبر',
    }, ticket: true),
  ];
  final _requests = <StaffItem>[
    StaffItem({
      'id': 'r1',
      'number': 'REQ-2026-00031',
      'title': 'شاحن لابتوب',
      'status': 'approved',
      'created_at': DateTime.now().subtract(const Duration(hours: 5)).toIso8601String(),
    }, ticket: false),
  ];
  var _n = 1043;

  @override
  Future<Map<String, dynamic>?> me() async => {'name': name};
  @override
  Future<String> submitTicket({
    required String category,
    String? title,
    required String description,
    Uint8List? photo,
    String? photoName,
    String? assetId,
  }) async {
    final n = _n++;
    _tickets.insert(
      0,
      StaffItem({
        'id': 't$n',
        'number': n,
        'title': (title ?? '').trim().isEmpty ? description : title,
        'status': 'pending',
        'created_at': DateTime.now().toIso8601String(),
      }, ticket: true),
    );
    return '$n';
  }

  @override
  Future<String> submitRequest({required String type, required String title, String? details, String? system, int quantity = 1}) async {
    final n = 'REQ-${DateTime.now().year}-${(_requests.length + 32).toString().padLeft(5, '0')}';
    _requests.insert(
      0,
      StaffItem({
        'id': n,
        'number': n,
        'title': title,
        'status': 'submitted',
        'created_at': DateTime.now().toIso8601String(),
      }, ticket: false),
    );
    return n;
  }

  @override
  Future<(List<StaffItem>, List<StaffItem>)> myItems() async => (List.of(_tickets), List.of(_requests));
  @override
  Future<List<Map<String, dynamic>>> myDevices() async => [
    {'id': 'd1', 'category': 'لابتوب', 'brand': 'Lenovo', 'model': 'ThinkPad E14', 'tag': 'LAP-0012'},
    {'id': 'd2', 'category': 'هاتف', 'brand': 'Samsung', 'model': 'A54', 'tag': 'PHN-0007'},
  ];
  @override
  Future<void> rate(String ticketId, int stars, String comment) async {
    final i = _tickets.indexWhere((t) => t.id == ticketId);
    if (i >= 0) _tickets[i] = StaffItem({..._tickets[i].j, 'rating': stars}, ticket: true);
  }

  @override
  Future<void> signOut() async {}
}
