import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../configs/env.dart';

/// Anúncios do app (ver docs/arquitetura.md, seção 11): um banner na Home.
/// Atrás de uma interface para que os testes não carreguem o SDK.
abstract interface class AdService {
  /// Se a Home mostra o banner. Falso sem bloco de anúncio configurado e,
  /// no futuro, para quem tiver o premium.
  bool get showAds;

  /// Bloco de anúncio do banner; só existe quando [showAds] é verdadeiro.
  String? get bannerUnitId;

  /// Pede o consentimento onde a lei exige (UMP) e inicializa o SDK. Roda
  /// uma vez; devolve se o app pode pedir anúncios.
  Future<bool> prepare();
}

/// Sem anúncios: testes, plataformas sem AdMob e versões sem configuração.
class DisabledAdService implements AdService {
  const DisabledAdService();

  @override
  bool get showAds => false;

  @override
  String? get bannerUnitId => null;

  @override
  Future<bool> prepare() async => false;
}

/// AdMob com o consentimento do UMP. Os anúncios são sempre não
/// personalizados (ver [bannerRequest]).
class GoogleAdService implements AdService {
  GoogleAdService(this._unitId);

  final String _unitId;
  Future<bool>? _prepared;

  /// Pedido do banner: anúncios não personalizados, coerente com o cuidado
  /// com dados de saúde (política de privacidade, seção 7).
  static const bannerRequest = AdRequest(nonPersonalizedAds: true);

  /// Blocos de teste do Google para banner adaptativo. Em debug, sem bloco
  /// configurado, o app usa estes: clicar no próprio anúncio real pode
  /// banir a conta do AdMob.
  static const _testUnitIds = {
    TargetPlatform.android: 'ca-app-pub-3940256099942544/9214589741',
    TargetPlatform.iOS: 'ca-app-pub-3940256099942544/2435281174',
  };

  /// O serviço certo para esta plataforma e este build.
  static AdService forPlatform(TargetPlatform platform) {
    final configured = switch (platform) {
      TargetPlatform.android => Env.admobBannerAndroid,
      TargetPlatform.iOS => Env.admobBannerIos,
      _ => '',
    };
    final unitId = configured.isNotEmpty
        ? configured
        : (kReleaseMode ? null : _testUnitIds[platform]);
    return unitId == null || kIsWeb
        ? const DisabledAdService()
        : GoogleAdService(unitId);
  }

  @override
  bool get showAds => true;

  @override
  String get bannerUnitId => _unitId;

  @override
  Future<bool> prepare() => _prepared ??= _prepare();

  Future<bool> _prepare() async {
    final consent = ConsentInformation.instance;
    final updated = Completer<void>();
    consent.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      updated.complete,
      // Sem rede, vale o consentimento que já estiver salvo.
      (_) => updated.complete(),
    );
    await updated.future;
    await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
    if (!await consent.canRequestAds()) return false;
    await MobileAds.instance.initialize();
    return true;
  }
}
