import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oz_contador_de_calorias/services/ads/ad_service.dart';
import 'package:oz_contador_de_calorias/widgets/ads/home_banner_ad.dart';
import 'package:provider/provider.dart';

/// Pede anúncios, mas o consentimento não permite: o SDK nunca é chamado.
class _NoConsentAdService implements AdService {
  int prepares = 0;

  @override
  bool get showAds => true;

  @override
  String get bannerUnitId => 'ca-app-pub-3940256099942544/9214589741';

  @override
  Future<bool> prepare() async {
    prepares++;
    return false;
  }
}

Future<void> _pumpBanner(WidgetTester tester, AdService service) =>
    tester.pumpWidget(
      Provider<AdService>.value(
        value: service,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox.expand(),
            bottomNavigationBar: HomeBannerAd(),
          ),
        ),
      ),
    );

void main() {
  group('GoogleAdService.forPlatform', () {
    test('fora do release, usa o bloco de teste do Google', () {
      final android = GoogleAdService.forPlatform(TargetPlatform.android);
      final ios = GoogleAdService.forPlatform(TargetPlatform.iOS);

      expect(android.showAds, isTrue);
      expect(android.bannerUnitId, 'ca-app-pub-3940256099942544/9214589741');
      expect(ios.bannerUnitId, 'ca-app-pub-3940256099942544/2435281174');
    });

    test('plataformas sem AdMob ficam sem anúncios', () {
      for (final platform in [TargetPlatform.linux, TargetPlatform.macOS]) {
        final service = GoogleAdService.forPlatform(platform);
        expect(service.showAds, isFalse);
        expect(service.bannerUnitId, isNull);
      }
    });
  });

  group('HomeBannerAd', () {
    testWidgets('sem anúncios, não ocupa espaço', (tester) async {
      await _pumpBanner(tester, const DisabledAdService());

      expect(tester.getSize(find.byType(HomeBannerAd)).height, 0);
    });

    testWidgets('sem consentimento, não pede anúncio nem ocupa espaço', (
      tester,
    ) async {
      final service = _NoConsentAdService();
      await _pumpBanner(tester, service);
      await tester.pump();

      expect(service.prepares, 1);
      expect(tester.getSize(find.byType(HomeBannerAd)).height, 0);
    });
  });
}
