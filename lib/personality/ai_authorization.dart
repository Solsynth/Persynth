import 'dart:async';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gap/gap.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:snya/personality/personality_api.dart';
import 'package:snya/shared/overlay.dart';
import 'package:snya/theme/app_theme.dart';

const kSnyaAIAuthorizationPromptDismissedKey =
    'snya_ai_authorization_prompt_dismissed';

@immutable
class AIAuthorizationRequest {
  const AIAuthorizationRequest({
    this.reason = '',
    this.termsUrl = kDefaultAITermsUrl,
    this.termsVersion = '',
    this.message = '',
  });

  final String reason;
  final String termsUrl;
  final String termsVersion;
  final String message;

  factory AIAuthorizationRequest.fromError(Object error) {
    final meta = aiAuthorizationErrorMeta(error) ?? const <String, dynamic>{};
    final url = (meta['terms_url']?.toString() ?? '').trim();
    return AIAuthorizationRequest(
      reason: (meta['reason']?.toString() ?? '').trim(),
      termsUrl: url.isEmpty ? kDefaultAITermsUrl : url,
      termsVersion: (meta['terms_version']?.toString() ?? '').trim(),
      message: personalityErrorMessage(error),
    );
  }
}

bool _aiAuthorizationPromptOpen = false;

/// Prompts for Solar Network AI authorization (terms acceptance + Persona
/// OAuth) and remembers a "Not now" dismissal on the client.
Future<void> maybePromptSnyaAIAuthorization({
  required SharedPreferences prefs,
  required Dio dio,
  required AIAuthorizationRequest request,
  bool force = false,
}) async {
  if (_aiAuthorizationPromptOpen) return;
  if (!force &&
      (prefs.getBool(kSnyaAIAuthorizationPromptDismissedKey) ?? false)) {
    return;
  }

  _aiAuthorizationPromptOpen = true;
  String? decision;
  try {
    decision = await showOverlaySheet<String>(
      builder: (context, close) =>
          _SnyaAIAuthorizationSheet(request: request, onClose: close),
    );
  } finally {
    _aiAuthorizationPromptOpen = false;
  }

  if (decision == 'dismiss') {
    await prefs.setBool(kSnyaAIAuthorizationPromptDismissedKey, true);
    return;
  }
  if (decision != 'authorize') return;

  await prefs.setBool(kSnyaAIAuthorizationPromptDismissedKey, false);
  await authorizeSolarNetworkAI(dio: dio);
}

/// Accepts the current usage terms and opens Persona's OAuth page.
Future<bool> authorizeSolarNetworkAI({required Dio dio}) async {
  try {
    await dio.post('/persona/auth/oauth/terms');
    final response = await dio.post('/persona/auth/oauth/start');
    final data = response.data;
    final authorizationUrl = data is Map
        ? (data['authorization_url']?.toString() ?? '').trim()
        : '';
    if (authorizationUrl.isEmpty) {
      showSnackBar('serverTermsMissingUrl'.tr());
      return false;
    }
    final launched = await launchUrl(
      Uri.parse(authorizationUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      showSnackBar('serverOAuthLaunchFailed'.tr());
      return false;
    }
    showSnackBar('serverOAuthBrowserOpened'.tr());
    return true;
  } catch (error) {
    showSnackBar(personalityErrorMessage(error));
    return false;
  }
}

class _SnyaAIAuthorizationSheet extends StatefulWidget {
  const _SnyaAIAuthorizationSheet({
    required this.request,
    required this.onClose,
  });

  final AIAuthorizationRequest request;
  final void Function(String? result) onClose;

  @override
  State<_SnyaAIAuthorizationSheet> createState() =>
      _SnyaAIAuthorizationSheetState();
}

class _SnyaAIAuthorizationSheetState
    extends State<_SnyaAIAuthorizationSheet> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final termsUrl = widget.request.termsUrl.isEmpty
        ? kDefaultAITermsUrl
        : widget.request.termsUrl;
    return SheetScaffold(
      titleText: 'serverTermsTitle'.tr(),
      heightFactor: 0.72,
      onClose: () => widget.onClose(null),
      child: ScrollEdgeFade(
        builder: (context, controller) => SingleChildScrollView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(
            SolSpace.xl,
            0,
            SolSpace.xl,
            SolSpace.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Symbols.auto_awesome_rounded,
                size: 48,
                color: scheme.primary,
              ),
              const Gap(16),
              Text(
                'serverTermsDescription'.tr(),
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
              ),
              const Gap(12),
              TextButton.icon(
                onPressed: () => launchUrl(
                  Uri.parse(termsUrl),
                  mode: LaunchMode.externalApplication,
                ),
                icon: const Icon(Symbols.open_in_new_rounded, size: 18),
                label: Text('serverTermsOpen'.tr()),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _accepted,
                onChanged: (value) =>
                    setState(() => _accepted = value ?? false),
                title: Text(
                  'serverTermsAgree'.tr(),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              const Gap(SolSpace.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => widget.onClose('dismiss'),
                    child: Text('serverTermsNotNow'.tr()),
                  ),
                  const Gap(SolSpace.sm),
                  FilledButton(
                    onPressed: _accepted
                        ? () => widget.onClose('authorize')
                        : null,
                    child: Text('serverTermsAuthorize'.tr()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
