/// Aceites da política de privacidade do usuário que está no aparelho.
abstract interface class ConsentRepository {
  Future<bool> hasAccepted(String policyVersion);

  /// Grava o aceite; aceitar a mesma versão de novo não muda nada.
  Future<void> accept({required String userId, required String policyVersion});
}
