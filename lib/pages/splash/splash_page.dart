import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../configs/constants/app_constants.dart';
import '../../configs/routes/app_routes.dart';
import '../../configs/strings/app_strings.dart';
import '../../controllers/profile_controller.dart';
import '../../controllers/session_controller.dart';
import '../../controllers/sync_controller.dart';
import '../../services/consent_service.dart';
import '../../widgets/branding/oz_background.dart';
import '../../widgets/branding/oz_logo.dart';

/// Para onde o app vai ao abrir.
typedef StartDestination = ({
  String route,
  bool needsConsent,
  bool downloadFailed,
});

/// Quem já entrou neste aparelho vai direto para a Home, mesmo offline.
/// Com sessão mas sem perfil salvo aqui, tenta baixar os dados da conta;
/// se não houver nenhum, completa o onboarding. Se o download falhar, volta
/// para as boas-vindas com um aviso: o onboarding criaria um perfil por cima
/// do que já está na conta. Sem o aceite da política atual, passa antes pela
/// tela de consentimento. Exposto para os testes.
Future<StartDestination> resolveStartDestination({
  required Future<bool> Function() restoreSession,
  required Future<bool> Function() loadProfile,
  required Future<bool> Function() sync,
  required Future<bool> Function() needsConsent,
}) async {
  const welcome = (
    route: AppRoutes.welcome,
    needsConsent: false,
    downloadFailed: false,
  );
  if (!await restoreSession()) return welcome;
  var synced = false;
  if (!await loadProfile()) {
    synced = true;
    final downloaded = await sync();
    if (!await loadProfile()) {
      if (!downloaded) {
        return (
          route: AppRoutes.welcome,
          needsConsent: false,
          downloadFailed: true,
        );
      }
      return (
        route: AppRoutes.onboardingGoal,
        needsConsent: await needsConsent(),
        downloadFailed: false,
      );
    }
  }
  // O aceite pode ter sido feito em outro aparelho: baixa antes de pedir de
  // novo.
  if (await needsConsent() && !synced) await sync();
  return (
    route: AppRoutes.main,
    needsConsent: await needsConsent(),
    downloadFailed: false,
  );
}

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final session = context.read<SessionController>();
    final profile = context.read<ProfileController>();
    final sync = context.read<SyncController>();
    final consent = context.read<ConsentService>();
    final (next, _) = await (
      resolveStartDestination(
        restoreSession: session.restore,
        loadProfile: profile.load,
        sync: sync.syncNow,
        needsConsent: consent.needsConsent,
      ),
      Future<void>.delayed(AppConstants.splashDuration),
    ).wait;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (next.downloadFailed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppStrings.syncErrorFirstDownload),
          duration: AppConstants.snackBarDuration,
        ),
      );
    }
    if (next.needsConsent) {
      navigator.pushReplacementNamed(AppRoutes.consent, arguments: next.route);
    } else {
      navigator.pushReplacementNamed(next.route);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: const Stack(
        fit: StackFit.expand,
        children: [
          OzBackground(),
          Center(child: OzLogo()),
        ],
      ),
    );
  }
}
