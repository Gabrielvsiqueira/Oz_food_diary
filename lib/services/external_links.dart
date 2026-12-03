import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../configs/constants/app_constants.dart';
import '../configs/strings/app_strings.dart';

/// Abre [url] no navegador; se não der, avisa num SnackBar.
Future<void> openExternalLink(BuildContext context, Uri url) async {
  final messenger = ScaffoldMessenger.of(context);
  final opened = await launchUrl(
    url,
    mode: LaunchMode.externalApplication,
  ).catchError((Object _) => false);
  if (opened) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(AppStrings.linkOpenFailed),
      duration: AppConstants.snackBarDuration,
    ),
  );
}
