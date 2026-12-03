import 'package:flutter/material.dart';

import '../../configs/constants/app_constants.dart';
import '../../configs/constants/legal_constants.dart';
import '../../configs/strings/app_strings.dart';
import '../../configs/theme/app_colors.dart';
import '../../services/external_links.dart';

/// Aceite da política de privacidade e dos termos, com os links para lê-los.
/// O aceite é específico para os dados de saúde (LGPD, art. 11).
class ConsentCheckbox extends StatelessWidget {
  const ConsentCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppConstants.radiusXl),
            onTap: () => onChanged(!value),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: AppConstants.spacingSm,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: value,
                    onChanged: (checked) => onChanged(checked ?? false),
                  ),
                  const SizedBox(width: AppConstants.spacingXs),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        AppStrings.consentCheckboxLabel,
                        style: textTheme.bodyMedium,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Wrap(
          spacing: AppConstants.spacingSm,
          children: [
            TextButton(
              onPressed: () =>
                  openExternalLink(context, LegalConstants.privacyPolicyUrl),
              style: TextButton.styleFrom(foregroundColor: AppColors.primary),
              child: Text(AppStrings.privacyPolicy),
            ),
            TextButton(
              onPressed: () =>
                  openExternalLink(context, LegalConstants.termsUrl),
              style: TextButton.styleFrom(foregroundColor: AppColors.primary),
              child: Text(AppStrings.termsOfUse),
            ),
          ],
        ),
      ],
    );
  }
}
