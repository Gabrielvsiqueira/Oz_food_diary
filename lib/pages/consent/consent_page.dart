import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../configs/constants/app_constants.dart';
import '../../configs/strings/app_strings.dart';
import '../../configs/theme/app_colors.dart';
import '../../services/consent_service.dart';
import '../../widgets/buttons/primary_button.dart';
import '../../widgets/inputs/consent_checkbox.dart';
import '../login/sign_out_flow.dart';

/// Aceite da política para quem entrou sem passar pelo cadastro (conta
/// Google nova, contas antigas) ou quando a política muda de versão.
/// Recusar leva ao logout: sem consentimento não dá para usar o app.
class ConsentPage extends StatefulWidget {
  const ConsentPage({super.key, required this.nextRoute});

  /// Para onde seguir depois do aceite.
  final String nextRoute;

  @override
  State<ConsentPage> createState() => _ConsentPageState();
}

class _ConsentPageState extends State<ConsentPage> {
  bool _accepted = false;
  bool _saving = false;

  Future<void> _continue() async {
    setState(() => _saving = true);
    await context.read<ConsentService>().accept();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushNamedAndRemoveUntil(widget.nextRoute, (_) => false);
  }

  Future<void> _decline() => confirmAndSignOut(
    context,
    title: AppStrings.consentDeclineTitle,
    message: AppStrings.consentDeclineMessage,
    confirmLabel: AppStrings.profileLogout,
  );

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppConstants.spacingXl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    children: [
                      const SizedBox(height: AppConstants.spacingXxl),
                      Text(
                        AppStrings.consentTitle,
                        style: textTheme.headlineSmall,
                      ),
                      const SizedBox(height: AppConstants.spacingMd),
                      Text(
                        AppStrings.consentBody,
                        style: textTheme.bodyLarge?.copyWith(
                          color: AppColors.onSurfaceSecondary,
                        ),
                      ),
                      const SizedBox(height: AppConstants.spacingMd),
                      for (final point in AppStrings.consentPoints)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: AppConstants.spacingSm,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.check_circle_outline,
                                  size: 20,
                                  color: AppColors.primary,
                                ),
                              ),
                              const SizedBox(width: AppConstants.spacingSm),
                              Expanded(
                                child: Text(point, style: textTheme.bodyMedium),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: AppConstants.spacingMd),
                      ConsentCheckbox(
                        value: _accepted,
                        onChanged: (value) => setState(() => _accepted = value),
                      ),
                    ],
                  ),
                ),
                PrimaryButton(
                  label: AppStrings.consentAccept,
                  onPressed: _accepted && !_saving ? _continue : null,
                ),
                const SizedBox(height: AppConstants.spacingSm),
                TextButton(
                  onPressed: _saving ? null : _decline,
                  child: Text(AppStrings.consentDecline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
