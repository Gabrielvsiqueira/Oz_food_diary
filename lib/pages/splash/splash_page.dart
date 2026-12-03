import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../configs/constants/app_constants.dart';
import '../../configs/routes/app_routes.dart';
import '../../controllers/profile_controller.dart';
import '../../controllers/session_controller.dart';
import '../../controllers/sync_controller.dart';
import '../../services/consent_service.dart';
import '../../widgets/branding/oz_background.dart';
import '../../widgets/branding/oz_logo.dart';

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

  /// Quem já entrou neste aparelho vai direto para a Home, mesmo offline.
  /// Com sessão mas sem perfil salvo aqui, tenta baixar os dados da conta;
  /// se não houver nenhum, completa o onboarding. Sem o aceite da política
  /// atual, passa antes pela tela de consentimento.
  Future<void> _start() async {
    final session = context.read<SessionController>();
    final profile = context.read<ProfileController>();
    final sync = context.read<SyncController>();
    final consent = context.read<ConsentService>();
    final (next, _) = await (
      session.restore().then((signedIn) async {
        if (!signedIn) return (route: AppRoutes.welcome, needsConsent: false);
        var synced = false;
        if (!await profile.load()) {
          await sync.syncNow();
          synced = true;
        }
        final route = await profile.load()
            ? AppRoutes.main
            : AppRoutes.onboardingGoal;
        // O aceite pode ter sido feito em outro aparelho: baixa antes de
        // pedir de novo.
        if (await consent.needsConsent() && !synced) await sync.syncNow();
        return (route: route, needsConsent: await consent.needsConsent());
      }),
      Future<void>.delayed(AppConstants.splashDuration),
    ).wait;
    if (!mounted) return;
    if (next.needsConsent) {
      Navigator.of(
        context,
      ).pushReplacementNamed(AppRoutes.consent, arguments: next.route);
    } else {
      Navigator.of(context).pushReplacementNamed(next.route);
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
