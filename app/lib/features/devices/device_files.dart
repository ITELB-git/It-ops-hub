import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' as intl;

import '../../core/di.dart';
import '../../core/io/files.dart';
import '../../core/io/stored_files.dart';
import '../../core/security/app_user.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/json.dart';
import '../../core/widgets/common.dart';
import 'domain.dart';
import '../../core/i18n/text.dart';

/// What a device file is.
enum DeviceFileKind {
  backup('backup', 'نسخة احتياطية', Icons.settings_backup_restore_rounded),
  config('config', 'ملف / نص إعدادات', Icons.tune_rounded),
  firmware('firmware', 'نظام / Firmware', Icons.system_update_alt_rounded),
  document('document', 'مستند أو مخطط', Icons.description_outlined),
  other('other', 'أخرى', Icons.attach_file_rounded);

  const DeviceFileKind(this.db, this.label, this.icon);
  final String db;
  final String label;
  final IconData icon;
  static DeviceFileKind parse(String? v) => values.firstWhere((x) => x.db == v, orElse: () => other);
}

/// A backup, configuration or other file kept with a device (server `asset_files`).
class DeviceFile implements Entity {
  DeviceFile({
    required this.id,
    required this.assetId,
    this.kind = DeviceFileKind.backup,
    required this.title,
    this.fileKey,
    this.fileName,
    this.mime,
    this.size,
    this.sha256,
    this.text,
    this.sensitive = true,
    this.notes = '',
    this.createdBy,
    required this.createdAt,
  });

  @override
  final String id;
  final String assetId;
  final DeviceFileKind kind;
  final String title;
  final String? fileKey;
  final String? fileName;
  final String? mime;
  final int? size;
  final String? sha256;

  /// Text pasted straight from the device (show running-config, export...).
  final String? text;

  /// Seen only by the IT manager, the uploader and the device's registrant.
  final bool sensitive;
  final String notes;
  final String? createdBy;
  final DateTime createdAt;

  bool get isText => text != null || (mime ?? '').startsWith('text/') || _textExt.contains(_ext(fileName));
  static const _textExt = {'txt', 'cfg', 'conf', 'rsc', 'log', 'json', 'xml', 'ini', 'yaml', 'yml', 'csv', 'sh', 'ps1', 'bat', 'md'};
  static String _ext(String? n) => n == null || !n.contains('.') ? '' : n.split('.').last.toLowerCase();

  factory DeviceFile.fromJson(Map<String, dynamic> j) => DeviceFile(
    id: s(j, 'id'),
    assetId: s(j, 'asset_id'),
    kind: DeviceFileKind.parse(sn(j, 'kind')),
    title: s(j, 'title'),
    fileKey: sn(j, 'file_key'),
    fileName: sn(j, 'file_name'),
    mime: sn(j, 'mime'),
    size: (j['size_bytes'] as num?)?.toInt(),
    sha256: sn(j, 'sha256'),
    text: sn(j, 'text_content'),
    sensitive: j['sensitive'] != false,
    notes: s(j, 'notes'),
    createdBy: sn(j, 'created_by_it_id'),
    createdAt: dt(j, 'created_at') ?? DateTime.now(),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'asset_id': assetId,
    'kind': kind.db,
    'title': title,
    'file_key': fileKey,
    'file_name': fileName,
    'mime': mime,
    'size_bytes': size,
    'sha256': sha256,
    'text_content': text,
    'sensitive': sensitive,
    'notes': notes.isEmpty ? null : notes,
    'created_by_it_id': createdBy,
    'created_at': createdAt.toUtc().toIso8601String(),
  };

  DeviceFile copyWith({String? title, bool? sensitive, String? notes}) => DeviceFile(
    id: id,
    assetId: assetId,
    kind: kind,
    title: title ?? this.title,
    fileKey: fileKey,
    fileName: fileName,
    mime: mime,
    size: size,
    sha256: sha256,
    text: text,
    sensitive: sensitive ?? this.sensitive,
    notes: notes ?? this.notes,
    createdBy: createdBy,
    createdAt: createdAt,
  );
}

final deviceFilesRepo = Provider((ref) => Repository<DeviceFile>(ref.watch(storeProvider), 'asset_files', DeviceFile.fromJson));
final deviceFilesProvider = StreamProvider((ref) => ref.watch(deviceFilesRepo).watch());

/// Who may open a device file: everyone with assets.read for a non-sensitive
/// one; for a sensitive one the IT manager, its uploader and the device's
/// registrant (as for device credentials; the server applies the same rule).
bool canOpenDeviceFile(AppUser? u, Device d, DeviceFile f) =>
    u != null &&
    u.canCode('assets.read') &&
    (!f.sensitive || u.can(Permission.revealSecrets) || f.createdBy == u.id || (d.registeredBy != null && d.registeredBy == u.id));

class DeviceFileActions {
  DeviceFileActions(this.ref);
  final Ref ref;

  static const maxBytes = 50 * 1024 * 1024;

  Future<AppUser> _need(String code, String what) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode(code)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
      throw AccessDenied('لا تملك صلاحية $what');
    }
    return u;
  }

  /// Keeps an uploaded file (backup, exported configuration, firmware...) with [d].
  Future<DeviceFile> upload(
    Device d, {
    required String fileName,
    required Uint8List bytes,
    DeviceFileKind kind = DeviceFileKind.backup,
    String title = '',
    bool sensitive = true,
    String notes = '',
  }) async {
    final u = await _need('assets.write', 'رفع ملفات الأجهزة');
    if (bytes.isEmpty) throw StateError('الملف فارغ');
    if (bytes.length > maxBytes) throw StateError('حجم الملف أكبر من 50 ميجابايت');
    final id = newId();
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]+', unicode: true), '_');
    final key = 'device-files/${d.id}/$id/$safe';
    final mime = _mimeOf(fileName);
    await ref.read(storedFilesProvider).put(key, bytes, mime);
    final f = DeviceFile(
      id: id,
      assetId: d.id,
      kind: kind,
      title: title.trim().isEmpty ? fileName : title.trim(),
      fileKey: key,
      fileName: fileName,
      mime: mime,
      size: bytes.length,
      sha256: crypto.sha256.convert(bytes).toString(),
      sensitive: sensitive,
      notes: notes.trim(),
      createdBy: u.id,
      createdAt: DateTime.now(),
    );
    ref.read(deviceFilesRepo).save(f);
    await ref.read(auditServiceProvider).log(u, 'رفع ملف جهاز', '${kind.label}: ${f.title} — ${d.code}');
    return f;
  }

  /// Keeps configuration text pasted from the device's console or page.
  Future<DeviceFile> addText(
    Device d, {
    required String text,
    DeviceFileKind kind = DeviceFileKind.config,
    String title = '',
    bool sensitive = true,
    String notes = '',
  }) async {
    final u = await _need('assets.write', 'حفظ إعدادات الأجهزة');
    if (text.trim().isEmpty) throw StateError('الصق نص الإعدادات');
    if (text.length > 1024 * 1024) throw StateError('النص أطول من 1 ميجابايت: ارفعه كملف');
    final f = DeviceFile(
      id: newId(),
      assetId: d.id,
      kind: kind,
      title: title.trim().isEmpty ? '${kind.label} ${intl.DateFormat('yyyy/MM/dd').format(DateTime.now())}' : title.trim(),
      text: text,
      sha256: crypto.sha256.convert(utf8.encode(text)).toString(),
      size: utf8.encode(text).length,
      sensitive: sensitive,
      notes: notes.trim(),
      createdBy: u.id,
      createdAt: DateTime.now(),
    );
    ref.read(deviceFilesRepo).save(f);
    await ref.read(auditServiceProvider).log(u, 'حفظ إعدادات جهاز', '${f.title} — ${d.code}');
    return f;
  }

  /// The content of [f] (refused, and logged, for those who may not see it).
  Future<Uint8List> open(Device d, DeviceFile f) async {
    final u = ref.read(sessionProvider);
    if (!canOpenDeviceFile(u, d, f)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', 'فتح ملف حساس لجهاز ${d.code}');
      throw AccessDenied('هذا الملف حساس: يفتحه مدير تقنية المعلومات ومن رفعه ومن سجّل الجهاز فقط');
    }
    final bytes = f.text != null ? Uint8List.fromList(utf8.encode(f.text!)) : await ref.read(storedFilesProvider).get(f.fileKey!);
    if (bytes == null) throw StateError('تعذر تحميل الملف');
    if (f.sha256 != null && crypto.sha256.convert(bytes).toString() != f.sha256) {
      throw StateError('تغيّر محتوى الملف منذ رفعه (البصمة غير مطابقة)');
    }
    if (f.sensitive) await ref.read(auditServiceProvider).log(u, 'فتح ملف جهاز', '${f.title} — ${d.code}');
    return bytes;
  }

  Future<void> setSensitive(Device d, DeviceFile f, bool sensitive) async {
    final u = await _need('assets.write', 'تعديل ملفات الأجهزة');
    if (!sensitive && f.sensitive && !(u.can(Permission.revealSecrets) || f.createdBy == u.id)) {
      throw AccessDenied('يجعله متاحاً للجميع مدير تقنية المعلومات أو من رفعه فقط');
    }
    ref.read(deviceFilesRepo).save(f.copyWith(sensitive: sensitive));
    await ref.read(auditServiceProvider).log(u, sensitive ? 'إخفاء ملف جهاز' : 'إتاحة ملف جهاز للجميع', '${f.title} — ${d.code}');
  }

  Future<void> delete(Device d, DeviceFile f) async {
    final u = await _need('assets.delete', 'حذف ملفات الأجهزة');
    ref.read(deviceFilesRepo).delete(f.id);
    await ref.read(auditServiceProvider).log(u, 'حذف ملف جهاز', '${f.title} — ${d.code}');
  }

  static String _mimeOf(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.pdf')) return 'application/pdf';
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
    if (n.endsWith('.zip')) return 'application/zip';
    if (n.endsWith('.json')) return 'application/json';
    if (n.endsWith('.xml')) return 'application/xml';
    if (DeviceFile._textExt.contains(DeviceFile._ext(n))) return 'text/plain';
    return 'application/octet-stream';
  }
}

final deviceFileActionsProvider = Provider((ref) => DeviceFileActions(ref));

/// Lines removed from [before] and added in [after] (a simple line diff).
({List<String> removed, List<String> added}) diffLines(String before, String after) {
  List<String> lines(String s) => const LineSplitter().convert(s).map((l) => l.trimRight()).where((l) => l.isNotEmpty).toList();
  final a = lines(before), b = lines(after);
  final inA = <String, int>{}, inB = <String, int>{};
  for (final l in a) {
    inA[l] = (inA[l] ?? 0) + 1;
  }
  for (final l in b) {
    inB[l] = (inB[l] ?? 0) + 1;
  }
  final removed = <String>[], added = <String>[];
  final seenA = <String, int>{}, seenB = <String, int>{};
  for (final l in a) {
    seenA[l] = (seenA[l] ?? 0) + 1;
    if (seenA[l]! > (inB[l] ?? 0)) removed.add(l);
  }
  for (final l in b) {
    seenB[l] = (seenB[l] ?? 0) + 1;
    if (seenB[l]! > (inA[l] ?? 0)) added.add(l);
  }
  return (removed: removed, added: added);
}

String _size(int? b) => b == null
    ? ''
    : b < 1024
    ? '$b B'
    : b < 1024 * 1024
    ? '${(b / 1024).toStringAsFixed(1)} KB'
    : '${(b / 1024 / 1024).toStringAsFixed(1)} MB';

/// The device's backups and configuration files (inside the device details).
class DeviceFilesSection extends ConsumerWidget {
  const DeviceFilesSection({super.key, required this.device, required this.team});
  final Device device;
  final Map<String, String> team;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(sessionProvider);
    final files = [...(ref.watch(deviceFilesProvider).value ?? const <DeviceFile>[]).where((f) => f.assetId == device.id)]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final canWrite = me?.canCode('assets.write') ?? false;
    final fmt = intl.DateFormat('yyyy/MM/dd HH:mm');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (files.isEmpty)
          const Text('لا توجد نسخ احتياطية أو ملفات إعداد بعد', style: TextStyle(color: AppColors.muted))
        else
          for (final f in files)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Icon(f.kind.icon, color: AppColors.sky, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(f.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                        Text(
                          [
                            f.kind.label,
                            fmt.format(f.createdAt.toLocal()),
                            if (team[f.createdBy] != null) 'رفعه ${team[f.createdBy]}',
                            if (f.text != null) 'نص' else _size(f.size),
                          ].where((x) => x.isNotEmpty).join(' • '),
                          style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                        ),
                        if (f.notes.isNotEmpty) Text(f.notes, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                  if (f.sensitive)
                    Tooltip(
                      message: tr('حساس: للمدير ومن رفعه ومن سجّل الجهاز'),
                      child: Icon(Icons.lock_outline, size: 18, color: AppColors.amber),
                    ),
                  if (canOpenDeviceFile(me, device, f)) ...[
                    IconButton(
                      tooltip: tr(f.isText ? 'عرض' : 'تنزيل'),
                      icon: Icon(f.isText ? Icons.visibility_outlined : Icons.download_rounded, size: 20),
                      onPressed: () => f.isText ? _view(context, ref, f, files) : _download(context, ref, f),
                    ),
                    PopupMenuButton<String>(
                      tooltip: tr('المزيد'),
                      onSelected: (v) async {
                        final a = ref.read(deviceFileActionsProvider);
                        switch (v) {
                          case 'download':
                            await _download(context, ref, f);
                          case 'public':
                            await runAction(context, () => a.setSensitive(device, f, !f.sensitive));
                          case 'delete':
                            await runAction(context, () => a.delete(device, f), success: 'حُذف الملف');
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'download', child: Text('تنزيل')),
                        if (canWrite) PopupMenuItem(value: 'public', child: Text(f.sensitive ? 'إتاحته لكل فريق IT' : 'جعله حساساً')),
                        if (me?.canCode('assets.delete') ?? false)
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('حذف', style: TextStyle(color: AppColors.rose)),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
        if (canWrite) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => showAdaptiveForm<void>(
                  context,
                  title: 'رفع ملف — ${device.code}',
                  builder: (_) => _AddFile(device: device, paste: false),
                ),
                icon: const Icon(Icons.upload_file, size: 18),
                label: const Text('رفع باك أب / ملف'),
              ),
              OutlinedButton.icon(
                onPressed: () => showAdaptiveForm<void>(
                  context,
                  title: 'لصق نص الإعدادات — ${device.code}',
                  builder: (_) => _AddFile(device: device, paste: true),
                ),
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('لصق نص الإعدادات'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _download(BuildContext context, WidgetRef ref, DeviceFile f) async {
    final bytes = await runAction(context, () => ref.read(deviceFileActionsProvider).open(device, f));
    if (bytes == null) return;
    final name = f.fileName ?? '${f.title.replaceAll(RegExp(r'[^\w\-]+', unicode: true), '_')}.txt';
    await saveBytes(name, bytes, mime: f.mime ?? 'text/plain');
  }

  Future<void> _view(BuildContext context, WidgetRef ref, DeviceFile f, List<DeviceFile> all) async {
    final bytes = await runAction(context, () => ref.read(deviceFileActionsProvider).open(device, f));
    if (bytes == null || !context.mounted) return;
    final text = utf8.decode(bytes, allowMalformed: true);
    final me = ref.read(sessionProvider);
    final older = all
        .where((x) => x.id != f.id && x.isText && x.createdAt.isBefore(f.createdAt) && canOpenDeviceFile(me, device, x))
        .toList();
    await showAdaptiveForm<void>(
      context,
      title: f.title,
      builder: (_) => _TextView(device: device, file: f, text: text, older: older),
    );
  }
}

class _TextView extends ConsumerStatefulWidget {
  const _TextView({required this.device, required this.file, required this.text, required this.older});
  final Device device;
  final DeviceFile file;
  final String text;
  final List<DeviceFile> older;
  @override
  ConsumerState<_TextView> createState() => _TextViewState();
}

class _TextViewState extends ConsumerState<_TextView> {
  ({List<String> removed, List<String> added})? _diff;
  String? _against;

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: widget.text));
                showToast(context, 'تم النسخ');
              },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('نسخ'),
            ),
            if (widget.older.isNotEmpty)
              PopupMenuButton<DeviceFile>(
                tooltip: tr('مقارنة'),
                onSelected: (o) async {
                  final bytes = await runAction(context, () => ref.read(deviceFileActionsProvider).open(widget.device, o));
                  if (bytes == null) return;
                  setState(() {
                    _against = o.title;
                    _diff = diffLines(utf8.decode(bytes, allowMalformed: true), widget.text);
                  });
                },
                itemBuilder: (_) => [
                  for (final o in widget.older)
                    PopupMenuItem(value: o, child: Text('${o.title} — ${intl.DateFormat('yyyy/MM/dd').format(o.createdAt.toLocal())}')),
                ],
                child: const Chip(avatar: Icon(Icons.compare_arrows, size: 18), label: Text('مقارنة بنسخة سابقة')),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_diff != null) ...[
          Text('التغييرات مقارنة بـ "$_against":', style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          if (_diff!.removed.isEmpty && _diff!.added.isEmpty) const Text('لا توجد فروقات', style: TextStyle(color: AppColors.emerald)),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final l in _diff!.removed) Text('- $l', style: mono.copyWith(color: AppColors.rose)),
                for (final l in _diff!.added) Text('+ $l', style: mono.copyWith(color: AppColors.emerald)),
              ],
            ),
          ),
          const Divider(height: 20),
        ],
        Container(
          constraints: const BoxConstraints(maxHeight: 420),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(10)),
          child: SingleChildScrollView(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(widget.text, style: mono.copyWith(color: const Color(0xFFE2E8F0))),
            ),
          ),
        ),
      ],
    );
  }
}

class _AddFile extends ConsumerStatefulWidget {
  const _AddFile({required this.device, required this.paste});
  final Device device;
  final bool paste;
  @override
  ConsumerState<_AddFile> createState() => _AddFileState();
}

class _AddFileState extends ConsumerState<_AddFile> {
  late DeviceFileKind _kind = widget.paste ? DeviceFileKind.config : DeviceFileKind.backup;
  final _title = TextEditingController();
  final _text = TextEditingController();
  final _notes = TextEditingController();
  bool _sensitive = true;
  (String, Uint8List)? _file;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Select<DeviceFileKind>(
        label: 'النوع',
        width: null,
        value: _kind,
        items: {for (final k in DeviceFileKind.values) k: k.label},
        onChanged: (v) => setState(() => _kind = v),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _title,
        decoration: InputDecoration(labelText: tr('العنوان (اختياري)'), hintText: tr('مثال: باك أب قبل تحديث النظام')),
      ),
      const SizedBox(height: 10),
      if (widget.paste)
        TextField(
          controller: _text,
          maxLines: 12,
          minLines: 6,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
          decoration: InputDecoration(labelText: tr('نص الإعدادات'), hintText: tr('الصق هنا ناتج show running-config أو export أو غيره')),
        )
      else
        OutlinedButton.icon(
          onPressed: () async {
            final f = await pickBytes(const [], title: 'اختر ملف النسخة أو الإعدادات');
            if (f != null) setState(() => _file = f);
          },
          icon: const Icon(Icons.attach_file),
          label: Text(_file == null ? 'اختيار الملف' : '${_file!.$1} (${_size(_file!.$2.length)})'),
        ),
      const SizedBox(height: 10),
      TextField(
        controller: _notes,
        decoration: InputDecoration(labelText: tr('ملاحظات (اختياري)')),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _sensitive,
        onChanged: (v) => setState(() => _sensitive = v),
        title: const Text('حساس (قد يحتوي كلمات مرور)'),
        subtitle: const Text('يفتحه مدير تقنية المعلومات ومن رفعه ومن سجّل الجهاز فقط', style: TextStyle(fontSize: 12)),
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        icon: const Icon(Icons.save_outlined),
        label: const Text('حفظ مع الجهاز'),
        onPressed: () async {
          final a = ref.read(deviceFileActionsProvider);
          final ok = await runAction(context, () async {
            if (widget.paste) {
              await a.addText(widget.device, text: _text.text, kind: _kind, title: _title.text, sensitive: _sensitive, notes: _notes.text);
            } else {
              if (_file == null) throw StateError('اختر الملف');
              await a.upload(
                widget.device,
                fileName: _file!.$1,
                bytes: _file!.$2,
                kind: _kind,
                title: _title.text,
                sensitive: _sensitive,
                notes: _notes.text,
              );
            }
            return true;
          }, success: 'حُفظ مع الجهاز');
          if (ok == true && context.mounted) Navigator.pop(context);
        },
      ),
    ],
  );
}
