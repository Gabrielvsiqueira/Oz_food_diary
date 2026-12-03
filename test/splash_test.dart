import 'package:flutter_test/flutter_test.dart';
import 'package:oz_contador_de_calorias/configs/routes/app_routes.dart';
import 'package:oz_contador_de_calorias/pages/splash/splash_page.dart';

/// Simula o aparelho: sessão salva, perfil local, o que o download traz e
/// o aceite da política.
class _Device {
  _Device({
    this.signedIn = true,
    this.hasProfile = false,
    this.serverHasProfile = false,
    this.online = true,
    this.consented = true,
  });

  final bool signedIn;
  bool hasProfile;
  final bool serverHasProfile;
  final bool online;
  final bool consented;
  int syncs = 0;

  Future<StartDestination> resolve() => resolveStartDestination(
    restoreSession: () async => signedIn,
    loadProfile: () async => hasProfile,
    sync: () async {
      syncs++;
      if (!online) return false;
      if (serverHasProfile) hasProfile = true;
      return true;
    },
    needsConsent: () async => !consented,
  );
}

void main() {
  group('resolveStartDestination', () {
    test('sem sessão vai para as boas-vindas sem sincronizar', () async {
      final device = _Device(signedIn: false);

      final next = await device.resolve();

      expect(next.route, AppRoutes.welcome);
      expect(next.downloadFailed, isFalse);
      expect(device.syncs, 0);
    });

    test(
      'com perfil no aparelho vai direto para a Home, mesmo offline',
      () async {
        final device = _Device(hasProfile: true, online: false);

        final next = await device.resolve();

        expect(next.route, AppRoutes.main);
        expect(next.downloadFailed, isFalse);
        expect(device.syncs, 0);
      },
    );

    test('sem perfil no aparelho baixa o da conta e vai para a Home', () async {
      final device = _Device(serverHasProfile: true);

      final next = await device.resolve();

      expect(next.route, AppRoutes.main);
      expect(device.syncs, 1);
    });

    test('conta sem perfil no servidor vai para o onboarding', () async {
      final device = _Device();

      final next = await device.resolve();

      expect(next.route, AppRoutes.onboardingGoal);
      expect(next.downloadFailed, isFalse);
    });

    test(
      'download falhou sem perfil: boas-vindas com aviso, nunca o onboarding',
      () async {
        final device = _Device(serverHasProfile: true, online: false);

        final next = await device.resolve();

        expect(next.route, AppRoutes.welcome);
        expect(next.downloadFailed, isTrue);
        expect(next.needsConsent, isFalse);
      },
    );

    test('sem o aceite, sincroniza antes de pedir o consentimento', () async {
      final device = _Device(hasProfile: true, consented: false);

      final next = await device.resolve();

      expect(next.route, AppRoutes.main);
      expect(next.needsConsent, isTrue);
      expect(device.syncs, 1);
    });
  });
}
