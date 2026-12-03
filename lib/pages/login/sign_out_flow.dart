import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../configs/routes/app_routes.dart';
import '../../configs/strings/app_strings.dart';
import '../../controllers/session_controller.dart';
import '../../controllers/sync_controller.dart';
import '../../widgets/dialogs/confirm_dialog.dart';
import '../../widgets/dialogs/progress_dialog.dart';

/// Sair apaga os dados do aparelho: antes, tenta enviar o que falta e, se
/// algo não subir, avisa que será perdido. [title] e [message] trocam o
/// texto da primeira confirmação.
Future<void> confirmAndSignOut(
  BuildContext context, {
  String? title,
  String? message,
  String? confirmLabel,
}) async {
  final sync = context.read<SyncController>();
  final confirmed = await showConfirmDialog(
    context,
    title: title ?? AppStrings.profileLogoutTitle,
    message:
        message ??
        (sync.isEnabled
            ? AppStrings.profileLogoutSyncedMessage
            : AppStrings.profileLogoutMessage),
    confirmLabel: confirmLabel ?? AppStrings.profileLogout,
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;

  if (sync.isEnabled) {
    final pending = await showProgressDialog(
      context,
      task: sync.flushBeforeLogout(),
      message: AppStrings.profileLogoutSending,
    );
    if (!context.mounted) return;
    if (pending > 0) {
      final leave = await showConfirmDialog(
        context,
        title: AppStrings.profileLogoutPendingTitle,
        message: AppStrings.profileLogoutPendingMessage(pending),
        confirmLabel: AppStrings.profileLogoutAnyway,
        destructive: true,
      );
      if (!leave || !context.mounted) return;
    }
  }

  sync.stop();
  await context.read<SessionController>().logout();
  if (!context.mounted) return;
  Navigator.of(
    context,
  ).pushNamedAndRemoveUntil(AppRoutes.welcome, (_) => false);
}
