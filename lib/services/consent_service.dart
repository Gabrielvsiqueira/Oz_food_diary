import '../configs/constants/legal_constants.dart';
import '../controllers/session_controller.dart';
import '../repositories/consent_repository.dart';

/// Consentimento para os dados de saúde (LGPD, art. 11): sem o aceite da
/// versão atual da política, o app pede antes de seguir.
class ConsentService {
  const ConsentService(
    this._repository,
    this._session, {
    this.policyVersion = LegalConstants.privacyPolicyVersion,
  });

  final ConsentRepository _repository;
  final SessionController _session;
  final String policyVersion;

  Future<bool> needsConsent() async =>
      !await _repository.hasAccepted(policyVersion);

  /// Registra o aceite da conta que está aberta.
  Future<void> accept() {
    final user = _session.user;
    if (user == null) {
      throw StateError('Aceite da política sem usuário na sessão');
    }
    return _repository.accept(userId: user.id, policyVersion: policyVersion);
  }
}
