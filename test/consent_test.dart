import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oz_contador_de_calorias/configs/constants/legal_constants.dart';
import 'package:oz_contador_de_calorias/configs/strings/app_strings.dart';
import 'package:oz_contador_de_calorias/controllers/session_controller.dart';
import 'package:oz_contador_de_calorias/database/app_database.dart';
import 'package:oz_contador_de_calorias/database/ids.dart';
import 'package:oz_contador_de_calorias/mocks/mock_foods.dart';
import 'package:oz_contador_de_calorias/models/session_user.dart';
import 'package:oz_contador_de_calorias/pages/consent/consent_page.dart';
import 'package:oz_contador_de_calorias/repositories/drift_consent_repository.dart';
import 'package:oz_contador_de_calorias/repositories/session_repository.dart';
import 'package:oz_contador_de_calorias/services/consent_service.dart';
import 'package:oz_contador_de_calorias/services/sync_service.dart';
import 'package:provider/provider.dart';

import 'support/fake_sync_remote.dart';
import 'support/legacy_database.dart';

const _userId = '11111111-1111-1111-1111-111111111111';

class _SignedInSession implements SessionRepository {
  @override
  Stream<void> get sessionRevoked => const Stream.empty();

  @override
  Future<SessionUser?> currentUser() async => const SessionUser(id: _userId);

  @override
  Future<SessionUser> signIn({
    required String email,
    required String password,
  }) async => const SessionUser(id: _userId);

  @override
  Future<SessionUser> signUp({
    required String email,
    required String password,
    required String name,
  }) async => const SessionUser(id: _userId);

  @override
  Future<SessionUser> signInWithGoogle() async =>
      const SessionUser(id: _userId);

  @override
  Future<void> signOut() async {}

  @override
  Future<void> deleteAccount() async {}
}

AppDatabase _memoryDb() {
  final db = AppDatabase(
    NativeDatabase.memory(),
    foodSeed: () async => MockFoods.all,
  );
  addTearDown(db.close);
  return db;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('DriftConsentRepository', () {
    test('registra o aceite por versão', () async {
      final repository = DriftConsentRepository(_memoryDb());

      expect(await repository.hasAccepted('1.0'), isFalse);
      await repository.accept(userId: _userId, policyVersion: '1.0');

      expect(await repository.hasAccepted('1.0'), isTrue);
      expect(await repository.hasAccepted('2.0'), isFalse);
    });

    test('aceitar de novo mantém o primeiro aceite', () async {
      final db = _memoryDb();
      var now = DateTime.utc(2026, 11, 24, 10);
      final repository = DriftConsentRepository(db, clock: () => now);

      await repository.accept(userId: _userId, policyVersion: '1.0');
      now = DateTime.utc(2026, 11, 25, 10);
      await repository.accept(userId: _userId, policyVersion: '1.0');

      final rows = await db.select(db.privacyConsents).get();
      expect(rows, hasLength(1));
      expect(rows.single.id, privacyConsentId(_userId, '1.0'));
      expect(rows.single.acceptedAt, DateTime.utc(2026, 11, 24, 10));
      expect(rows.single.isDirty, isTrue);
    });

    test('sair da conta apaga os aceites do aparelho', () async {
      final db = _memoryDb();
      final repository = DriftConsentRepository(db);
      await repository.accept(userId: _userId, policyVersion: '1.0');

      await db.clearUserData();

      expect(await repository.hasAccepted('1.0'), isFalse);
    });

    test('banco da versão 5 ganha a tabela de aceites', () async {
      final db = await openLegacyDatabase(5);

      expect(await db.select(db.privacyConsents).get(), isEmpty);
    });
  });

  group('sincronização', () {
    test('o aceite sobe e chega a outro aparelho', () async {
      final server = FakeSyncServer();
      final phone = _memoryDb();
      final tablet = _memoryDb();
      await DriftConsentRepository(
        phone,
      ).accept(userId: _userId, policyVersion: '1.0');

      await SyncService(phone, server.client(_userId)).sync(_userId);
      await SyncService(tablet, server.client(_userId)).sync(_userId);

      final stored = server.rows('privacy_consents').single;
      expect(stored['user_id'], _userId);
      expect(stored['policy_version'], '1.0');
      expect(await DriftConsentRepository(tablet).hasAccepted('1.0'), isTrue);
      expect(await phone.pendingCount(), 0);
    });

    test(
      'um aceite repetido em outro aparelho não altera o primeiro',
      () async {
        final server = FakeSyncServer();
        final phone = _memoryDb();
        final tablet = _memoryDb();
        await DriftConsentRepository(
          phone,
          clock: () => DateTime.utc(2026, 11, 24),
        ).accept(userId: _userId, policyVersion: '1.0');
        await SyncService(phone, server.client(_userId)).sync(_userId);

        await DriftConsentRepository(
          tablet,
          clock: () => DateTime.utc(2026, 12, 1),
        ).accept(userId: _userId, policyVersion: '1.0');
        await SyncService(tablet, server.client(_userId)).sync(_userId);

        final stored = server.rows('privacy_consents').single;
        expect(
          DateTime.parse(stored['accepted_at']! as String),
          DateTime.utc(2026, 11, 24),
        );
      },
    );
  });

  group('ConsentPage', () {
    late AppDatabase db;
    late SessionController session;

    Future<void> pumpPage(WidgetTester tester) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: session),
            Provider(
              create: (_) =>
                  ConsentService(DriftConsentRepository(db), session),
            ),
          ],
          child: MaterialApp(
            onGenerateRoute: (settings) => MaterialPageRoute(
              settings: settings,
              builder: (_) => settings.name == '/next'
                  ? const Scaffold(body: Text('próxima'))
                  : const ConsentPage(nextRoute: '/next'),
            ),
          ),
        ),
      );
    }

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      session = SessionController(_SignedInSession());
      await session.restore();
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets('só continua depois de marcar o aceite', (tester) async {
      await tester.runAsync(() => pumpPage(tester));
      await tester.pumpAndSettle();

      final accept = find.widgetWithText(
        FilledButton,
        AppStrings.consentAccept,
      );
      expect(tester.widget<FilledButton>(accept).onPressed, isNull);

      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);

      await tester.tap(accept);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text('próxima'), findsOneWidget);
      final accepted = await tester.runAsync(
        () => DriftConsentRepository(
          db,
        ).hasAccepted(LegalConstants.privacyPolicyVersion),
      );
      expect(accepted, isTrue);
    });
  });
}
