import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:it_ops_hub/core/di.dart';
import 'package:it_ops_hub/core/security/auth_service.dart';
import 'package:it_ops_hub/core/security/rbac.dart';
import 'package:it_ops_hub/core/storage/local_store_native.dart';
import 'package:it_ops_hub/core/storage/repository.dart';
import 'package:it_ops_hub/features/cards/application.dart';
import 'package:it_ops_hub/features/cards/card_pdf.dart';
import 'package:it_ops_hub/features/cards/domain.dart';

import 'fixtures/sample_data.dart';

const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  test('cards: template, issue, replace, print, revoke', () async {
    final store = SqliteLocalStore.memory();
    loadSampleData(store);
    final auth = LocalAuthService(store);
    await auth.createUser(name: 'm', role: AppRole.itManager, pin: '1234');
    await auth.createUser(name: 'h', role: AppRole.helpDesk, pin: '1234');
    final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
    Future<void> as(String n) =>
        c.read(sessionProvider.notifier).signIn(auth.users.firstWhere((u) => u['name'] == n)['id'] as String, '1234');
    final a = c.read(cardActionsProvider);
    final e = c.read(employeesRepo).list().firstWhere((x) => (x.code ?? '').isNotEmpty);
    final photo = base64Decode(_png1x1);

    await as('h');
    await expectLater(a.saveTemplate(CardTemplate(id: newId(), name: 'x')), throwsA(isA<AccessDenied>()));

    await as('m');
    final t = await a.saveTemplate(
      CardTemplate(id: newId(), name: 'بطاقة موظف', title: 'بطاقة هوية وظيفية', isDefault: true, validityMonths: 12),
    );
    expect(a.defaultTemplate()!.id, t.id);
    await expectLater(a.issue(e, t), throwsStateError); // the template prints a photo
    final first = await a.issue(e, t, photo: photo, photoName: 'p.png');
    expect(first.number, 'CARD-${DateTime.now().year}-00001');
    expect(first.expiresAt!.isAfter(DateTime.now().add(const Duration(days: 360))), isTrue);
    expect(first.isValid, isTrue);

    // Lost: a new one replaces it, reusing the photo.
    final second = await a.issue(e, t, reason: CardReason.lost);
    expect(second.number, 'CARD-${DateTime.now().year}-00002');
    expect(second.photoKey, first.photoKey);
    final old = c.read(employeeCardsRepo).byId(first.id)!;
    expect(old.status, CardStatus.replaced);
    expect(old.replacedBy, second.id);

    final pdf = await a.print([second]);
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    expect(c.read(employeeCardsRepo).byId(second.id)!.printedCount, 1);
    await expectLater(a.print([old]), throwsStateError); // not active

    final out = Platform.environment['CARD_PDF_OUT'];
    if (out != null) {
      final r = await a.renderData(second);
      File('$out-portrait.pdf').writeAsBytesSync(await buildCardsPdf([r]));
      final land = await a.renderData(
        second,
        template: t.copyWith(landscape: true, primary: '#0F766E', accent: '#FBBF24'),
      );
      File('$out-landscape.pdf').writeAsBytesSync(await buildCardsPdf([land]));
      File('$out-a4.pdf').writeAsBytesSync(await buildCardsPdf([r, land, r], sheet: CardSheet.a4));
    }

    await expectLater(a.setStatus(second, CardStatus.revoked), throwsStateError); // reason required
    await a.setStatus(second, CardStatus.revoked, reason: 'انتهاء الخدمة');
    final revoked = c.read(employeeCardsRepo).byId(second.id)!;
    expect(revoked.status, CardStatus.revoked);
    await expectLater(a.setStatus(revoked, CardStatus.lost, reason: 'x'), throwsStateError);
  });
}
