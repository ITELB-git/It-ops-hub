import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di.dart';
import '../../core/io/stored_files.dart';
import '../../core/security/app_user.dart';
import '../../core/security/rbac.dart';
import '../../core/storage/repository.dart';
import '../employees/domain.dart';
import 'card_pdf.dart';
import 'domain.dart';

final cardTemplatesRepo = Provider((ref) => Repository<CardTemplate>(ref.watch(storeProvider), 'card_templates', CardTemplate.fromJson));
final employeeCardsRepo = Provider((ref) => Repository<EmployeeCard>(ref.watch(storeProvider), 'employee_cards', EmployeeCard.fromJson));
final cardTemplatesProvider = StreamProvider((ref) => ref.watch(cardTemplatesRepo).watch());
final employeeCardsProvider = StreamProvider((ref) => ref.watch(employeeCardsRepo).watch());

/// Templates, issuing, printing and the life of each card.
class CardActions {
  CardActions(this.ref);
  final Ref ref;

  Future<AppUser> _need(String code, String what) async {
    final u = ref.read(sessionProvider);
    if (u == null || !u.canCode(code)) {
      await ref.read(auditServiceProvider).log(u, 'محاولة مرفوضة', what);
      throw AccessDenied('لا تملك صلاحية $what');
    }
    return u;
  }

  Future<void> _log(String action, String details) => ref.read(auditServiceProvider).log(ref.read(sessionProvider), action, details);

  List<CardTemplate> templates() =>
      ref.read(cardTemplatesRepo).list().where((t) => t.active).toList()
        ..sort((a, b) => (b.isDefault ? 1 : 0).compareTo(a.isDefault ? 1 : 0));

  CardTemplate? defaultTemplate() => templates().firstOrNull;

  Future<CardTemplate> saveTemplate(CardTemplate t, {Uint8List? logo, String logoName = 'logo.png'}) async {
    await _need('settings.manage', 'إدارة قوالب البطاقات');
    if (t.name.trim().isEmpty) throw StateError('اكتب اسم القالب');
    if (!t.fields.contains(CardField.name)) throw StateError('يجب أن يظهر اسم الموظف على البطاقة');
    if (logo != null) {
      if (logo.length > 2 * 1024 * 1024) throw StateError('الشعار أكبر من 2 ميجابايت');
      final mime = StoredFiles.mimeOf(logoName);
      if (mime == 'application/pdf') throw StateError('الشعار صورة PNG أو JPG');
      final key = 'cards/templates/${t.id}/logo-${DateTime.now().millisecondsSinceEpoch}.${StoredFiles.extOf(mime)}';
      await ref.read(storedFilesProvider).put(key, logo, mime);
      t = t.copyWith(logoKey: key);
    }
    final repo = ref.read(cardTemplatesRepo);
    if (t.isDefault) {
      for (final o in repo.list().where((x) => x.id != t.id && x.isDefault)) {
        repo.save(o.copyWith(isDefault: false));
      }
    }
    final isNew = repo.byId(t.id) == null;
    repo.save(t);
    await _log(isNew ? 'إضافة قالب بطاقة' : 'تعديل قالب بطاقة', t.name);
    return t;
  }

  Future<void> deleteTemplate(CardTemplate t) async {
    await _need('settings.manage', 'إدارة قوالب البطاقات');
    final used = ref.read(employeeCardsRepo).list().any((c) => c.templateId == t.id);
    final repo = ref.read(cardTemplatesRepo);
    // A template already printed on cards is kept (hidden) so they can be reprinted.
    used ? repo.save(t.copyWith(active: false, isDefault: false)) : repo.delete(t.id);
    await _log('حذف قالب بطاقة', t.name);
  }

  /// The employee's active card of [templateId], if any.
  EmployeeCard? activeCard(String employeeId, String? templateId) => ref
      .read(employeeCardsRepo)
      .list()
      .where((c) => c.employeeId == employeeId && c.templateId == templateId && c.status == CardStatus.active)
      .firstOrNull;

  /// The latest photo used on one of the employee's cards.
  String? lastPhotoKey(String employeeId) {
    final cards = ref.read(employeeCardsRepo).list().where((c) => c.employeeId == employeeId && c.photoKey != null).toList()
      ..sort((a, b) => b.issuedAt.compareTo(a.issuedAt));
    return cards.firstOrNull?.photoKey;
  }

  /// Issues a card. The employee's active card of the same template is
  /// replaced. Without a new photo the last one is used again.
  Future<EmployeeCard> issue(
    Employee e,
    CardTemplate t, {
    CardReason reason = CardReason.newCard,
    Uint8List? photo,
    String photoName = 'photo.jpg',
    String notes = '',
  }) async {
    final u = await _need('employees.write', 'إصدار البطاقات');
    if (e.status == EmploymentStatus.resigned) throw StateError('لا تصدر بطاقة لموظف منتهية خدمته');
    final id = newId();
    String? photoKey;
    if (photo != null) {
      if (photo.length > 5 * 1024 * 1024) throw StateError('الصورة أكبر من 5 ميجابايت');
      final mime = StoredFiles.mimeOf(photoName);
      if (mime == 'application/pdf') throw StateError('الصورة PNG أو JPG');
      photoKey = 'cards/$id/photo.${StoredFiles.extOf(mime)}';
      await ref.read(storedFilesProvider).put(photoKey, photo, mime);
    } else {
      photoKey = lastPhotoKey(e.id);
    }
    if (t.shows(CardField.photo) && photoKey == null) throw StateError('أضف صورة الموظف: القالب يطبع الصورة');
    final now = DateTime.now();
    final c = ref.read(supabaseProvider);
    final number = c != null ? '${await c.rpc('next_card_number')}' : _nextLocalNumber();
    final card = EmployeeCard(
      id: id,
      number: number,
      employeeId: e.id,
      templateId: t.id,
      reason: reason,
      photoKey: photoKey,
      issuedAt: now,
      expiresAt: DateTime(now.year, now.month + t.validityMonths, now.day),
      notes: notes.trim(),
      issuedBy: u.id,
    );
    final repo = ref.read(employeeCardsRepo);
    final old = activeCard(e.id, t.id);
    repo.save(card);
    if (old != null) {
      repo.save(old.copyWith(status: CardStatus.replaced, statusReason: reason.label, replacedBy: card.id));
    }
    await _log('إصدار بطاقة', '$number — ${e.name} — ${t.name} — ${reason.label}');
    return card;
  }

  /// Revoked, lost or returned. A card never becomes active again.
  Future<void> setStatus(EmployeeCard card, CardStatus status, {String reason = ''}) async {
    await _need('employees.write', 'تعديل حالة البطاقات');
    if (card.status != CardStatus.active) throw StateError('البطاقة ${card.status.label} ولا يمكن تغيير حالتها');
    if (status == CardStatus.active) throw StateError('أصدر بطاقة جديدة بدلاً من إعادة تفعيلها');
    if ((status == CardStatus.revoked || status == CardStatus.lost) && reason.trim().isEmpty) throw StateError('اكتب السبب');
    ref.read(employeeCardsRepo).save(card.copyWith(status: status, statusReason: reason.trim()));
    await _log('${status.label}: بطاقة', '${card.number ?? ''} — ${reason.trim()}');
  }

  /// The print file of [cards] (front and back of each), counted as printed.
  Future<Uint8List> print(List<EmployeeCard> cards, {CardSheet sheet = CardSheet.card}) async {
    await _need('employees.read', 'طباعة البطاقات');
    final printable = cards.where((c) => c.status == CardStatus.active).toList();
    if (printable.isEmpty) throw StateError('لا توجد بطاقة سارية للطباعة');
    final data = [for (final c in printable) await renderData(c)];
    final bytes = await buildCardsPdf(data, sheet: sheet);
    final repo = ref.read(employeeCardsRepo);
    for (final c in printable) {
      final cur = repo.byId(c.id) ?? c;
      repo.save(cur.copyWith(printedCount: cur.printedCount + 1, lastPrintedAt: DateTime.now()));
    }
    await _log('طباعة بطاقات', printable.map((c) => c.number ?? '').join('، '));
    return bytes;
  }

  /// Everything needed to draw [card].
  Future<CardRender> renderData(EmployeeCard card, {CardTemplate? template, Employee? employee}) async {
    final row = card.templateId == null ? null : ref.read(storeProvider).get('card_templates', card.templateId!);
    final tpl = template ?? (row == null ? CardTemplate(id: '', name: 'بطاقة موظف') : CardTemplate.fromJson(row));
    final e = employee ?? ref.read(employeesRepo).byId(card.employeeId);
    if (e == null) throw StateError('الموظف غير موجود');
    final files = ref.read(storedFilesProvider);
    return CardRender(
      template: tpl,
      employee: e,
      card: card,
      photo: card.photoKey == null ? null : await files.get(card.photoKey!),
      logo: tpl.logoKey == null ? null : await files.get(tpl.logoKey!),
    );
  }

  String _nextLocalNumber() {
    final head = 'CARD-${DateTime.now().year}-';
    var max = 0;
    for (final c in ref.read(storeProvider).all('employee_cards')) {
      final n = '${c['card_number'] ?? ''}';
      if (n.startsWith(head)) max = [max, int.tryParse(n.substring(head.length)) ?? 0].reduce((a, b) => a > b ? a : b);
    }
    return '$head${(max + 1).toString().padLeft(5, '0')}';
  }
}

final cardActionsProvider = Provider((ref) => CardActions(ref));
