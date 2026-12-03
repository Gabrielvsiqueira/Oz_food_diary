import 'package:drift/drift.dart';

import '../database/app_database.dart';
import '../database/ids.dart';
import 'consent_repository.dart';

class DriftConsentRepository implements ConsentRepository {
  const DriftConsentRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Future<bool> hasAccepted(String policyVersion) async {
    final row =
        await (_db.select(_db.privacyConsents)
              ..where((c) => c.policyVersion.equals(policyVersion))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  @override
  Future<void> accept({
    required String userId,
    required String policyVersion,
  }) async {
    final now = _clock();
    // Insere só se não existir: o primeiro aceite é o que vale como prova.
    await _db
        .into(_db.privacyConsents)
        .insert(
          PrivacyConsentsCompanion.insert(
            id: privacyConsentId(userId, policyVersion),
            policyVersion: policyVersion,
            acceptedAt: now,
            createdAt: now,
            updatedAt: now,
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }
}
