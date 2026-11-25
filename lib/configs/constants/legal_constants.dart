/// Documentos legais publicados em gabesiqueira.dev (ver docs/arquitetura.md,
/// seção 10). Os textos ficam em docs/legal/.
class LegalConstants {
  LegalConstants._();

  /// Versão da política aceita no app. Ao publicar uma versão que mude o uso
  /// dos dados de saúde, aumente aqui: todos aceitam de novo uma vez.
  static const privacyPolicyVersion = '1.0';

  static final privacyPolicyUrl = Uri.parse(
    'https://gabesiqueira.dev/oz/privacidade',
  );
  static final termsUrl = Uri.parse('https://gabesiqueira.dev/oz/termos');
}
