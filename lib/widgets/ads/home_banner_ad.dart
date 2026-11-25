import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:provider/provider.dart';

import '../../configs/constants/app_constants.dart';
import '../../configs/theme/app_colors.dart';
import '../../services/ads/ad_service.dart';

/// Banner adaptativo fixo no rodapé da Home, acima da barra de navegação.
/// Sem anúncio carregado (sem internet, sem anúncio disponível, sem
/// consentimento), não ocupa espaço.
class HomeBannerAd extends StatefulWidget {
  const HomeBannerAd({super.key});

  @override
  State<HomeBannerAd> createState() => _HomeBannerAdState();
}

class _HomeBannerAdState extends State<HomeBannerAd> {
  BannerAd? _ad;
  int? _width;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Um banner por largura: girar a tela pede um novo.
    final width = MediaQuery.sizeOf(context).width.truncate();
    if (width == _width) return;
    _width = width;
    _load(width);
  }

  Future<void> _load(int width) async {
    final service = context.read<AdService>();
    final unitId = service.bannerUnitId;
    if (!service.showAds || unitId == null) return;
    if (!await service.prepare() || !mounted || width != _width) return;
    final size = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(width);
    if (size == null || !mounted || width != _width) return;

    await BannerAd(
      adUnitId: unitId,
      size: size,
      request: GoogleAdService.bannerRequest,
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted || width != _width) {
            ad.dispose();
            return;
          }
          final previous = _ad;
          setState(() => _ad = ad as BannerAd);
          previous?.dispose();
        },
        onAdFailedToLoad: (ad, _) => ad.dispose(),
      ),
    ).load();
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (ad == null) return const SizedBox.shrink();
    return ColoredBox(
      color: AppColors.background,
      child: SafeArea(
        top: false,
        child: Padding(
          // Folga entre o banner e o botão de adicionar refeição.
          padding: const EdgeInsets.only(top: AppConstants.spacingSm),
          child: Center(
            heightFactor: 1,
            child: SizedBox(
              width: ad.size.width.toDouble(),
              height: ad.size.height.toDouble(),
              child: AdWidget(ad: ad),
            ),
          ),
        ),
      ),
    );
  }
}
