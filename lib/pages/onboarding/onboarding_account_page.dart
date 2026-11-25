import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../configs/constants/app_constants.dart';
import '../../configs/strings/string_extensions.dart';
import '../../configs/routes/app_routes.dart';
import '../../controllers/onboarding_controller.dart';
import '../../controllers/session_controller.dart';
import '../../models/auth_failure.dart';
import '../../services/consent_service.dart';
import '../../services/validators.dart';
import '../../widgets/buttons/primary_button.dart';
import '../../widgets/inputs/app_text_field.dart';
import '../../widgets/inputs/consent_checkbox.dart';
import '../../widgets/layout/onboarding_scaffold.dart';
import '../login/sign_in_flow.dart';

class OnboardingAccountPage extends StatefulWidget {
  const OnboardingAccountPage({super.key});

  @override
  State<OnboardingAccountPage> createState() => _OnboardingAccountPageState();
}

class _OnboardingAccountPageState extends State<OnboardingAccountPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _submitting = false;
  bool _consented = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: context.read<OnboardingController>().name ?? '',
    );
    for (final c in [_name, _email, _password, _confirmPassword]) {
      c.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _confirmPassword]) {
      c.dispose();
    }
    super.dispose();
  }

  void _refresh() => setState(() {});

  bool get _isValid =>
      _consented &&
      Validators.required(_name.text) == null &&
      Validators.email(_email.text) == null &&
      Validators.password(_password.text) == null &&
      Validators.passwordConfirmation(_confirmPassword.text, _password.text) ==
          null;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      await context.read<SessionController>().signUp(
        email: _email.text.trim(),
        password: _password.text,
        name: _name.text.trim(),
      );
    } on AuthFailure catch (failure) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showAuthFailure(context, failure);
      return;
    }
    if (!mounted) return;
    // O aceite marcado acima vale como consentimento da conta nova.
    await context.read<ConsentService>().accept();
    if (!mounted) return;
    context.read<OnboardingController>().setName(_name.text);
    Navigator.of(
      context,
    ).pushNamedAndRemoveUntil(AppRoutes.onboardingLoading, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      step: 7,
      title: AppStrings.onboardingAccountTitle,
      subtitle: AppStrings.onboardingAccountSubtitle,
      footer: PrimaryButton(
        label: AppStrings.onboardingCreateAccount,
        onPressed: _isValid && !_submitting ? _submit : null,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.only(top: AppConstants.spacingXxl),
          children: [
            AppTextField(
              label: AppStrings.nameLabel,
              hint: AppStrings.nameHint,
              controller: _name,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              validator: fieldValidator(Validators.required),
            ),
            const SizedBox(height: AppConstants.spacingLg),
            AppTextField(
              label: AppStrings.emailLabel,
              hint: AppStrings.emailHint,
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              validator: fieldValidator(Validators.email),
            ),
            const SizedBox(height: AppConstants.spacingLg),
            AppTextField(
              label: AppStrings.passwordLabel,
              hint: AppStrings.passwordHint,
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.newPassword],
              validator: fieldValidator(Validators.password),
            ),
            const SizedBox(height: AppConstants.spacingLg),
            AppTextField(
              label: AppStrings.confirmPasswordLabel,
              hint: AppStrings.passwordHint,
              controller: _confirmPassword,
              obscureText: true,
              textInputAction: TextInputAction.done,
              validator: fieldValidator(
                (value) =>
                    Validators.passwordConfirmation(value, _password.text),
              ),
            ),
            const SizedBox(height: AppConstants.spacingMd),
            ConsentCheckbox(
              value: _consented,
              onChanged: (value) => setState(() => _consented = value),
            ),
          ],
        ),
      ),
    );
  }
}
