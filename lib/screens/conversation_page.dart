import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:snya/auth/solar_auth_controller.dart';
import 'package:snya/auth/solar_sign_in_panel.dart';
import 'package:snya/personality/advanced_settings.dart';
import 'package:snya/personality/insight_chat_controller.dart';
import 'package:snya/personality/interaction_providers.dart';
import 'package:snya/personality/model_settings.dart';
import 'package:snya/personality/personality_api.dart';
import 'package:snya/personality/personality_network.dart';
import 'package:snya/personality/personality_service.dart';
import 'package:snya/personality/reasoning_settings.dart';
import 'package:snya/router.dart';
import 'package:snya/screens/ai_console_tabs.dart';
import 'package:snya/screens/conversation_navigation.dart';
import 'package:snya/screens/inbox_sheet.dart';
import 'package:snya/theme/app_theme.dart';
import 'package:snya/widgets/agent_avatar.dart';
import 'package:snya/widgets/app_sheet.dart';
import 'package:snya/widgets/ask_user_form.dart';
import 'package:snya/widgets/drive_image.dart';
import 'package:snya/widgets/media_lightbox.dart';
import 'package:snya/widgets/message_markdown.dart';

/// Insight: a live conversation with a personality agent, with the account's
/// other threads in a responsive sidebar.
///
/// Port of FloatLand's `pages/pet/index.vue` thread log (user bubbles, streamed
/// replies, reasoning traces, tool traces) rendered with this app's chat
/// chrome.
@RoutePage()
class ConversationPage extends HookConsumerWidget {
  const ConversationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chat = ref.watch(insightChatControllerProvider);
    final controller = ref.read(insightChatControllerProvider.notifier);
    final authStatus = ref.watch(
      solarAuthStateProvider.select((state) => state.status),
    );
    // A session the server no longer honours — or none at all — is a status of
    // this screen, not a banner over it: nothing here can send until the
    // account is signed in again, so the chat surface is replaced by the
    // sign-in that fixes it. A sign-in under way is one of those states: the
    // panel holding its code stays where the reader is, which is the point.
    final unauthorized =
        authStatus != SolarAuthStatus.signedIn || chat.unauthorized;
    final agents =
        ref.watch(personalityAgentsProvider).value ??
        const <SnPersonalityAgent>[];
    // The desktop chat sends on Enter.
    const enterToSend = true;

    final inputController = useTextEditingController();
    final focusNode = useFocusNode();
    // The paste detector needs the text as it was before the field last
    // changed; the guard swallows the change it makes while taking a pasted
    // block back out of the field.
    final lastInput = useRef('');
    final restoringInput = useRef(false);

    final isWide = isWideConversationLayout(context);
    final mobileShowingChat = useState(false);
    final draggingOver = useState(false);
    final commandRunning = useState(false);

    final agentId = chat.agentId ?? (agents.isEmpty ? null : agents.first.id);
    final agentName = _agentLabel(agents, agentId);
    final agentDescription = _agentDescription(agents, agentId);
    final conversationUsage = chat.conversationUsage;
    final showAdvancedDiagnostics = ref.watch(showAdvancedDiagnosticsProvider);
    final selectedModel = ref.watch(modelSettingProvider).trim();
    final selectedReasoning = ref.watch(reasoningSettingProvider);
    final activeReasoning = _ReasoningControl.levels.contains(selectedReasoning)
        ? selectedReasoning
        : null;

    void openRunSettingsSheet() {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => const _RunSettingsSheet(),
      );
    }

    String? headerSubtitle() {
      if (chat.busy) return 'thinkingStatus'.tr();
      final hasModel = selectedModel.isNotEmpty;
      if (activeReasoning != null && hasModel) {
        return '${activeReasoning.label} · $selectedModel';
      }
      if (activeReasoning != null) {
        return 'reasoningEffortShort'.tr(
          namedArgs: {'level': activeReasoning.label},
        );
      }
      if (hasModel) return selectedModel;
      return agentDescription;
    }

    // On wide layouts the chat pane sits beside the sidebar from the first
    // frame, so open the active agent's persistent main conversation right
    // away. On narrow layouts the user starts on the hub first page and opens
    // a thread or agent explicitly.
    useEffect(() {
      if (unauthorized || agentId == null || !isWide) return null;
      final current = ref.read(insightChatControllerProvider);
      if (current.busy || current.conversationId != null) return null;
      // A hook body runs inside build, where riverpod forbids raising state;
      // the open starts on the next microtask, once the frame is done.
      unawaited(
        Future<void>.microtask(
          () => controller.ensureMainConversation(agentId),
        ),
      );
      return null;
    }, [agentId, unauthorized, isWide]);

    Future<void> runShakeCommand() async {
      final conversationId = chat.conversationId;
      if (conversationId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('slashNoActiveConversation'.tr())),
        );
        return;
      }
      if (commandRunning.value || chat.busy) return;
      commandRunning.value = true;
      try {
        final result = await controller.shakeConversation();
        ref.invalidate(conversationContextProvider(conversationId));
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_formatShakeSummary(result))));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) commandRunning.value = false;
      }
    }

    Future<void> runCompactCommand({String? instructions}) async {
      final conversationId = chat.conversationId;
      if (conversationId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('slashNoActiveConversation'.tr())),
        );
        return;
      }
      if (commandRunning.value || chat.busy) return;
      commandRunning.value = true;
      try {
        final result = await controller.compactConversation(
          instructions: instructions,
        );
        ref.invalidate(conversationContextProvider(conversationId));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_formatCompactSummary(result))),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) commandRunning.value = false;
      }
    }

    Future<void> runForkCommand({String? upToMessageId, String? title}) async {
      final conversationId = chat.conversationId;
      if (conversationId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('slashNoActiveConversation'.tr())),
        );
        return;
      }
      if (commandRunning.value || chat.busy) return;
      commandRunning.value = true;
      try {
        final result = await controller.forkConversation(
          conversationId: conversationId,
          upToMessageId: upToMessageId,
          title: title,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'conversationForked'.tr(
                  namedArgs: {'count': '${result.copiedMessages}'},
                ),
              ),
            ),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) commandRunning.value = false;
      }
    }

    void handleSlashCommandSelect(_ComposerSlashCommand cmd) {
      if (chat.busy || commandRunning.value) return;
      final current = inputController.text.trim();
      switch (cmd.name) {
        case '/shake':
          inputController.clear();
          lastInput.value = '';
          focusNode.requestFocus();
          unawaited(runShakeCommand());
          return;
        case '/fork':
          final lower = current.toLowerCase();
          final title = lower.startsWith('/fork ')
              ? current.substring('/fork'.length).trim()
              : '';
          inputController.clear();
          lastInput.value = '';
          focusNode.requestFocus();
          unawaited(runForkCommand(title: title.isEmpty ? null : title));
          return;
        case '/compact':
          final lower = current.toLowerCase();
          if (lower == '/compact' || lower.startsWith('/compact ')) {
            final instructions = current.length > '/compact'.length
                ? current.substring('/compact'.length).trim()
                : '';
            inputController.clear();
            lastInput.value = '';
            focusNode.requestFocus();
            unawaited(
              runCompactCommand(
                instructions: instructions.isEmpty ? null : instructions,
              ),
            );
          } else {
            const filled = '/compact ';
            lastInput.value = filled;
            inputController.value = const TextEditingValue(
              text: filled,
              selection: TextSelection.collapsed(offset: filled.length),
            );
            focusNode.requestFocus();
          }
          return;
        case '/context':
          inputController.clear();
          lastInput.value = '';
          final conversationId = chat.conversationId;
          if (conversationId == null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('slashNoActiveConversation'.tr())),
            );
          } else {
            unawaited(_showContextDialog(context, ref, conversationId));
          }
          return;
      }
    }

    void handleSend() {
      if (chat.busy || commandRunning.value) return;
      // The send button is disabled while a queued file is still going up, or
      // after one failed; Enter has to hold the same line, or a turn could leave
      // without the attachment it was written for.
      if (chat.attachmentsUploading || chat.attachmentsFailed) return;
      final text = inputController.text;
      final trimmed = text.trim();
      if (trimmed.isEmpty && chat.pendingAttachments.isEmpty) return;

      if (chat.pendingAttachments.isEmpty && trimmed.startsWith('/')) {
        final lower = trimmed.toLowerCase();
        if (lower == '/shake') {
          inputController.clear();
          lastInput.value = '';
          focusNode.requestFocus();
          unawaited(runShakeCommand());
          return;
        }
        if (lower == '/fork' || lower.startsWith('/fork ')) {
          final title = trimmed.length > '/fork'.length
              ? trimmed.substring('/fork'.length).trim()
              : '';
          inputController.clear();
          lastInput.value = '';
          focusNode.requestFocus();
          unawaited(runForkCommand(title: title.isEmpty ? null : title));
          return;
        }
        if (lower == '/compact' || lower.startsWith('/compact ')) {
          final instructions = trimmed.length > '/compact'.length
              ? trimmed.substring('/compact'.length).trim()
              : '';
          inputController.clear();
          lastInput.value = '';
          focusNode.requestFocus();
          unawaited(
            runCompactCommand(
              instructions: instructions.isEmpty ? null : instructions,
            ),
          );
          return;
        }
        if (lower == '/context') {
          inputController.clear();
          lastInput.value = '';
          focusNode.requestFocus();
          final conversationId = chat.conversationId;
          if (conversationId == null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('slashNoActiveConversation'.tr())),
            );
          } else {
            unawaited(_showContextDialog(context, ref, conversationId));
          }
          return;
        }
      }

      inputController.clear();
      lastInput.value = '';
      focusNode.requestFocus();
      controller.send(text);
    }

    /// Attaches local file paths (from clipboard paste or drag-and-drop):
    /// images queue for upload, and readable UTF-8 text files attach inline.
    Future<bool> attachLocalFiles(List<String> paths) async {
      final images = <InsightPickedImage>[];
      var attachedAny = false;
      for (final rawPath in paths) {
        final path = rawPath.trim();
        if (path.isEmpty) continue;
        final file = File(path);
        if (!file.existsSync()) continue;
        final name = _fileBasename(path);
        final ext = _fileExtension(name);
        final imageMime = _imageContentType(ext);
        final size = file.lengthSync();
        if (imageMime != null) {
          images.add(
            InsightPickedImage(
              name: name,
              path: path,
              byteSize: size,
              contentType: imageMime,
            ),
          );
          attachedAny = true;
        } else if (size <= 512 * 1024) {
          try {
            final bytes = await file.readAsBytes();
            if (!bytes.contains(0)) {
              final text = utf8.decode(bytes);
              if (text.trim().isNotEmpty) {
                controller.attachText(text, name: name);
                attachedAny = true;
              }
            }
          } catch (_) {
            // Skip unreadable / non-UTF-8 binary files.
          }
        }
      }
      if (images.isNotEmpty) {
        controller.queueImages(images);
      }
      return attachedAny;
    }

    /// Handles files dropped onto the chat pane, matching Solian and MaidKit.
    Future<void> handleDroppedFiles(DropDoneDetails details) async {
      draggingOver.value = false;
      if (chat.busy || details.files.isEmpty) return;
      if (kIsWeb) {
        for (final item in details.files) {
          final bytes = await item.readAsBytes();
          if (bytes.length <= 512 * 1024 && !bytes.contains(0)) {
            try {
              final text = utf8.decode(bytes);
              if (text.trim().isNotEmpty) {
                controller.attachText(text, name: item.name);
              }
            } catch (_) {}
          }
        }
        return;
      }

      final paths = <String>[];
      for (final item in details.files) {
        if (item.path.isNotEmpty) paths.add(item.path);
      }
      if (paths.isNotEmpty) {
        await attachLocalFiles(paths);
      }
    }

    /// Pastes files, images, or text from the system clipboard (mirroring
    /// Solian's `chat_input.dart`). Copied files from Finder/Explorer become
    /// image or text attachments, copied screenshots become PNG attachments,
    /// and plain text inserts into the composer (or becomes a text attachment
    /// when long).
    Future<void> handleClipboardPaste() async {
      if (chat.busy) return;
      if (!kIsWeb) {
        try {
          final files = await Pasteboard.files();
          if (files.isNotEmpty && await attachLocalFiles(files)) {
            return;
          }
        } catch (_) {
          // Fall through if the platform pasteboard channel is unavailable.
        }

        try {
          final imageBytes = await Pasteboard.image;
          if (imageBytes != null && imageBytes.isNotEmpty) {
            final stamp = DateTime.now().millisecondsSinceEpoch;
            final name = 'pasted_image_$stamp.png';
            final tempFile = File('${Directory.systemTemp.path}/$name');
            await tempFile.writeAsBytes(imageBytes, flush: true);
            controller.queueImages([
              InsightPickedImage(
                name: name,
                path: tempFile.path,
                byteSize: imageBytes.length,
                contentType: 'image/png',
              ),
            ]);
            return;
          }
        } catch (_) {
          // Fall through to plain text paste.
        }
      }

      try {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final pasted = data?.text;
        if (pasted == null || pasted.isEmpty) return;
        if (pasted.length >= kPasteTextAttachmentChars) {
          controller.attachText(pasted);
          return;
        }
        final current = inputController.text;
        final selection = inputController.selection;
        final start = selection.isValid
            ? selection.start.clamp(0, current.length)
            : current.length;
        final end = selection.isValid
            ? selection.end.clamp(0, current.length)
            : current.length;
        final next = current.replaceRange(start, end, pasted);
        lastInput.value = next;
        inputController.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: start + pasted.length),
        );
      } catch (_) {
        // Ignore clipboard read failures.
      }
    }

    useEffect(() {
      focusNode.onKeyEvent = (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final isPaste = event.logicalKey == LogicalKeyboardKey.keyV;
        final isModifier =
            HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed;
        if (isPaste && isModifier) {
          unawaited(handleClipboardPaste());
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      };
      return () => focusNode.onKeyEvent = null;
    }, [focusNode, chat.busy]);

    /// A block pasted whole into the field becomes an attachment instead: the
    /// composer keeps the message, the document keeps the document — and stays
    /// editable, since the text has not left this device yet.
    void handleInputChanged(String value) {
      final previous = lastInput.value;
      lastInput.value = value;
      if (restoringInput.value) {
        restoringInput.value = false;
        return;
      }
      final inserted = _insertedBlock(previous, value);
      if (inserted == null ||
          inserted.text.length < kPasteTextAttachmentChars) {
        return;
      }
      restoringInput.value = true;
      inputController.value = TextEditingValue(
        text: previous,
        selection: TextSelection.collapsed(offset: inserted.start),
      );
      controller.attachText(inserted.text);
    }

    Future<void> editTextAttachment(int index) async {
      if (index < 0 || index >= chat.pendingAttachments.length) return;
      final attachment = chat.pendingAttachments[index];
      if (!attachment.isText) return;
      final edited = await showAppSheet<String>(
        context,
        title: attachment.name.trim().isEmpty
            ? 'textAttachment'.tr()
            : attachment.name,
        heightFactor: 0.75,
        scrollable: false,
        builder: (_) => _TextAttachmentSheet(text: attachment.text ?? ''),
      );
      if (edited == null || !context.mounted) return;
      controller.updatePendingText(index, edited);
    }

    /// Picks images and hands them to the queue, which uploads them and reports
    /// on each tile as it goes. Nothing here waits for the network: the reader
    /// sees the files they chose, and a second pick joins the first.
    Future<void> pickAttachments() async {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      if (picked.isEmpty || !context.mounted) return;
      controller.queueImages([
        for (final file in picked)
          if (file.path case final path?)
            InsightPickedImage(
              name: file.name,
              path: path,
              byteSize: file.lengthSync(),
              contentType: _imageContentType(file.extension),
            ),
      ]);
    }

    /// Opens the attach sheet and carries out what it hands back: a file the
    /// drive already holds is linked by id, and nothing leaves this device; the
    /// reader's own device is a pick, which uploads as it always has.
    Future<void> attach() async {
      final selection = await showModalBottomSheet<_AttachSelection>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) =>
            _AttachmentSheet(onClose: () => Navigator.of(sheetContext).pop()),
      );
      if (selection == null || !context.mounted) return;
      final file = selection.file;
      if (file == null) {
        await pickAttachments();
        return;
      }
      controller.linkCloudFile(fileId: file.id, name: file.displayName);
    }

    /// Opens the agent switcher: the header is the bot's contact card.
    Future<void> openAgentSheet() async {
      if (agents.isEmpty) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) {
          final sheetScheme = Theme.of(sheetContext).colorScheme;
          return SheetScaffold(
            titleText: 'agents'.tr(),
            onClose: () => Navigator.of(sheetContext).pop(),
            child: ScrollEdgeFade(
              builder: (context, scrollController) => ListView(
                controller: scrollController,
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  SolSpace.sm,
                  0,
                  SolSpace.sm,
                  SolSpace.sm,
                ),
                children: [
                  for (final agent in agents)
                    ListTile(
                      enabled: !chat.busy,
                      selected: agent.id == agentId,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: SolSpace.md,
                        vertical: SolSpace.xs,
                      ),
                      leading: AgentAvatar(
                        size: 36,
                        agentId: agent.id,
                        busy: chat.busy && agent.id == agentId,
                        ringColor: sheetScheme.surfaceContainerLow,
                      ),
                      title: Text(
                        agent.name.trim().isEmpty
                            ? 'unnamedAgent'.tr()
                            : agent.name.trim(),
                        style: theme.textTheme.titleSmall,
                      ),
                      subtitle: (agent.description?.trim() ?? '').isEmpty
                          ? null
                          : Text(
                              agent.description!.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: agent.id == agentId
                          ? Icon(
                              Symbols.check_circle_rounded,
                              color: sheetScheme.primary,
                            )
                          : null,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        if (agent.id != agentId) {
                          controller.selectAgent(agent.id);
                        }
                      },
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    void selectAgent(String nextAgentId, {bool openChat = false}) {
      if (nextAgentId != agentId) {
        controller.selectAgent(nextAgentId);
      } else {
        controller.openMainConversation(nextAgentId);
      }
      if (openChat) mobileShowingChat.value = true;
    }

    void selectConversation(String id, {bool openChat = false}) {
      controller.openConversation(id);
      if (openChat) mobileShowingChat.value = true;
    }

    void startNewConversation({bool openChat = false}) {
      if (chat.busy) return;
      controller.newConversation();
      if (openChat) mobileShowingChat.value = true;
    }

    void openSettings() {
      context.router.push(const SettingsRoute());
    }

    Future<void> openInboxSheet() async {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => InboxSheet(
          onOpenConversation: (id) {
            Navigator.of(sheetContext).maybePop();
            selectConversation(id, openChat: !isWide);
          },
        ),
      );
    }

    if (unauthorized) {
      return Scaffold(
        appBar: AppBar(
          title: Text('appNameSnya'.tr()),
          actions: [
            IconButton(
              tooltip: 'settings'.tr(),
              onPressed: openSettings,
              icon: const Icon(Symbols.tune_rounded),
            ),
            const Gap(4),
          ],
        ),
        body: _UnauthorizedState(
          // Without a session, what ended is the session; the refusal copy
          // belongs to one that is still there and was turned away.
          signedOut: authStatus != SolarAuthStatus.signedIn,
          agentName: agentName,
          // A refusal that does not hold is the reader's to dismiss; without a
          // session there is nothing here to retry.
          onRetry: chat.unauthorized ? controller.clearUnauthorized : null,
        ),
      );
    }

    final chatSurfaceColor = isWide
        ? scheme.surfaceContainerLowest
        : scheme.surface;

    final subtitle = headerSubtitle();
    final hasRunOverride = activeReasoning != null || selectedModel.isNotEmpty;

    final agentIdentity = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AgentAvatar(
            size: 34,
            agentId: agentId,
            busy: chat.busy,
            ringColor: chatSurfaceColor,
          ),
          const Gap(10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        agentName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (!isWide && agents.length > 1) ...[
                      const Gap(2),
                      Icon(
                        Symbols.expand_more_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: chat.busy
                          ? scheme.primary
                          : scheme.onSurfaceVariant.withValues(
                              alpha: hasRunOverride ? 0.9 : 0.75,
                            ),
                      letterSpacing: 0.15,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    final chatPane = Scaffold(
      backgroundColor: chatSurfaceColor,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: isWide
            ? null
            : IconButton(
                tooltip: 'back'.tr(),
                onPressed: () => mobileShowingChat.value = false,
                icon: const Icon(Symbols.arrow_back_rounded),
              ),
        titleSpacing: isWide ? SolSpace.lg : SolSpace.xs,
        title: isWide
            ? InkWell(
                borderRadius: BorderRadius.circular(SolRadius.md),
                onTap: openRunSettingsSheet,
                child: agentIdentity,
              )
            : (agents.isEmpty
                  ? agentIdentity
                  : InkWell(
                      borderRadius: BorderRadius.circular(SolRadius.md),
                      onTap: openAgentSheet,
                      child: agentIdentity,
                    )),
        actions: [
          IconButton(
            tooltip: 'modelAndReasoning'.tr(),
            onPressed: openRunSettingsSheet,
            icon: Icon(
              Symbols.psychology_rounded,
              size: 20,
              color: hasRunOverride
                  ? scheme.onSurface
                  : scheme.onSurfaceVariant.withValues(alpha: 0.72),
            ),
          ),
          IconButton(
            tooltip: 'newChat'.tr(),
            onPressed: chat.busy ? null : startNewConversation,
            icon: const Icon(Symbols.edit_square_rounded),
          ),
          const Gap(4),
        ],
      ),
      body: DropTarget(
        onDragEntered: (_) {
          if (!chat.busy) draggingOver.value = true;
        },
        onDragExited: (_) => draggingOver.value = false,
        onDragDone: handleDroppedFiles,
        child: Column(
          children: [
            _AnimatedSlot(
              visible: chat.error != null,
              child: chat.error != null
                  ? _ErrorBanner(
                      message: chat.error!,
                      onDismiss: controller.dismissError,
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: _InsightThread(
                bubbles: chat.bubbles,
                agentId: agentId,
                agentName: agentName,
                agentDescription: agentDescription,
                surfaceColor: chatSurfaceColor,
                loading: chat.loadingConversation,
                busy: chat.busy,
                showUsage: showAdvancedDiagnostics,
                conversationId: chat.conversationId,
                conversationUsage: conversationUsage,
                onToggleTrace: controller.toggleTrace,
                onOpenContext: chat.conversationId == null
                    ? null
                    : () => _showContextDialog(
                        context,
                        ref,
                        chat.conversationId!,
                      ),
                onForkFromMessage: chat.conversationId == null || chat.busy
                    ? null
                    : (messageId) =>
                          unawaited(runForkCommand(upToMessageId: messageId)),
              ),
            ),
            _AnimatedSlot(
              visible:
                  chat.pendingQuestion != null ||
                  chat.pendingApproval != null ||
                  chat.pendingContinue != null,
              child:
                  (chat.pendingQuestion != null ||
                      chat.pendingApproval != null ||
                      chat.pendingContinue != null)
                  ? _RunInputPrompt(
                      question: chat.pendingQuestion,
                      approval: chat.pendingApproval,
                      pendingContinue: chat.pendingContinue,
                      onAnswer: controller.answerPendingQuestion,
                      onDecision: controller.decidePendingApproval,
                      onContinue: controller.continuePendingRun,
                    )
                  : const SizedBox.shrink(),
            ),
            _Composer(
              controller: inputController,
              focusNode: focusNode,
              attachments: chat.pendingAttachments,
              busy: chat.busy || commandRunning.value,
              highlight: draggingOver.value,
              enterToSend: enterToSend,
              hasActiveConversation: chat.conversationId != null,
              onSend: handleSend,
              onStop: controller.stop,
              onSlashCommand: handleSlashCommandSelect,
              onInputChanged: handleInputChanged,
              onAttach: attach,
              onEditAttachment: chat.busy ? null : editTextAttachment,
              onRemoveAttachment: chat.busy
                  ? null
                  : controller.removePendingAttachment,
              onRetryAttachment: chat.busy ? null : controller.retryAttachment,
            ),
          ],
        ),
      ),
    );

    if (isWide) {
      // Solian ChatScreen split: resizable sidebar on the page paper beside a
      // rounded elevated chat card.
      return Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: SolSpace.xs),
                child: ConversationSidebar(
                  agents: agents,
                  activeAgentId: agentId,
                  activeConversationId: chat.conversationId,
                  busy: chat.busy,
                  onSelectAgent: (id) => selectAgent(id),
                  onSelectConversation: (id) => selectConversation(id),
                  onNewConversation: startNewConversation,
                  onOpenInbox: openInboxSheet,
                  onOpenSettings: openSettings,
                ),
              ),
              const Gap(SolSpace.xs),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: SolSpace.sm,
                    right: SolSpace.sm,
                  ),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(SolRadius.card),
                      topRight: Radius.circular(SolRadius.card),
                    ),
                    child: Material(
                      color: scheme.surfaceContainerLowest,
                      child: chatPane,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Narrow / mobile layout: Grok Bot-style first page with agents and
    // conversations, pushing into the active chat with native back navigation.
    return PopScope(
      canPop: !mobileShowingChat.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mobileShowingChat.value) {
          mobileShowingChat.value = false;
        }
      },
      child: Navigator(
        pages: [
          MaterialPage<void>(
            key: const ValueKey('conversation-hub'),
            child: ConversationHubPage(
              agents: agents,
              activeAgentId: agentId,
              activeConversationId: chat.conversationId,
              busy: chat.busy,
              onSelectAgent: (id) => selectAgent(id, openChat: true),
              onSelectConversation: (id) =>
                  selectConversation(id, openChat: true),
              onNewConversation: () => startNewConversation(openChat: true),
              onOpenInbox: openInboxSheet,
              onOpenSettings: openSettings,
            ),
          ),
          if (mobileShowingChat.value)
            MaterialPage<void>(
              key: const ValueKey('conversation-chat'),
              child: chatPane,
            ),
        ],
        onDidRemovePage: (page) {
          if (page.key == const ValueKey('conversation-chat') &&
              mobileShowingChat.value) {
            mobileShowingChat.value = false;
          }
        },
      ),
    );
  }
}

String _agentLabel(List<SnPersonalityAgent> agents, String? agentId) {
  if (agentId == null) return 'conversation'.tr();
  for (final agent in agents) {
    if (agent.id != agentId) continue;
    final name = agent.name.trim();
    return name.isEmpty ? 'unnamedAgent'.tr() : name;
  }
  return 'conversation'.tr();
}

String? _agentDescription(List<SnPersonalityAgent> agents, String? agentId) {
  if (agentId == null) return null;
  for (final agent in agents) {
    if (agent.id != agentId) continue;
    final description = agent.description?.trim() ?? '';
    return description.isEmpty ? null : description;
  }
  return null;
}

/// Sits above the composer while the open run waits for this caller: either an
/// `ask_user` form or a node-tool approval card. Answered inline so the turn
/// stays where the reader started it; the inbox sheet reaches the same jobs
/// when the conversation is closed.
class _RunInputPrompt extends StatelessWidget {
  const _RunInputPrompt({
    required this.question,
    required this.approval,
    required this.pendingContinue,
    required this.onAnswer,
    required this.onDecision,
    required this.onContinue,
  });

  final InsightPendingQuestion? question;
  final InsightPendingApproval? approval;
  final InsightPendingContinue? pendingContinue;
  final Future<void> Function(List<SnAskUserAnswer> answers) onAnswer;
  final Future<void> Function(bool approved) onDecision;
  final Future<void> Function() onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pendingQuestion = question;
    final pendingApproval = approval;
    final pausedRun = pendingContinue;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.lg,
        SolSpace.sm,
        SolSpace.lg,
        SolSpace.xs,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(SolRadius.card),
            child: Padding(
              padding: const EdgeInsets.all(SolSpace.lg),
              child: pendingQuestion != null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Symbols.help_rounded,
                              size: 18,
                              color: scheme.primary,
                            ),
                            const Gap(8),
                            Expanded(
                              child: Text(
                                'agentAsking'.tr(),
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const Gap(10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 280),
                          child: ScrollEdgeFade(
                            builder: (context, scrollController) =>
                                SingleChildScrollView(
                                  controller: scrollController,
                                  child: AskUserForm(
                                    questions: pendingQuestion.questions,
                                    onSubmit: onAnswer,
                                  ),
                                ),
                          ),
                        ),
                      ],
                    )
                  : pendingApproval != null
                  ? _ApprovalCard(
                      approval: pendingApproval,
                      onDecision: onDecision,
                    )
                  : pausedRun != null
                  ? _ContinueRunCard(pending: pausedRun, onContinue: onContinue)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovalCard extends StatelessWidget {
  const _ApprovalCard({required this.approval, required this.onDecision});

  final InsightPendingApproval approval;
  final Future<void> Function(bool approved) onDecision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    String args = '';
    if (approval.arguments.isNotEmpty) {
      try {
        args = const JsonEncoder.withIndent('  ').convert(approval.arguments);
      } catch (_) {
        args = approval.arguments.toString();
      }
      if (args.length > 1200) args = '${args.substring(0, 1200)}…';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Symbols.verified_user_rounded,
              size: 18,
              color: scheme.primary,
            ),
            const Gap(8),
            Expanded(
              child: Text(
                'toolApprovalRequired'.tr(),
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
        const Gap(6),
        if (approval.name.isNotEmpty)
          Text(
            'toolLabel'.tr(namedArgs: {'tool': approval.name}),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        if (approval.reason.isNotEmpty)
          Text(approval.reason, style: theme.textTheme.bodySmall),
        if (args.isNotEmpty) ...[
          const Gap(6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120),
            child: ScrollEdgeFade(
              builder: (context, scrollController) => SingleChildScrollView(
                controller: scrollController,
                child: Text(
                  args,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: SnyaFonts.mono,
                  ),
                ),
              ),
            ),
          ),
        ],
        const Gap(10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => onDecision(false),
              child: Text('deny'.tr()),
            ),
            const Gap(8),
            FilledButton(
              onPressed: () => onDecision(true),
              child: Text('approve'.tr()),
            ),
          ],
        ),
      ],
    );
  }
}

class _ContinueRunCard extends StatefulWidget {
  const _ContinueRunCard({required this.pending, required this.onContinue});

  final InsightPendingContinue pending;
  final Future<void> Function() onContinue;

  @override
  State<_ContinueRunCard> createState() => _ContinueRunCardState();
}

class _ContinueRunCardState extends State<_ContinueRunCard> {
  bool _submitting = false;

  Future<void> _continue() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onContinue();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = widget.pending.message.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Symbols.stop_circle_rounded, size: 18, color: scheme.primary),
            const Gap(8),
            Expanded(
              child: Text('runPaused'.tr(), style: theme.textTheme.titleSmall),
            ),
          ],
        ),
        const Gap(6),
        Text(
          message.isNotEmpty ? message : 'runPausedDescription'.tr(),
          style: theme.textTheme.bodySmall,
        ),
        const Gap(10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: _submitting ? null : _continue,
            icon: const Icon(Symbols.play_arrow_rounded, size: 18),
            label: Text('continueRun'.tr()),
          ),
        ),
      ],
    );
  }
}

/// Left inset that aligns thread rows with the assistant's reading column.
const double _kThreadInset = 8;

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.lg,
        SolSpace.sm,
        SolSpace.lg,
        SolSpace.xs,
      ),
      child: Material(
        color: scheme.errorContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SolRadius.md),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: SolSpace.lg, right: SolSpace.xs),
          child: Row(
            children: [
              Icon(
                Symbols.error_rounded,
                size: 18,
                color: scheme.onErrorContainer,
              ),
              const Gap(8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'close'.tr(),
                iconSize: 16,
                onPressed: onDismiss,
                icon: Icon(
                  Symbols.close_rounded,
                  color: scheme.onErrorContainer,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The chat's unauthorized status: what stands in the thread's place when
/// Solar Network will not answer for this session.
///
/// It takes the composer with it — there is nothing to send until the account
/// is signed in again — and carries the sign-in itself, so an expired session
/// costs the reader the turn they were on rather than the whole screen.
class _UnauthorizedState extends StatelessWidget {
  const _UnauthorizedState({
    required this.signedOut,
    required this.agentName,
    this.onRetry,
  });

  /// Whether there is no session at all, as opposed to one the server refused.
  final bool signedOut;

  /// The companion the conversation was with, for the copy.
  final String agentName;

  /// Dismisses the status when the refusal did not hold. Null when there is no
  /// session to retry with.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: ScrollEdgeFade(
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  Symbols.lock_rounded,
                  size: 44,
                  color: scheme.onSurfaceVariant,
                ),
                const Gap(12),
                Text(
                  'unauthorized'.tr(),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                const Gap(6),
                Text(
                  signedOut
                      ? 'sessionEndedSignInToTalk'.tr(
                          namedArgs: {'name': agentName},
                        )
                      : 'solarNetworkRefusedSignInAgain'.tr(
                          namedArgs: {'name': agentName},
                        ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SolarSignInPanel(),
                if (onRetry != null) ...[
                  const Gap(8),
                  TextButton(onPressed: onRetry, child: Text('tryAgain'.tr())),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InsightThread extends StatelessWidget {
  const _InsightThread({
    required this.bubbles,
    required this.agentId,
    required this.agentName,
    required this.agentDescription,
    required this.surfaceColor,
    required this.loading,
    required this.busy,
    required this.showUsage,
    required this.onToggleTrace,
    this.conversationId,
    this.conversationUsage,
    this.onOpenContext,
    this.onForkFromMessage,
  });

  final List<InsightBubble> bubbles;
  final String? agentId;
  final String agentName;
  final String? agentDescription;
  final Color surfaceColor;

  /// The main thread is being resolved and replayed; the welcome card waits.
  final bool loading;

  /// A turn is in flight: its rows are already streaming in, and the
  /// indicator below them holds the assistant's slot until the turn ends.
  final bool busy;

  /// Advanced setting: show per-turn token/context diagnostics below bubbles.
  final bool showUsage;
  final String? conversationId;
  final SnConversationUsage? conversationUsage;
  final void Function(int index) onToggleTrace;
  final VoidCallback? onOpenContext;
  final void Function(String messageId)? onForkFromMessage;

  static bool _isChatBubble(InsightBubble bubble) =>
      bubble.kind == InsightBubbleKind.user ||
      bubble.kind == InsightBubbleKind.assistant;

  static bool _needsDivider(DateTime previous, DateTime next) =>
      previous.year != next.year ||
      previous.month != next.month ||
      previous.day != next.day ||
      next.difference(previous).abs() >= const Duration(minutes: 5);

  @override
  Widget build(BuildContext context) {
    if (bubbles.isEmpty) {
      if (loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return _WelcomeState(
        agentId: agentId,
        agentName: agentName,
        agentDescription: agentDescription,
        surfaceColor: surfaceColor,
      );
    }

    // Consecutive bubbles of one sender connect into a unit, and a quiet clock
    // chip divides runs of conversation separated in time — the geometry
    // Solian's chat page gives its bubbles. Consecutive thinking and tool rows
    // between messages fold into a single MaidKit-style collapsible activity
    // group when two or more run back-to-back.
    final entries = <_ChatEntry>[];
    final startsGroup = List<bool>.filled(bubbles.length, true);
    final endsGroup = List<bool>.filled(bubbles.length, true);
    final pendingActivity = <int>[];
    DateTime? lastStamp;

    void flushActivity() {
      if (pendingActivity.isEmpty) return;
      if (pendingActivity.length == 1) {
        entries.add(_ChatEntry.bubble(pendingActivity.single));
      } else {
        entries.add(_ChatEntry.activity(List.of(pendingActivity)));
      }
      pendingActivity.clear();
    }

    for (var i = 0; i < bubbles.length; i++) {
      final bubble = bubbles[i];
      final chat = _isChatBubble(bubble);
      if (!chat) {
        pendingActivity.add(i);
        continue;
      }
      flushActivity();
      var divider = false;
      final stamp = bubble.time;
      if (stamp != null) {
        final previous = lastStamp;
        if (previous == null || _needsDivider(previous, stamp)) {
          entries.add(_ChatEntry.time(stamp));
          divider = true;
        }
        lastStamp = stamp;
      }
      final sameAsAbove =
          !divider && i > 0 && bubbles[i - 1].kind == bubble.kind;
      startsGroup[i] = !sameAsAbove;
      if (sameAsAbove) endsGroup[i - 1] = false;
      entries.add(_ChatEntry.bubble(i));
    }
    flushActivity();

    var lastAssistantIndex = -1;
    var lastChatBubbleIndex = -1;
    for (var i = bubbles.length - 1; i >= 0; i--) {
      if (lastChatBubbleIndex < 0 && _isChatBubble(bubbles[i])) {
        lastChatBubbleIndex = i;
      }
      if (lastAssistantIndex < 0 &&
          bubbles[i].kind == InsightBubbleKind.assistant) {
        lastAssistantIndex = i;
      }
      if (lastChatBubbleIndex >= 0 && lastAssistantIndex >= 0) break;
    }

    // Only show the standalone waiting indicator when we are busy and not
    // already streaming text into the latest assistant bubble — otherwise the
    // user sees duplicate waiting indicators at the same time.
    final lastIsStreamingAssistant =
        busy &&
        bubbles.isNotEmpty &&
        bubbles.last.kind == InsightBubbleKind.assistant &&
        bubbles.last.streaming;
    final showTurnIndicator = busy && !lastIsStreamingAssistant;

    final itemCount = entries.length + (showTurnIndicator ? 1 : 0);
    final itemKeys = List<Key>.generate(itemCount, (listIndex) {
      if (showTurnIndicator && listIndex == 0) {
        return const ValueKey('turn-indicator');
      }
      final entryIndex =
          entries.length - 1 - (showTurnIndicator ? listIndex - 1 : listIndex);
      final entry = entries[entryIndex];
      if (entry.time != null) {
        return ValueKey(
          'time-$entryIndex-${entry.time!.millisecondsSinceEpoch}',
        );
      }
      if (entry.activityIndices != null) {
        return ValueKey('activity-${entry.activityIndices!.first}');
      }
      final bubbleIndex = entry.index;
      return ValueKey('bubble-$bubbleIndex-${bubbles[bubbleIndex].kind.name}');
    });
    final keyToIndex = <Key, int>{
      for (var i = 0; i < itemKeys.length; i++) itemKeys[i]: i,
    };

    // Reversed: the newest row sits at the bottom edge, so a growing streamed
    // reply stays in view without fighting the reader's scroll position. The
    // turn indicator is that newest row while a turn waits for the next reply.
    return ScrollEdgeFade(
      builder: (context, scrollController) => ListView.builder(
        controller: scrollController,
        reverse: true,
        padding: const EdgeInsets.fromLTRB(
          SolSpace.lg,
          SolSpace.lg,
          SolSpace.lg,
          SolSpace.sm,
        ),
        itemCount: itemCount,
        findChildIndexCallback: (key) => keyToIndex[key],
        itemBuilder: (context, index) {
          final itemKey = itemKeys[index];
          final Widget row;
          if (showTurnIndicator && index == 0) {
            row = const _BubbleReveal(child: _TurnIndicator());
          } else {
            final entry =
                entries[entries.length -
                    1 -
                    (showTurnIndicator ? index - 1 : index)];
            if (entry.time != null) {
              row = _TimeDivider(time: entry.time!);
            } else if (entry.activityIndices != null) {
              final indices = entry.activityIndices!;
              row = _BubbleReveal(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      left: _kThreadInset,
                      top: SolSpace.xs,
                      bottom: SolSpace.xs,
                    ),
                    child: _ActivityGroup(
                      conversationId: conversationId,
                      indices: indices,
                      bubbles: bubbles,
                      onToggleTrace: onToggleTrace,
                    ),
                  ),
                ),
              );
            } else {
              final bubbleIndex = entry.index;
              final bubble = bubbles[bubbleIndex];
              final isStreamingActive =
                  busy && bubbleIndex == bubbles.length - 1 && bubble.streaming;
              row = _BubbleReveal(
                child: _BubbleRow(
                  bubble: bubble,
                  agentId: agentId,
                  surfaceColor: surfaceColor,
                  isStreamingActive: isStreamingActive,
                  showUsage: showUsage,
                  conversationUsage:
                      !busy &&
                          bubbleIndex == lastAssistantIndex &&
                          lastAssistantIndex == lastChatBubbleIndex
                      ? conversationUsage
                      : null,
                  onOpenContext: onOpenContext,
                  onForkFromMessage: onForkFromMessage,
                  startsGroup: startsGroup[bubbleIndex],
                  endsGroup: endsGroup[bubbleIndex],
                  onToggleTrace: () => onToggleTrace(bubbleIndex),
                ),
              );
            }
          }
          return Align(
            key: itemKey,
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: row,
            ),
          );
        },
      ),
    );
  }
}

class _ChatEntry {
  const _ChatEntry.time(this.time) : index = -1, activityIndices = null;
  const _ChatEntry.bubble(this.index) : time = null, activityIndices = null;
  const _ChatEntry.activity(this.activityIndices) : index = -1, time = null;

  final int index;
  final DateTime? time;
  final List<int>? activityIndices;
}

class _TimeDivider extends StatelessWidget {
  const _TimeDivider({required this.time});

  final DateTime time;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: SolSpace.sm),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.md,
            vertical: SolSpace.xs + 2,
          ),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: SolRadius.pillRadius,
          ),
          child: Text(
            _formatClock(time),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    );
  }
}

String _formatClock(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  final hm = '${_two(local.hour)}:${_two(local.minute)}';
  if (local.year == now.year &&
      local.month == now.month &&
      local.day == now.day) {
    return hm;
  }
  return '${local.month}/${local.day} $hm';
}

/// Corner geometry of the user's message bubble, mirroring Solian's
/// `MessageBubbleShape` onto the right side of the timeline: free corners keep
/// the radius, and the corners where consecutive bubbles of one sender meet
/// square off so the run reads as one connected unit.
class _ChatBubbleShape {
  const _ChatBubbleShape({
    this.connectsAbove = false,
    this.connectsBelow = false,
  });

  static const double _radius = SolRadius.md;

  final bool connectsAbove;
  final bool connectsBelow;

  BorderRadius get borderRadius {
    final free = Radius.circular(_radius);
    return BorderRadius.only(
      topLeft: free,
      bottomLeft: free,
      topRight: Radius.circular(connectsAbove ? 0 : _radius),
      bottomRight: Radius.circular(connectsBelow ? 0 : _radius),
    );
  }
}

/// The chat's welcome card: the bot's own face is the hero, with who it is and
/// where to begin. Shown while the main conversation has no messages yet.
class _WelcomeState extends StatelessWidget {
  const _WelcomeState({
    required this.agentId,
    required this.agentName,
    required this.surfaceColor,
    this.agentDescription,
  });

  final String? agentId;
  final String agentName;
  final Color surfaceColor;
  final String? agentDescription;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final description = agentDescription?.trim();
    return Center(
      child: ScrollEdgeFade(
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.all(SolSpace.xxxl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AgentAvatar(
                  size: 76,
                  agentId: agentId,
                  mood: AgentAvatarMood.happy,
                  busy: false,
                  ringColor: surfaceColor,
                  showPresence: false,
                ),
                const Gap(SolSpace.lg),
                Text(
                  agentName,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
                const Gap(SolSpace.sm),
                Text(
                  description != null && description.isNotEmpty
                      ? description
                      : 'sendMessageToStart'.tr(namedArgs: {'name': agentName}),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BubbleRow extends StatelessWidget {
  const _BubbleRow({
    required this.bubble,
    required this.agentId,
    required this.surfaceColor,
    required this.isStreamingActive,
    required this.showUsage,
    required this.startsGroup,
    required this.endsGroup,
    required this.onToggleTrace,
    this.conversationUsage,
    this.onOpenContext,
    this.onForkFromMessage,
  });

  final InsightBubble bubble;
  final String? agentId;
  final Color surfaceColor;
  final bool isStreamingActive;
  final bool showUsage;
  final SnConversationUsage? conversationUsage;
  final VoidCallback? onOpenContext;
  final void Function(String messageId)? onForkFromMessage;
  final bool startsGroup;
  final bool endsGroup;
  final VoidCallback onToggleTrace;

  @override
  Widget build(BuildContext context) {
    switch (bubble.kind) {
      case InsightBubbleKind.user:
        return _UserBubble(
          bubble: bubble,
          startsGroup: startsGroup,
          endsGroup: endsGroup,
          onForkFromMessage: onForkFromMessage,
        );
      case InsightBubbleKind.assistant:
        return _AssistantBubble(
          bubble: bubble,
          agentId: agentId,
          surfaceColor: surfaceColor,
          isStreamingActive: isStreamingActive,
          showUsage: showUsage,
          conversationUsage: conversationUsage,
          onOpenContext: onOpenContext,
          onForkFromMessage: onForkFromMessage,
          startsGroup: startsGroup,
          endsGroup: endsGroup,
        );
      case InsightBubbleKind.thinking:
        return Padding(
          padding: const EdgeInsets.only(left: _kThreadInset),
          child: _TraceRow(bubble: bubble, onToggle: onToggleTrace),
        );
      case InsightBubbleKind.tool:
        return Padding(
          padding: const EdgeInsets.only(left: _kThreadInset),
          child: _ToolTraceRow(bubble: bubble, onToggle: onToggleTrace),
        );
    }
  }
}

/// The [Hero] tags pictures travel under, split by the surface they were
/// tapped on: the same attachment can sit on the composer's strip and in the
/// sent bubble within one frame, and tags have to stay unique per route.
const String _kStripSurface = 'strip';
const String _kBubbleSurface = 'sent';

/// The pictures of [attachments] a lightbox can show, in the order they ride
/// the turn, each pinned to the tag its thumbnail carries.
///
/// A picture is read from the file on this device while the device still has
/// it, and from the drive otherwise — the same choice the tile makes, made
/// again here so the viewer opens on the bytes the reader was looking at. An
/// attachment with neither is left out: an upload that has not come back has
/// nothing to show yet.
List<MediaLightboxItem> _lightboxImages(
  List<InsightAttachment> attachments, {
  required String surface,
  required String? token,
  required String driveBaseUrl,
}) {
  final bearer = token?.trim() ?? '';
  final items = <MediaLightboxItem>[];
  for (final attachment in attachments) {
    if (attachment.isText) continue;
    final path = attachment.localPath?.trim() ?? '';
    final fileId = attachment.fileId?.trim() ?? '';
    final ImageProvider? provider;
    if (path.isNotEmpty && !kIsWeb && File(path).existsSync()) {
      provider = FileImage(File(path));
    } else if (fileId.isNotEmpty && bearer.isNotEmpty) {
      provider = NetworkImage(
        PersonalityCoreService.driveFileUrl(driveBaseUrl, fileId),
        headers: {'Authorization': 'Bearer $bearer'},
      );
    } else {
      provider = null;
    }
    if (provider == null) continue;
    items.add(
      MediaLightboxItem(
        provider: provider,
        name: attachment.name,
        heroTag: '$surface:${attachment.id}',
      ),
    );
  }
  return items;
}

/// Opens [attachments] in the lightbox at the picture [attachmentId] names,
/// growing out of the thumbnail carrying that surface's tag.
void _openAttachmentLightbox(
  BuildContext context,
  WidgetRef ref, {
  required List<InsightAttachment> attachments,
  required String surface,
  required int attachmentId,
}) {
  final items = _lightboxImages(
    attachments,
    surface: surface,
    token: ref.read(solarAccessTokenProvider).value,
    driveBaseUrl: ref.read(personalityDriveBaseUrlProvider),
  );
  final index = items.indexWhere(
    (item) => item.heroTag == '$surface:$attachmentId',
  );
  if (index < 0) return;
  showMediaLightbox(context, items: items, initialIndex: index);
}

/// User turn, rendered like an outgoing message bubble from Solian's chat.
class _UserBubble extends ConsumerWidget {
  const _UserBubble({
    required this.bubble,
    required this.startsGroup,
    required this.endsGroup,
    this.onForkFromMessage,
  });

  /// The square a sent image is shown in — the same one the composer's strip
  /// uses, so a picture looks the same before and after it is sent.
  static const double _sentImageSize = 96;

  /// Solian's message rhythm: bubbles in a sender group sit 1px apart, while
  /// the group itself gets 5px of air on both sides.
  static const double _groupGap = 1;
  static const double _groupOuterGap = 5;

  final InsightBubble bubble;
  final bool startsGroup;
  final bool endsGroup;
  final void Function(String messageId)? onForkFromMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textColor = scheme.onPrimaryContainer;
    final shape = _ChatBubbleShape(
      connectsAbove: !startsGroup,
      connectsBelow: !endsGroup,
    );
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      height: 1.45,
      color: textColor,
    );
    final bubbleCard = Material(
      color: scheme.primaryContainer.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(borderRadius: shape.borderRadius),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        // Solian's bubble inset: the body is the message, so it sits close to
        // the container's edge.
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (bubble.attachments.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final attachment in bubble.attachments)
                    if (attachment.isText)
                      _TextAttachmentChip(attachment: attachment)
                    else
                      Tooltip(
                        message: attachment.name,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _openAttachmentLightbox(
                            context,
                            ref,
                            attachments: bubble.attachments,
                            surface: _kBubbleSurface,
                            attachmentId: attachment.id,
                          ),
                          child: SizedBox.square(
                            dimension: _sentImageSize,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(SolRadius.sm),
                              child: Hero(
                                tag: '$_kBubbleSurface:${attachment.id}',
                                child: _AttachmentPicture(
                                  attachment: attachment,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            if (bubble.text.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(
                  top: bubble.attachments.isEmpty ? 0 : SolSpace.sm,
                ),
                child: Text(bubble.text, style: bodyStyle),
              ),
          ],
        ),
      ),
    );
    final messageId = bubble.messageId;
    final canFork =
        messageId != null && messageId.isNotEmpty && onForkFromMessage != null;
    return Padding(
      padding: EdgeInsets.only(
        top: startsGroup ? _groupOuterGap : _groupGap,
        bottom: endsGroup ? _groupOuterGap : _groupGap,
      ),
      child: Align(
        alignment: Alignment.centerRight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: bubbleCard,
            ),
            if (canFork)
              Padding(
                padding: const EdgeInsets.only(top: SolSpace.xs),
                child: _ForkFromHereButton(
                  onPressed: () => onForkFromMessage!(messageId),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Assistant reply, rendered directly on the thread without a bubble.
///
/// The column is a reading measure: at 600 the prose runs to about seventy
/// characters a line, which is as wide as a reply can be read without losing
/// the line you were on. Code and tables have the sideways scroll the markdown
/// gives them, so nothing here needs to be wider.
class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({
    required this.bubble,
    required this.agentId,
    required this.surfaceColor,
    required this.isStreamingActive,
    required this.showUsage,
    required this.startsGroup,
    required this.endsGroup,
    this.conversationUsage,
    this.onOpenContext,
    this.onForkFromMessage,
  });

  final InsightBubble bubble;
  final String? agentId;
  final Color surfaceColor;
  final bool isStreamingActive;
  final bool showUsage;
  final SnConversationUsage? conversationUsage;
  final VoidCallback? onOpenContext;
  final void Function(String messageId)? onForkFromMessage;
  final bool startsGroup;
  final bool endsGroup;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final runUsage = bubble.usage;
    final convUsage = conversationUsage;
    final hasConvUsage =
        convUsage != null &&
        (convUsage.totalTokens > 0 ||
            convUsage.runs > 0 ||
            convUsage.peakContextUsedTokens != null);
    final showFooter =
        showUsage &&
        !isStreamingActive &&
        !bubble.streaming &&
        (runUsage != null || hasConvUsage);
    final messageId = bubble.messageId;
    final canFork =
        !isStreamingActive &&
        !bubble.streaming &&
        messageId != null &&
        messageId.isNotEmpty &&
        onForkFromMessage != null;

    return Padding(
      padding: EdgeInsets.only(
        top: startsGroup ? SolSpace.sm : 2,
        bottom: endsGroup ? SolSpace.sm : 2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Gap(_kThreadInset),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: AnimatedSize(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MessageMarkdown(text: bubble.text),
                        _AnimatedSlot(
                          visible: isStreamingActive,
                          child: const Padding(
                            padding: EdgeInsets.only(top: SolSpace.sm),
                            child: _StreamingPulse(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (showFooter || canFork)
                  Padding(
                    padding: const EdgeInsets.only(top: SolSpace.xs),
                    child: Wrap(
                      spacing: SolSpace.sm,
                      runSpacing: SolSpace.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (showFooter)
                          runUsage != null
                              ? _TurnUsageFooter(
                                  usage: runUsage,
                                  onTap: onOpenContext,
                                )
                              : _ContextStatus(
                                  usage: convUsage!,
                                  onTap: onOpenContext,
                                ),
                        if (canFork)
                          _ForkFromHereButton(
                            onPressed: () => onForkFromMessage!(messageId),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Quiet fork action beneath a turn, matching the diagnostics footer's tone.
class _ForkFromHereButton extends StatelessWidget {
  const _ForkFromHereButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.8);
    return InkWell(
      borderRadius: BorderRadius.circular(SolRadius.xs),
      onTap: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Symbols.fork_right_rounded, size: 13, color: color),
            const Gap(4),
            Text(
              'forkFromHere'.tr(),
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Quiet per-turn token, TTFT, cache, and cost readout shown beneath an
/// assistant bubble when the advanced diagnostics setting is enabled.
class _TurnUsageFooter extends StatelessWidget {
  const _TurnUsageFooter({required this.usage, this.onTap});

  final SnRunUsage usage;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final parts = <String>[];
    if (usage.contextUsedTokens != null &&
        usage.contextWindowTokens != null &&
        usage.contextWindowTokens! > 0) {
      parts.add(
        '${_formatTokens(usage.contextUsedTokens!)} / ${_formatTokens(usage.contextWindowTokens!)}',
      );
    } else if (usage.contextUsedTokens != null) {
      parts.add(
        'context'.tr(
          namedArgs: {'count': _formatTokens(usage.contextUsedTokens!)},
        ),
      );
    }
    if (usage.totalTokens > 0) {
      parts.add(
        'totalTokens'.tr(
          namedArgs: {'count': _formatTokens(usage.totalTokens)},
        ),
      );
    }
    final cacheHit = usage.effectiveCacheHitPercent;
    if (cacheHit != null && cacheHit > 0) {
      parts.add(
        'turnCacheHit'.tr(namedArgs: {'percent': '${cacheHit.round()}%'}),
      );
    }
    if (usage.ttftMs != null) {
      parts.add(
        'turnTtft'.tr(
          namedArgs: {'duration': _formatDurationMs(usage.ttftMs!)},
        ),
      );
    }
    if (usage.hasCost) {
      parts.add(_formatTurnCost(usage.costAmount!, usage.costCurrency ?? ''));
    }
    if (parts.isEmpty) return const SizedBox.shrink();

    final tooltipLines = <String>[];
    if (usage.inputTokens > 0 || usage.outputTokens > 0) {
      final inParts = <String>[_formatTokens(usage.inputTokens)];
      if (usage.cachedInputTokens > 0) {
        inParts.add(
          'cachedTokensShort'.tr(
            namedArgs: {'count': _formatTokens(usage.cachedInputTokens)},
          ),
        );
      }
      if (usage.cacheWriteTokens > 0) {
        inParts.add(
          'cacheWriteTokensShort'.tr(
            namedArgs: {'count': _formatTokens(usage.cacheWriteTokens)},
          ),
        );
      }
      final outParts = <String>[_formatTokens(usage.outputTokens)];
      if (usage.reasoningTokens > 0) {
        outParts.add(
          'reasoningTokensShort'.tr(
            namedArgs: {'count': _formatTokens(usage.reasoningTokens)},
          ),
        );
      }
      tooltipLines.add(
        '${'inputLabel'.tr()}: ${inParts.join(' · ')} · ${'outputLabel'.tr()}: ${outParts.join(' · ')}',
      );
    }
    if (usage.ttftMs != null || usage.durationMs != null) {
      final timing = <String>[];
      if (usage.ttftMs != null) {
        timing.add(
          'turnTtft'.tr(
            namedArgs: {'duration': _formatDurationMs(usage.ttftMs!)},
          ),
        );
      }
      if (usage.durationMs != null) {
        timing.add(
          'turnDuration'.tr(
            namedArgs: {'duration': _formatDurationMs(usage.durationMs!)},
          ),
        );
      }
      if (usage.rounds > 1) {
        timing.add('turnRounds'.tr(namedArgs: {'count': '${usage.rounds}'}));
      }
      tooltipLines.add(timing.join(' · '));
    }
    if (usage.hasCost) {
      tooltipLines.add(
        '${'turnCostLabel'.tr()}: ${_formatTurnCost(usage.costAmount!, usage.costCurrency ?? '')}',
      );
    }

    final label = Text(
      parts.join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        fontSize: 11,
        color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
      ),
    );
    Widget child = onTap == null
        ? label
        : InkWell(
            borderRadius: BorderRadius.circular(SolRadius.xs),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: label,
            ),
          );
    if (tooltipLines.isNotEmpty) {
      child = Tooltip(message: tooltipLines.join('\n'), child: child);
    }
    return child;
  }
}

String _formatDurationMs(int ms) {
  if (ms < 1000) return '${ms}ms';
  final seconds = ms / 1000.0;
  if (seconds < 10) return '${seconds.toStringAsFixed(2)}s';
  if (seconds < 60) return '${seconds.toStringAsFixed(1)}s';
  final mins = ms ~/ 60000;
  final rem = ((ms % 60000) / 1000.0).toStringAsFixed(0);
  return '${mins}m ${rem}s';
}

String _formatTurnCost(String rawAmount, String currency) {
  final parsed = double.tryParse(rawAmount.trim());
  String formatted;
  if (parsed == null) {
    formatted = rawAmount.trim();
  } else if (parsed >= 1) {
    formatted = _trimTrailingZeros(parsed.toStringAsFixed(2));
  } else if (parsed >= 0.01) {
    formatted = _trimTrailingZeros(parsed.toStringAsFixed(3));
  } else {
    formatted = _trimTrailingZeros(parsed.toStringAsFixed(4));
  }
  final unit = _localizeTurnCurrency(currency);
  return unit.isEmpty ? formatted : '$formatted $unit';
}

String _trimTrailingZeros(String value) {
  if (!value.contains('.')) return value;
  var out = value;
  while (out.endsWith('0')) {
    out = out.substring(0, out.length - 1);
  }
  if (out.endsWith('.')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

String _localizeTurnCurrency(String currency) {
  switch (currency.trim().toLowerCase()) {
    case 'golds':
      return 'currencyGolds'.tr();
    case 'points':
      return 'currencyPoints'.tr();
    case '':
      return 'currencyGolds'.tr();
    default:
      return currency.trim();
  }
}

String _formatShakeSummary(SnShakeConversationResult result) {
  if (result.shakenMessages <= 0) {
    return 'contextShakeEmpty'.tr();
  }
  if (result.estimatedTokensSaved > 0) {
    return 'contextShakenWithSavings'.tr(
      namedArgs: {
        'count': '${result.shakenMessages}',
        'saved': _formatTokens(result.estimatedTokensSaved),
        'before': _formatTokens(result.tokensBefore),
        'after': _formatTokens(result.tokensAfter),
      },
    );
  }
  return 'contextShakenCount'.tr(
    namedArgs: {'count': '${result.shakenMessages}'},
  );
}

String _formatCompactSummary(SnCompactConversationResult result) {
  if (result.compactedMessages <= 0) {
    return 'contextCompactEmpty'.tr();
  }
  if (result.estimatedTokensSaved > 0) {
    return 'contextCompactedWithSavings'.tr(
      namedArgs: {
        'count': '${result.compactedMessages}',
        'saved': _formatTokens(result.estimatedTokensSaved),
        'before': _formatTokens(result.tokensBefore),
        'after': _formatTokens(result.tokensAfter),
      },
    );
  }
  return 'contextCompactedCount'.tr(
    namedArgs: {'count': '${result.compactedMessages}'},
  );
}

/// Reveals a newly added timeline bubble with a short rise and fade, matching
/// MaidKit's `agent_timeline.dart` `_Reveal`.
class _BubbleReveal extends StatefulWidget {
  const _BubbleReveal({super.key, required this.child});

  final Widget child;

  @override
  State<_BubbleReveal> createState() => _BubbleRevealState();
}

class _BubbleRevealState extends State<_BubbleReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.04),
    end: Offset.zero,
  ).animate(_curve);

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// Smooth size + fade + vertical glide container for transient composer and
/// prompt slots, matching MaidKit's `maidagent_composer.dart` `_AnimatedSlot`.
class _AnimatedSlot extends StatelessWidget {
  const _AnimatedSlot({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final effectiveDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return AnimatedSize(
      duration: effectiveDuration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: visible
          ? TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: effectiveDuration,
              curve: Curves.easeOut,
              builder: (context, progress, child) => Opacity(
                opacity: progress,
                child: Transform.translate(
                  offset: Offset(0, 4 * (1 - progress)),
                  child: child,
                ),
              ),
              child: child,
            )
          : const SizedBox(width: double.infinity, height: 0),
    );
  }
}

/// A soft pulsing three-dot wave shown at the foot of a streaming assistant
/// bubble while chunks are actively arriving.
class _StreamingPulse extends StatefulWidget {
  const _StreamingPulse();

  @override
  State<_StreamingPulse> createState() => _StreamingPulseState();
}

class _StreamingPulseState extends State<_StreamingPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Builder(
                builder: (context) {
                  final phase = (_controller.value - i * 0.16) % 1.0;
                  final wave = phase < 0.5
                      ? Curves.easeOutCubic.transform(phase * 2)
                      : 1 - Curves.easeInCubic.transform((phase - 0.5) * 2);
                  return Transform.scale(
                    scale: 0.72 + wave * 0.38,
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.primary.withValues(
                          alpha: 0.35 + wave * 0.65,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A token count short enough for a one-line footer: `512`, `12.4k`, `57.5k`,
/// `128k`, `1.2M`. A tenth is kept while it still says something.
String _formatTokens(int value) {
  if (value < 1000) return '$value';
  final thousands = value / 1000;
  if (thousands < 1000) return _scaled(thousands, 'k');
  return _scaled(value / 1000000, 'M');
}

/// A share of the context window: precise while it is small, coarse once it is
/// not.
String _formatPercent(double ratio) {
  final percent = ratio * 100;
  if (percent < 1) return '${percent.toStringAsFixed(2)}%';
  if (percent < 10) return '${percent.toStringAsFixed(1)}%';
  return '${percent.toStringAsFixed(0)}%';
}

/// `12.43` with `k` is `12.4k`; `1.0` is just `1k`.
String _scaled(double value, String suffix) {
  final text = value.toStringAsFixed(value < 100 ? 1 : 0);
  final trimmed = text.endsWith('.0')
      ? text.substring(0, text.length - 2)
      : text;
  return '$trimmed$suffix';
}

/// The numbers beside the context meter: the fullest prompt the conversation
/// has sent against the model's window, then its running total. The window is
/// only stated when the server knows it; without one the prompt size still
/// says something.
String _contextSummary(SnConversationUsage usage) {
  final parts = <String>[];
  final used = usage.peakContextUsedTokens;
  final window = usage.contextWindowTokens;
  if (used != null && window != null && window > 0) {
    parts.add('${_formatTokens(used)} / ${_formatTokens(window)}');
  } else if (used != null) {
    parts.add('context'.tr(namedArgs: {'count': _formatTokens(used)}));
  }
  if (usage.totalTokens > 0) {
    parts.add(
      'totalTokens'.tr(namedArgs: {'count': _formatTokens(usage.totalTokens)}),
    );
  }
  if (usage.runs > 0) {
    parts.add('runsCount'.plural(usage.runs));
  }
  return parts.join(' · ');
}

/// The MIME type a picked image is stored as, from the extension the picker
/// reported. The drive records it, and the server hands it to the model with
/// the image part, so it is worth stating exactly; an extension this does not
/// know sends nothing and leaves the file server to sniff it.
String _fileBasename(String path) {
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash < 0 ? normalized : normalized.substring(slash + 1);
}

String? _fileExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1);
}

String? _imageContentType(String? extension) =>
    switch (extension?.toLowerCase()) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'avif' => 'image/avif',
      'heic' => 'image/heic',
      'heif' => 'image/heif',
      'bmp' => 'image/bmp',
      'tif' || 'tiff' => 'image/tiff',
      _ => null,
    };

/// The full sentence behind the meter, for the pointer that hovers it and the
/// reader a screen reader announces it to.
String _contextTooltip(SnConversationUsage usage) {
  final parts = <String>[];
  final used = usage.peakContextUsedTokens;
  final window = usage.contextWindowTokens;
  if (used != null && window != null && window > 0) {
    final percent = _formatPercent(used / window);
    parts.add(
      'contextTooltipFull'.tr(
        namedArgs: {
          'used': _formatTokens(used),
          'window': _formatTokens(window),
          'percent': percent,
        },
      ),
    );
  } else if (used != null) {
    parts.add(
      'contextTooltipUsed'.tr(namedArgs: {'used': _formatTokens(used)}),
    );
  }
  if (usage.totalTokens > 0) {
    parts.add(
      'tokensSpentTotal'.tr(
        namedArgs: {'count': _formatTokens(usage.totalTokens)},
      ),
    );
  }
  if (usage.runs > 0) {
    parts.add('runsCount'.plural(usage.runs));
  }
  return parts.isEmpty ? 'noUsageRecordedYet'.tr() : parts.join('\n');
}

/// The turn in flight: the assistant's slot in the log, holding the bare
/// typing dots until the turn ends — one indicator per turn, not one trailing
/// each row, so a turn that reasons, calls tools and then answers reads as one
/// continuous piece of work. It sits on the thread itself, without a bubble or
/// avatar, aligned with the assistant replies it stands in for.
///
/// The dots are Solian's: a 1.2s cycle where each dot grows, darkens and lifts
/// just ahead of the next, so the row ripples instead of blinking as one.
class _TurnIndicator extends StatefulWidget {
  const _TurnIndicator();

  @override
  State<_TurnIndicator> createState() => _TurnIndicatorState();
}

class _TurnIndicatorState extends State<_TurnIndicator>
    with SingleTickerProviderStateMixin {
  static const _dotCount = 3;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Where dot [index] sits in its own cycle: starts later than the dot before
  /// it, so the phase is what moves along the row.
  double _phase(int index, double offset) =>
      (_controller.value - index * offset) % 1.0;

  /// Size and darkness: up over the first 55% of the cycle, down over the rest.
  double _progress(int index) {
    final phase = _phase(index, 0.14);
    return phase < 0.55
        ? Curves.easeOutCubic.transform(phase / 0.55)
        : 1 - Curves.easeInCubic.transform((phase - 0.55) / 0.45);
  }

  /// The bounce: a single pixel, offset from [index]'s size cycle.
  double _lift(int index) {
    final phase = _phase(index, 0.16);
    return phase < 0.5
        ? Curves.easeOut.transform(phase / 0.5)
        : 1 - Curves.easeIn.transform((phase - 0.5) / 0.5);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dot = scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(
        left: _kThreadInset,
        top: SolSpace.xs,
        bottom: SolSpace.xs,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Semantics(
          label: 'waitingForReply'.tr(),
          // The box lands on a one-line reply's height, so the slot the dots
          // hold is the slot the reply will fill.
          child: SizedBox(
            width: 28,
            height: 12,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) => Row(
                mainAxisAlignment: MainAxisAlignment.start,
                children: List.generate(_dotCount, (index) {
                  final progress = _progress(index);
                  final size = 3.4 + progress * 1.8;
                  return Transform.translate(
                    offset: Offset(0, -_lift(index)),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        color: Color.lerp(
                          dot.withValues(alpha: 0.32),
                          dot,
                          progress,
                        ),
                        shape: BoxShape.circle,
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Coarse category for a tool call, mirroring MaidKit's `agent_timeline.dart`
/// so collapsed activity groups summarize what ran at a glance.
enum _ToolCategory { read, edit, search, command, tool }

_ToolCategory _toolCategoryForName(String rawName) {
  final name = rawName.toLowerCase();
  if (name.contains('search') ||
      name.contains('grep') ||
      name.contains('find') ||
      name.contains('lookup') ||
      name.contains('web') ||
      name.contains('fetch')) {
    return _ToolCategory.search;
  }
  if (name.contains('read') ||
      name.contains('get') ||
      name.contains('list') ||
      name.contains('view') ||
      name.contains('inspect')) {
    return _ToolCategory.read;
  }
  if (name.contains('edit') ||
      name.contains('write') ||
      name.contains('update') ||
      name.contains('create') ||
      name.contains('delete') ||
      name.contains('patch')) {
    return _ToolCategory.edit;
  }
  if (name.contains('exec') ||
      name.contains('shell') ||
      name.contains('bash') ||
      name.contains('run') ||
      name.contains('command') ||
      name.contains('terminal')) {
    return _ToolCategory.command;
  }
  return _ToolCategory.tool;
}

IconData _toolCategoryIcon(_ToolCategory category) => switch (category) {
  _ToolCategory.read => Symbols.description_rounded,
  _ToolCategory.edit => Symbols.edit_rounded,
  _ToolCategory.search => Symbols.search_rounded,
  _ToolCategory.command => Symbols.terminal_rounded,
  _ToolCategory.tool => Symbols.build_rounded,
};

String _toolCategoryLabel(_ToolCategory category) => switch (category) {
  _ToolCategory.read => 'activityCategoryRead'.tr(),
  _ToolCategory.edit => 'activityCategoryEdit'.tr(),
  _ToolCategory.search => 'activityCategorySearch'.tr(),
  _ToolCategory.command => 'activityCategoryCommand'.tr(),
  _ToolCategory.tool => 'activityCategoryTool'.tr(),
};

/// One folded run of consecutive thinking & tool calls between messages,
/// modeled on MaidKit's `agent_timeline.dart` `_ActivityGroup`.
///
/// Starts collapsed into a single quiet summary bar showing a live spinner or
/// status icon, categorized counts, and a preview of the latest step. Tapping
/// expands smoothly to reveal every step inside.
class _ActivityGroup extends StatefulWidget {
  const _ActivityGroup({
    this.conversationId,
    required this.indices,
    required this.bubbles,
    required this.onToggleTrace,
  });

  final String? conversationId;
  final List<int> indices;
  final List<InsightBubble> bubbles;
  final void Function(int index) onToggleTrace;

  @override
  State<_ActivityGroup> createState() => _ActivityGroupState();
}

class _ActivityGroupState extends State<_ActivityGroup> {
  var _expanded = false;

  Object get _storageId => (
    'activity-group-expanded',
    widget.conversationId ?? '',
    widget.indices.first,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final stored = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _storageId);
    if (stored is bool) {
      _expanded = stored;
    }
  }

  void _toggleExpanded() {
    final next = !_expanded;
    PageStorage.maybeOf(
      context,
    )?.writeState(context, next, identifier: _storageId);
    setState(() => _expanded = next);
  }

  List<InsightBubble> get _rows => [
    for (final i in widget.indices)
      if (i >= 0 && i < widget.bubbles.length) widget.bubbles[i],
  ];

  bool get _running => _rows.any(
    (b) =>
        (b.kind == InsightBubbleKind.tool && b.toolRunning) ||
        (b.kind == InsightBubbleKind.thinking && b.streaming),
  );

  bool get _failed => _rows.any(
    (b) =>
        b.kind == InsightBubbleKind.tool &&
        b.toolResult == kPersonalityToolResultUnknownTool,
  );

  String _summary() {
    final rows = _rows;
    final tools = [
      for (final b in rows)
        if (b.kind == InsightBubbleKind.tool) b,
    ];
    final hasRunningTool = tools.any((b) => b.toolRunning);
    final hasThinking = rows.any((b) => b.kind == InsightBubbleKind.thinking);
    final hasStreamingThinking = rows.any(
      (b) => b.kind == InsightBubbleKind.thinking && b.streaming,
    );
    final parts = <String>[];
    if (tools.isNotEmpty) {
      parts.add(
        hasRunningTool
            ? 'activityToolsRunning'.plural(tools.length)
            : 'activityToolsUsed'.plural(tools.length),
      );
    }
    if (hasThinking) {
      parts.add(hasStreamingThinking ? 'thinking'.tr() : 'thought'.tr());
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final summary = _summary();
    final running = _running;
    final failed = _failed;
    final tools = [
      for (final b in _rows)
        if (b.kind == InsightBubbleKind.tool) b,
    ];
    final idleIcon = tools.length == 1
        ? _toolCategoryIcon(_toolCategoryForName(tools.first.text))
        : null;
    final iconColor = failed
        ? scheme.error
        : running
        ? scheme.primary
        : scheme.onSurfaceVariant;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(SolRadius.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _expanded,
              child: InkWell(
                borderRadius: BorderRadius.circular(SolRadius.md),
                onTap: _toggleExpanded,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    SolSpace.md,
                    SolSpace.sm,
                    SolSpace.sm + SolSpace.xs,
                    SolSpace.sm,
                  ),
                  child: Row(
                    children: [
                      _ActivityStatusMark(
                        running: running,
                        failed: failed,
                        color: iconColor,
                        idleIcon: idleIcon,
                      ),
                      const Gap(SolSpace.sm),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 180),
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                                alignment: Alignment.centerLeft,
                                children: [...previousChildren, ?currentChild],
                              ),
                          child: Text(
                            summary,
                            key: ValueKey(summary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                      const Gap(SolSpace.xs),
                      _TraceChevron(collapsed: !_expanded),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _expanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(
                        SolSpace.xs,
                        0,
                        SolSpace.xs,
                        SolSpace.xs,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            height: 1,
                            margin: const EdgeInsets.symmetric(
                              horizontal: SolSpace.sm,
                            ),
                            color: scheme.outlineVariant.withValues(
                              alpha: 0.35,
                            ),
                          ),
                          const Gap(SolSpace.xs),
                          for (final index in widget.indices)
                            if (index >= 0 && index < widget.bubbles.length)
                              widget.bubbles[index].kind ==
                                      InsightBubbleKind.thinking
                                  ? _TraceRow(
                                      bubble: widget.bubbles[index],
                                      nested: true,
                                      onToggle: () =>
                                          widget.onToggleTrace(index),
                                    )
                                  : _ToolTraceRow(
                                      bubble: widget.bubbles[index],
                                      nested: true,
                                      onToggle: () =>
                                          widget.onToggleTrace(index),
                                    ),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity, height: 0),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityStatusMark extends StatelessWidget {
  const _ActivityStatusMark({
    required this.running,
    required this.failed,
    required this.color,
    this.idleIcon,
  });

  final bool running;
  final bool failed;
  final Color color;
  final IconData? idleIcon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      width: 18,
      height: 18,
      child: AnimatedSwitcher(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        transitionBuilder: (child, animation) =>
            ScaleTransition(scale: animation, child: child),
        child: running
            ? SizedBox(
                key: const ValueKey('activity-running'),
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.9,
                  color: color,
                ),
              )
            : Icon(
                failed
                    ? Symbols.error_rounded
                    : (idleIcon ?? Symbols.check_circle_rounded),
                key: ValueKey(
                  failed
                      ? 'activity-failed'
                      : idleIcon != null
                      ? 'activity-idle'
                      : 'activity-done',
                ),
                size: 16,
                color: failed ? scheme.error : color,
              ),
      ),
    );
  }
}

/// Assistant reasoning, folded into one log line until opened.
class _TraceRow extends StatelessWidget {
  const _TraceRow({
    required this.bubble,
    required this.onToggle,
    this.nested = false,
  });

  final InsightBubble bubble;
  final VoidCallback onToggle;
  final bool nested;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.5,
      color: scheme.onSurfaceVariant,
    );
    final snippet = bubble.text.trim().split('\n').first;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: nested ? 1 : SolSpace.xs),
      child: Material(
        color: nested
            ? Colors.transparent
            : scheme.surfaceContainerHigh.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(
          nested ? SolRadius.sm : SolRadius.md,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(
            nested ? SolRadius.sm : SolRadius.md,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: SolSpace.sm + SolSpace.xxs,
              vertical: SolSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _TraceChevron(collapsed: bubble.collapsed),
                    const Gap(6),
                    Icon(
                      Symbols.psychology_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const Gap(4),
                    Text(
                      bubble.streaming ? 'thinking'.tr() : 'thought'.tr(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (bubble.collapsed && snippet.isNotEmpty) ...[
                      const Gap(6),
                      Expanded(
                        child: Text(
                          snippet,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: detailStyle,
                        ),
                      ),
                    ],
                  ],
                ),
                _TraceDetail(
                  collapsed: bubble.collapsed,
                  child: SelectableText(bubble.text, style: detailStyle),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolTraceRow extends StatelessWidget {
  const _ToolTraceRow({
    required this.bubble,
    required this.onToggle,
    this.nested = false,
  });

  final InsightBubble bubble;
  final VoidCallback onToggle;
  final bool nested;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.5,
      color: scheme.onSurfaceVariant,
    );
    // `outline` is the hairline tone here — a control outline, which on the
    // light canvas is all but invisible as text. The labels are secondary
    // text, so they take the secondary text tone.
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      letterSpacing: 0.5,
    );
    final args = bubble.toolArgs;
    final result = bubble.toolResult;
    final failed = result == kPersonalityToolResultUnknownTool;
    final resultLabel = result == null ? '' : _toolResultLabel(result);
    final category = _toolCategoryForName(bubble.text);
    final title = nested
        ? _toolCategoryLabel(category)
        : (bubble.toolRunning
              ? 'activityToolsRunning'.plural(1)
              : 'activityToolsUsed'.plural(1));
    final statusText = bubble.toolRunning
        ? 'activityToolRunning'.tr()
        : failed
        ? 'activityToolFailed'.tr()
        : (nested ? 'activityToolDone'.tr() : '');

    return Padding(
      padding: EdgeInsets.symmetric(vertical: nested ? 1 : SolSpace.xs),
      child: Material(
        color: nested
            ? Colors.transparent
            : scheme.surfaceContainerHigh.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(
          nested ? SolRadius.sm : SolRadius.md,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(
            nested ? SolRadius.sm : SolRadius.md,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: SolSpace.sm + SolSpace.xxs,
              vertical: SolSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _TraceChevron(collapsed: bubble.collapsed),
                    const Gap(6),
                    if (bubble.toolRunning)
                      const SizedBox.square(
                        dimension: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else if (failed)
                      Icon(Symbols.error_rounded, size: 14, color: scheme.error)
                    else
                      Icon(
                        _toolCategoryIcon(category),
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    const Gap(6),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    if (statusText.isNotEmpty) ...[
                      const Gap(6),
                      Text(
                        statusText,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: failed
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                _TraceDetail(
                  collapsed: bubble.collapsed,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (args != null && args.isNotEmpty) ...[
                        Text('arguments'.tr(), style: labelStyle),
                        const Gap(2),
                        SelectableText(
                          _formatToolArgs(args),
                          style: detailStyle,
                        ),
                      ],
                      if (resultLabel.isNotEmpty) ...[
                        const Gap(8),
                        Text('result'.tr(), style: labelStyle),
                        const Gap(2),
                        SelectableText(resultLabel, style: detailStyle),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TraceChevron extends StatelessWidget {
  const _TraceChevron({required this.collapsed});

  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      turns: collapsed ? 0 : 0.25,
      duration: const Duration(milliseconds: 180),
      child: Icon(
        Symbols.chevron_right_rounded,
        size: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// The folded-away half of a trace row.
class _TraceDetail extends StatelessWidget {
  const _TraceDetail({required this.collapsed, required this.child});

  final bool collapsed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedCrossFade(
      duration: const Duration(milliseconds: 180),
      firstChild: const SizedBox(width: double.infinity, height: 0),
      secondChild: Padding(
        padding: const EdgeInsets.only(left: 22, top: 6, right: 8),
        child: child,
      ),
      crossFadeState: collapsed
          ? CrossFadeState.showFirst
          : CrossFadeState.showSecond,
    );
  }
}

String _toolResultLabel(String result) {
  switch (result) {
    case kPersonalityToolResultInterrupted:
      return 'interrupted'.tr();
    case kPersonalityToolResultEarlierTurn:
      return 'earlierTurn'.tr();
    case kPersonalityToolResultUnknownTool:
      return 'unknownTool'.tr();
    default:
      return result;
  }
}

String _formatToolArgs(Map<String, dynamic> args) {
  try {
    return const JsonEncoder.withIndent('  ').convert(args);
  } catch (_) {
    return args.toString();
  }
}

/// The composer: a clean floating pill holding the attachment strip, input
/// Slash commands supported directly in the chat composer.
class _ComposerSlashCommand {
  const _ComposerSlashCommand({
    required this.name,
    required this.usageHint,
    required this.descriptionKey,
    required this.icon,
  });

  final String name;
  final String usageHint;
  final String descriptionKey;
  final IconData icon;

  static const all = <_ComposerSlashCommand>[
    _ComposerSlashCommand(
      name: '/compact',
      usageHint: '/compact [instructions]',
      descriptionKey: 'slashCompactDesc',
      icon: Symbols.compress_rounded,
    ),
    _ComposerSlashCommand(
      name: '/shake',
      usageHint: '/shake',
      descriptionKey: 'slashShakeDesc',
      icon: Symbols.cleaning_services_rounded,
    ),
    _ComposerSlashCommand(
      name: '/fork',
      usageHint: '/fork [title]',
      descriptionKey: 'slashForkDesc',
      icon: Symbols.call_split_rounded,
    ),
    _ComposerSlashCommand(
      name: '/context',
      usageHint: '/context',
      descriptionKey: 'slashContextDesc',
      icon: Symbols.data_usage_rounded,
    ),
  ];

  static List<_ComposerSlashCommand> matching(String rawText) {
    final trimmedLeft = rawText.trimLeft();
    if (!trimmedLeft.startsWith('/') || trimmedLeft.contains('\n')) {
      return const [];
    }
    final lower = trimmedLeft.toLowerCase();
    final spaceIdx = lower.indexOf(' ');
    if (spaceIdx >= 0) {
      final head = lower.substring(0, spaceIdx);
      if (head == '/compact') {
        return const [
          _ComposerSlashCommand(
            name: '/compact',
            usageHint: '/compact [instructions]',
            descriptionKey: 'slashCompactDesc',
            icon: Symbols.compress_rounded,
          ),
        ];
      }
      if (head == '/fork') {
        return const [
          _ComposerSlashCommand(
            name: '/fork',
            usageHint: '/fork [title]',
            descriptionKey: 'slashForkDesc',
            icon: Symbols.call_split_rounded,
          ),
        ];
      }
      return const [];
    }
    return [
      for (final cmd in all)
        if (cmd.name.startsWith(lower)) cmd,
    ];
  }
}

/// field, and send/stop button. Model override and reasoning effort live in
/// the chat header so the bottom stays uncluttered.
class _Composer extends ConsumerWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.attachments,
    required this.busy,
    required this.highlight,
    required this.enterToSend,
    required this.hasActiveConversation,
    required this.onSend,
    required this.onStop,
    required this.onSlashCommand,
    required this.onInputChanged,
    required this.onAttach,
    required this.onEditAttachment,
    required this.onRemoveAttachment,
    required this.onRetryAttachment,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final List<InsightAttachment> attachments;
  final bool busy;
  final bool highlight;
  final bool enterToSend;
  final bool hasActiveConversation;

  final VoidCallback onSend;
  final VoidCallback onStop;
  final ValueChanged<_ComposerSlashCommand> onSlashCommand;
  final ValueChanged<String> onInputChanged;

  /// Opens the attach sheet: a file on this device to upload, or one the drive
  /// already holds to link.
  final VoidCallback? onAttach;

  /// Opens one queued text attachment for editing.
  final void Function(int index)? onEditAttachment;

  /// Drops one queued attachment, aborting its upload if it is still going up.
  /// Null while the turn that owns the queue is in flight.
  final void Function(int index)? onRemoveAttachment;

  /// Sends a failed attachment up again. Null while a turn is in flight.
  final void Function(int index)? onRetryAttachment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SolSpace.lg,
        SolSpace.sm,
        SolSpace.lg,
        SolSpace.lg + MediaQuery.paddingOf(context).bottom,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) {
                  final matches = busy || attachments.isNotEmpty
                      ? const <_ComposerSlashCommand>[]
                      : _ComposerSlashCommand.matching(value.text);
                  if (matches.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: SolSpace.xs),
                    child: Material(
                      color: scheme.surfaceContainerHigh,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(SolRadius.lg),
                        side: BorderSide(
                          color: scheme.outlineVariant.withValues(alpha: 0.45),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final cmd in matches)
                            InkWell(
                              onTap: hasActiveConversation
                                  ? () => onSlashCommand(cmd)
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: SolSpace.md,
                                  vertical: SolSpace.sm,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      cmd.icon,
                                      size: 18,
                                      color: hasActiveConversation
                                          ? scheme.primary
                                          : scheme.onSurfaceVariant.withValues(
                                              alpha: 0.45,
                                            ),
                                    ),
                                    const Gap(SolSpace.sm),
                                    Text(
                                      cmd.usageHint,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontFamily: 'IBMPlexMono',
                                            fontWeight: FontWeight.w600,
                                            color: hasActiveConversation
                                                ? scheme.onSurface
                                                : scheme.onSurfaceVariant
                                                      .withValues(alpha: 0.5),
                                          ),
                                    ),
                                    const Gap(SolSpace.sm),
                                    Expanded(
                                      child: Text(
                                        cmd.descriptionKey.tr(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              // Solian's PillSurface: floating rounded capsule with a perimeter
              // spinner arc that laps its edge while a turn is streaming.
              PillSurface(
                radius: BorderRadius.circular(SolRadius.xxl),
                loading: busy,
                highlight: highlight,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: SolSpace.sm,
                  vertical: SolSpace.xs,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (attachments.isNotEmpty)
                      _BubbleReveal(
                        key: const ValueKey('composer-attachments'),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: SizedBox(
                            height: 64,
                            child: ScrollEdgeFade(
                              axis: Axis.horizontal,
                              builder: (context, scrollController) =>
                                  ListView.separated(
                                    controller: scrollController,
                                    scrollDirection: Axis.horizontal,
                                    itemCount: attachments.length,
                                    separatorBuilder: (_, _) => const Gap(8),
                                    itemBuilder: (context, index) =>
                                        _BubbleReveal(
                                          key: ValueKey(
                                            'att-${attachments[index].id}',
                                          ),
                                          child: _PendingAttachment(
                                            attachment: attachments[index],
                                            onOpen: () =>
                                                _openAttachmentLightbox(
                                                  context,
                                                  ref,
                                                  attachments: attachments,
                                                  surface: _kStripSurface,
                                                  attachmentId:
                                                      attachments[index].id,
                                                ),
                                            onRemove: onRemoveAttachment == null
                                                ? null
                                                : () => onRemoveAttachment!(
                                                    index,
                                                  ),
                                            onEdit: onEditAttachment == null
                                                ? null
                                                : () =>
                                                      onEditAttachment!(index),
                                            onRetry: onRetryAttachment == null
                                                ? null
                                                : () =>
                                                      onRetryAttachment!(index),
                                          ),
                                        ),
                                  ),
                            ),
                          ),
                        ),
                      ),
                    AnimatedSize(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.bottomCenter,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: IconButton(
                              tooltip: 'attach'.tr(),
                              onPressed: busy || onAttach == null
                                  ? null
                                  : onAttach,
                              icon: const Icon(Symbols.attach_file_rounded),
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              controller: controller,
                              focusNode: focusNode,
                              maxLines: 5,
                              minLines: 1,
                              textCapitalization: TextCapitalization.sentences,
                              textInputAction: enterToSend
                                  ? TextInputAction.send
                                  : TextInputAction.newline,
                              onChanged: onInputChanged,
                              onSubmitted: enterToSend ? (_) => onSend() : null,
                              onTapOutside: (_) =>
                                  FocusManager.instance.primaryFocus?.unfocus(),
                              decoration: InputDecoration(
                                hintText: 'messageCompanion'.tr(),
                                border: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                isDense: true,
                                // The composer is the field's surface; a second
                                // fill would paint a box inside it.
                                filled: false,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: controller,
                            builder: (context, value, _) {
                              // A file still going up, or one that failed, keeps
                              // the turn here: what was written and what would be
                              // sent have to be the same thing.
                              final uploading = attachments
                                  .where((attachment) => attachment.isUploading)
                                  .length;
                              final failed = attachments.any(
                                (attachment) => attachment.hasFailed,
                              );
                              final canSend =
                                  !failed &&
                                  uploading == 0 &&
                                  (value.text.trim().isNotEmpty ||
                                      attachments.any(
                                        (attachment) => attachment.isSendable,
                                      ));
                              return IconButton.filled(
                                tooltip: busy
                                    ? 'stop'.tr()
                                    : uploading > 0
                                    ? 'waitingForAttachments'.plural(uploading)
                                    : failed
                                    ? 'attachmentFailedToUpload'.tr()
                                    : 'send'.tr(),
                                onPressed: busy
                                    ? onStop
                                    : (canSend ? onSend : null),
                                icon: AnimatedSwitcher(
                                  duration: reduceMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 160),
                                  transitionBuilder: (child, animation) =>
                                      ScaleTransition(
                                        scale: animation,
                                        child: FadeTransition(
                                          opacity: animation,
                                          child: child,
                                        ),
                                      ),
                                  child: Icon(
                                    busy
                                        ? Symbols.stop_circle_rounded
                                        : Symbols.send_rounded,
                                    key: ValueKey(
                                      busy ? 'composer-stop' : 'composer-send',
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unified sheet for overriding the conversation's reasoning effort and model.
class _RunSettingsSheet extends HookConsumerWidget {
  const _RunSettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final modelsAsync = ref.watch(personalityModelsProvider);
    final selected = ref.watch(modelSettingProvider);
    final searchController = useTextEditingController();
    final filterQuery = useValueListenable(
      searchController,
    ).text.trim().toLowerCase();
    final allModels = modelsAsync.value ?? const <SnPersonalityModel>[];
    final models = filterQuery.isEmpty
        ? allModels
        : [
            for (final m in allModels)
              if (m.name.toLowerCase().contains(filterQuery) ||
                  m.id.toLowerCase().contains(filterQuery) ||
                  m.provider.toLowerCase().contains(filterQuery))
                m,
          ];

    void choose(String value) {
      ref.read(modelSettingProvider.notifier).set(value);
      Navigator.of(context).pop();
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.62,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.xl,
              SolSpace.md,
              SolSpace.sm,
              SolSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'modelAndReasoning'.tr(),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'close'.tr(),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Symbols.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.xl,
              SolSpace.xs,
              SolSpace.xl,
              SolSpace.md,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'reasoningLevel'.tr(),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const _ReasoningControl(),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.xl,
              SolSpace.xs,
              SolSpace.xl,
              SolSpace.xs,
            ),
            child: Text(
              'modelLabel'.tr(),
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (allModels.length > 8)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.xl,
                SolSpace.xs,
                SolSpace.xl,
                SolSpace.xs,
              ),
              child: TextField(
                controller: searchController,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Symbols.search_rounded, size: 18),
                  hintText: 'searchModelsHint'.tr(),
                  isDense: true,
                  suffixIcon: filterQuery.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'clear'.tr(),
                          icon: const Icon(Symbols.close_rounded, size: 16),
                          onPressed: searchController.clear,
                        ),
                ),
              ),
            ),
          Expanded(
            child: ScrollEdgeFade(
              builder: (context, scrollController) => ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(
                  SolSpace.sm,
                  SolSpace.xs,
                  SolSpace.sm,
                  SolSpace.xxl,
                ),
                children: [
                  ListTile(
                    selected: selected.isEmpty,
                    leading: Icon(
                      selected.isEmpty
                          ? Symbols.radio_button_checked_rounded
                          : Symbols.radio_button_unchecked_rounded,
                      color: selected.isEmpty
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    title: Text('agentDefaultModel'.tr()),
                    subtitle: Text('agentDefaultModelDescription'.tr()),
                    onTap: () => choose(''),
                  ),
                  if (modelsAsync.isLoading && models.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  if (modelsAsync.hasError && models.isEmpty)
                    ListTile(
                      leading: Icon(
                        Symbols.error_rounded,
                        color: theme.colorScheme.error,
                      ),
                      title: Text(
                        personalityErrorMessage(modelsAsync.error!),
                        style: theme.textTheme.bodySmall,
                      ),
                      trailing: TextButton(
                        onPressed: () =>
                            ref.invalidate(personalityModelsProvider),
                        child: Text('retry'.tr()),
                      ),
                    ),
                  for (final model in models)
                    ListTile(
                      selected: selected == model.id,
                      leading: Icon(
                        selected == model.id
                            ? Symbols.radio_button_checked_rounded
                            : Symbols.radio_button_unchecked_rounded,
                        color: selected == model.id
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      title: Text(model.name),
                      subtitle: Text('${model.provider} · ${model.id}'),
                      onTap: () => choose(model.id),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _showContextDialog(
  BuildContext context,
  WidgetRef ref,
  String conversationId,
) {
  return showAppSheet<void>(
    context,
    title: 'contextDiagnostics'.tr(),
    heightFactor: 0.78,
    scrollable: false,
    builder: (_) => _ContextDiagnosticsSheet(conversationId: conversationId),
  );
}

class _ContextDiagnosticsSheet extends HookConsumerWidget {
  const _ContextDiagnosticsSheet({required this.conversationId});

  final String conversationId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final contextAsync = ref.watch(conversationContextProvider(conversationId));
    final compacting = useState(false);
    final shaking = useState(false);
    final actionBusy = compacting.value || shaking.value;

    Future<void> shake() async {
      if (actionBusy) return;
      shaking.value = true;
      try {
        final result = await ref
            .read(personalityApiProvider)
            .shakeConversation(conversationId);
        ref.invalidate(conversationContextProvider(conversationId));
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_formatShakeSummary(result))));
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) shaking.value = false;
      }
    }

    Future<void> compact() async {
      if (actionBusy) return;
      compacting.value = true;
      try {
        final result = await ref
            .read(personalityApiProvider)
            .compactConversation(conversationId);
        ref.invalidate(conversationContextProvider(conversationId));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_formatCompactSummary(result))),
          );
        }
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(personalityErrorMessage(error))),
          );
        }
      } finally {
        if (context.mounted) compacting.value = false;
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: actionBusy
              ? null
              : () =>
                    ref.invalidate(conversationContextProvider(conversationId)),
          child: Text('refresh'.tr()),
        ),
        TextButton(
          onPressed: actionBusy ? null : shake,
          child: Text('shakeNow'.tr()),
        ),
        TextButton(
          onPressed: actionBusy ? null : compact,
          child: Text('compactNow'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('close'.tr()),
        ),
      ],
      child: contextAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (error, _) => Text(
          personalityErrorMessage(error),
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
        ),
        data: (view) {
          Widget row(String label, String value) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 132,
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
              ],
            ),
          );

          final breakdown = view.breakdown;
          final window = view.contextWindowTokens;
          final ratio =
              view.estimatedUsageRatio ??
              (window > 0 ? breakdown.totalEstimated / window : null);

          final segments = <_ContextBarSegment>[
            _ContextBarSegment(
              label: 'contextSliceSystem'.tr(),
              tokens: breakdown.systemPrompt + breakdown.overlays,
              color: scheme.primary,
            ),
            _ContextBarSegment(
              label: 'contextSliceTools'.tr(),
              tokens: breakdown.tools,
              color: scheme.secondary,
            ),
            _ContextBarSegment(
              label: 'contextSliceSummary'.tr(),
              tokens: breakdown.summary,
              color: scheme.tertiary,
            ),
            _ContextBarSegment(
              label: 'contextSliceHistory'.tr(),
              tokens: breakdown.messages,
              color: Colors.amber.shade700,
            ),
          ];

          final totalBarBase = window > 0
              ? window
              : (breakdown.totalEstimated > 0 ? breakdown.totalEstimated : 1);

          final hist = breakdown.history;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Visual segmented bar + legend
              _ContextBreakdownBar(
                segments: segments,
                totalBase: totalBarBase,
                reserveTokens: breakdown.reserve,
                availableTokens: view.availableTokens,
              ),
              const Gap(SolSpace.md),
              if (view.model.isNotEmpty) row('modelLabel'.tr(), view.model),
              row(
                'contextWindowLabel'.tr(),
                window > 0
                    ? '${_formatTokens(breakdown.totalEstimated)} / ${_formatTokens(window)}'
                          '${ratio != null ? ' (${(ratio * 100).toStringAsFixed(1)}%)' : ''}'
                    : _formatTokens(breakdown.totalEstimated),
              ),
              if (view.availableTokens > 0)
                row(
                  'contextAvailableLabel'.tr(),
                  '${_formatTokens(view.availableTokens)} tok'
                  '${breakdown.reserve > 0 ? ' · ${'contextReserveShort'.tr(namedArgs: {'count': _formatTokens(breakdown.reserve)})}' : ''}',
                ),
              if (view.lastRunPromptTokens > 0)
                row(
                  'contextLastRunLabel'.tr(),
                  '${_formatTokens(view.lastRunPromptTokens)} tok'
                  '${view.lastRunCachedTokens > 0 ? ' (${'cachedTokensShort'.tr(namedArgs: {'count': _formatTokens(view.lastRunCachedTokens)})})' : ''}',
                ),
              row(
                'historyBudgetLabel'.tr(),
                '${_formatTokens(view.historyTokenBudget)} tok · '
                '${view.maxHistoryMessages} msg',
              ),
              if (view.pendingJobs > 0)
                row('pendingJobsLabel'.tr(), '${view.pendingJobs}'),

              // System prompt & overlays sections
              if (breakdown.systemSections.isNotEmpty) ...[
                const Gap(SolSpace.md),
                _ContextBreakdownSection(
                  title: 'contextSliceSystem'.tr(),
                  trailing:
                      '${_formatTokens(breakdown.systemPrompt + breakdown.overlays)} tok',
                  children: [
                    for (final sec in breakdown.systemSections)
                      _ContextDetailRow(
                        label: sec.label,
                        value:
                            '${_formatTokens(sec.tokens)} tok · ${_formatBytes(sec.bytes)}',
                      ),
                  ],
                ),
              ],

              // Tools & skills breakdown
              if (breakdown.skills.isNotEmpty) ...[
                const Gap(SolSpace.sm),
                _ContextBreakdownSection(
                  title: 'contextSliceTools'.tr(),
                  trailing: '${_formatTokens(breakdown.tools)} tok',
                  children: [
                    for (final skill in breakdown.skills)
                      _ContextSkillRow(skill: skill),
                  ],
                ),
              ],

              // History breakdown
              if (hist.totalMessages > 0 ||
                  hist.compactedCount > 0 ||
                  breakdown.messages > 0) ...[
                const Gap(SolSpace.sm),
                _ContextBreakdownSection(
                  title: 'contextSliceHistory'.tr(),
                  trailing:
                      '${_formatTokens(breakdown.messages)} tok · ${hist.totalMessages} msg',
                  initiallyExpanded: true,
                  children: [
                    if (hist.compactedCount > 0 || hist.omittedCount > 0)
                      _ContextDetailRow(
                        label: 'contextHistoryCompacted'.tr(),
                        value: [
                          if (hist.compactedCount > 0)
                            '${hist.compactedCount} compacted',
                          if (hist.omittedCount > 0)
                            '${hist.omittedCount} omitted',
                        ].join(' · '),
                      ),
                    if (hist.user.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleUser'.tr(),
                        value:
                            '${hist.user.count} · ${_formatTokens(hist.user.tokens)} tok',
                      ),
                    if (hist.attachments.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleAttachments'.tr(),
                        value:
                            '${hist.attachments.count} · ${_formatTokens(hist.attachments.tokens)} tok',
                      ),
                    if (hist.assistant.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleAssistant'.tr(),
                        value:
                            '${hist.assistant.count} · ${_formatTokens(hist.assistant.tokens)} tok',
                      ),
                    if (hist.toolCalls.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleToolCalls'.tr(),
                        value:
                            '${hist.toolCalls.count} · ${_formatTokens(hist.toolCalls.tokens)} tok',
                      ),
                    if (hist.toolResults.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleToolResults'.tr(),
                        value:
                            '${hist.toolResults.count} · ${_formatTokens(hist.toolResults.tokens)} tok',
                      ),
                    if (hist.reasoning.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleReasoning'.tr(),
                        value:
                            '${hist.reasoning.count} · ${_formatTokens(hist.reasoning.tokens)} tok',
                      ),
                    if (hist.system.count > 0)
                      _ContextDetailRow(
                        label: 'contextRoleSystem'.tr(),
                        value:
                            '${hist.system.count} · ${_formatTokens(hist.system.tokens)} tok',
                      ),
                    if (hist.toolResultsByName.isNotEmpty) ...[
                      const Gap(4),
                      Text(
                        'contextTopToolResults'.tr(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Gap(2),
                      for (final item in hist.toolResultsByName.take(8))
                        _ContextDetailRow(
                          label: item.toolName,
                          monospaceLabel: true,
                          value:
                              '${item.count}× · ${_formatTokens(item.tokens)} tok',
                        ),
                    ],
                  ],
                ),
              ],

              if (view.summary.isNotEmpty) ...[
                const Gap(SolSpace.md),
                Text(
                  'summaryCheckpoint'.tr(
                    namedArgs: {'seq': '${view.summarySeq}'},
                  ),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const Gap(4),
                Container(
                  constraints: const BoxConstraints(maxHeight: 140),
                  padding: const EdgeInsets.all(SolSpace.md),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(SolRadius.md),
                  ),
                  child: ScrollEdgeFade(
                    builder: (context, scrollController) =>
                        SingleChildScrollView(
                          controller: scrollController,
                          child: Text(
                            view.summary,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ContextBarSegment {
  const _ContextBarSegment({
    required this.label,
    required this.tokens,
    required this.color,
  });

  final String label;
  final int tokens;
  final Color color;
}

class _ContextBreakdownBar extends StatelessWidget {
  const _ContextBreakdownBar({
    required this.segments,
    required this.totalBase,
    required this.reserveTokens,
    required this.availableTokens,
  });

  final List<_ContextBarSegment> segments;
  final int totalBase;
  final int reserveTokens;
  final int availableTokens;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = [
      for (final seg in segments)
        if (seg.tokens > 0) seg,
    ];
    final used = active.fold<int>(0, (sum, s) => sum + s.tokens);
    final remaining = (totalBase - used).clamp(0, totalBase);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(SolRadius.pill),
          child: Container(
            height: 10,
            color: scheme.surfaceContainerHighest,
            child: Row(
              children: [
                for (final seg in active)
                  Expanded(
                    flex: seg.tokens,
                    child: Container(color: seg.color),
                  ),
                if (remaining > 0)
                  Expanded(flex: remaining, child: const SizedBox.shrink()),
              ],
            ),
          ),
        ),
        const Gap(SolSpace.sm),
        Wrap(
          spacing: SolSpace.md,
          runSpacing: SolSpace.xs,
          children: [
            for (final seg in active)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: seg.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const Gap(4),
                  Text(
                    '${seg.label} ${_formatTokens(seg.tokens)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _ContextBreakdownSection extends StatefulWidget {
  const _ContextBreakdownSection({
    required this.title,
    required this.trailing,
    required this.children,
    this.initiallyExpanded = false,
  });

  final String title;
  final String trailing;
  final List<Widget> children;
  final bool initiallyExpanded;

  @override
  State<_ContextBreakdownSection> createState() =>
      _ContextBreakdownSectionState();
}

class _ContextBreakdownSectionState extends State<_ContextBreakdownSection> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SolSpace.md,
                vertical: SolSpace.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    _expanded
                        ? Symbols.expand_less_rounded
                        : Symbols.expand_more_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  const Gap(SolSpace.xs),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    widget.trailing,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SolSpace.md,
                0,
                SolSpace.md,
                SolSpace.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: widget.children,
              ),
            ),
        ],
      ),
    );
  }
}

class _ContextDetailRow extends StatelessWidget {
  const _ContextDetailRow({
    required this.label,
    required this.value,
    this.monospaceLabel = false,
  });

  final String label;
  final String value;
  final bool monospaceLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: monospaceLabel ? 'IBMPlexMono' : null,
                color: scheme.onSurface,
              ),
            ),
          ),
          const Gap(SolSpace.sm),
          Text(
            value,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ContextSkillRow extends StatefulWidget {
  const _ContextSkillRow({required this.skill});

  final SnContextSkillBreakdown skill;

  @override
  State<_ContextSkillRow> createState() => _ContextSkillRowState();
}

class _ContextSkillRowState extends State<_ContextSkillRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final skill = widget.skill;
    final canExpand = skill.tools.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: canExpand
              ? () => setState(() => _expanded = !_expanded)
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                if (canExpand)
                  Icon(
                    _expanded
                        ? Symbols.expand_less_rounded
                        : Symbols.expand_more_rounded,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                if (canExpand) const Gap(4),
                Expanded(
                  child: Text(
                    skill.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (skill.source.isNotEmpty) ...[
                  const Gap(4),
                  Text(
                    skill.source,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                      fontSize: 10,
                    ),
                  ),
                ],
                const Gap(SolSpace.sm),
                Text(
                  '${skill.toolCount} · ${_formatTokens(skill.tokens)} tok',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(left: SolSpace.lg, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final tool in skill.tools)
                  _ContextDetailRow(
                    label: tool.name,
                    monospaceLabel: true,
                    value: '${_formatTokens(tool.tokens)} tok',
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The reasoning-effort pill, living where the message is written rather than
/// in settings: the level is a property of the turn about to be sent.
///
/// Three levels, because this strip has room for a dial, not a menu: `Low`,
/// `Medium` and `High` are the choices a reader can hold in mind, and the
/// wider set the backend documents is still stored under its own token for
/// anything that wrote one. No level lit is the model's own default — which is
/// also where tapping the lit level again returns, so the untouched state is
/// never lost once the pill has been touched.
class _ReasoningControl extends ConsumerWidget {
  const _ReasoningControl();

  /// The levels the dial offers, in the order it shows them.
  static const levels = [
    ReasoningSetting.low,
    ReasoningSetting.medium,
    ReasoningSetting.high,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setting = ref.watch(reasoningSettingProvider);
    final active = levels.contains(setting) ? setting : null;

    void choose(ReasoningSetting level) => ref
        .read(reasoningSettingProvider.notifier)
        .set(level == active ? ReasoningSetting.modelDefault : level);

    return Tooltip(
      message: active == null
          ? 'reasoningEffort'.tr(namedArgs: {'level': setting.label})
          : 'reasoningEffortTapDefault'.tr(namedArgs: {'level': setting.label}),
      child: Padding(
        padding: const EdgeInsets.all(SolSpace.xxs + 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final level in levels)
              _ReasoningSegment(
                label: level.label,
                selected: level == active,
                onTap: () => choose(level),
              ),
          ],
        ),
      ),
    );
  }
}

/// One level in the [ReasoningControl] pill: the lit one wears the accent's
/// tint, the rest stay at rest so the pill's colour keeps meaning the reader
/// made a choice.
class _ReasoningSegment extends StatelessWidget {
  const _ReasoningSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: SolRadius.pillRadius,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(
            horizontal: SolSpace.sm + SolSpace.xxs,
            vertical: SolSpace.xs + 1,
          ),
          decoration: BoxDecoration(
            color: selected
                ? scheme.surfaceContainerHigh.withValues(alpha: 0.8)
                : Colors.transparent,
            borderRadius: SolRadius.pillRadius,
          ),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? scheme.onSurface
                  : scheme.onSurfaceVariant.withValues(alpha: 0.68),
            ),
          ),
        ),
      ),
    );
  }
}

/// The conversation's memory gauge: a ring for the fullest context the model
/// has seen, then the numbers behind it. Quiet at rest; the ring warms to the
/// accent as the window fills, and to the error tone at its end.
class _ContextStatus extends StatelessWidget {
  const _ContextStatus({required this.usage, this.onTap});

  final SnConversationUsage usage;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final used = usage.peakContextUsedTokens;
    final window = usage.contextWindowTokens;
    final hasWindow = used != null && window != null && window > 0;

    final content = Tooltip(
      message: _contextTooltip(usage),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasWindow) ...[_ContextRing(ratio: used / window), const Gap(8)],
          Flexible(
            child: Text(
              _contextSummary(usage),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(SolRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: SolSpace.xs,
          vertical: SolSpace.xs,
        ),
        child: content,
      ),
    );
  }
}

/// The conversation's memory gauge: a ring for the fullest context the model
/// has seen, filled clockwise from the top. It carries no numbers of its own;
/// the label beside it does. Quiet at rest; the arc warms to the accent as the
/// window fills, and to the error tone at its end.
class _ContextRing extends StatelessWidget {
  const _ContextRing({required this.ratio});

  final double ratio;

  /// Big enough to read a share off, small enough to sit on a one-line footer.
  static const _diameter = 20.0;
  static const _stroke = 2.4;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = switch (ratio.clamp(0.0, 1.0)) {
      >= 0.95 => scheme.error,
      >= 0.8 => scheme.primary,
      _ => scheme.onSurfaceVariant,
    };
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SizedBox.square(
      dimension: _diameter,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: ratio.clamp(0.0, 1.0)),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => CustomPaint(
          painter: _ContextRingPainter(
            value: value,
            // The composer's own surface is a hairline tone away from
            // `outlineVariant`, so the track is the fill's colour thinned until
            // it reads as a ring rather than a hole.
            track: scheme.onSurfaceVariant.withValues(alpha: 0.28),
            fill: fill,
            stroke: _stroke,
          ),
        ),
      ),
    );
  }
}

/// The ring itself: a full track with the filled share of it drawn from the
/// top clockwise, so a nearly empty window still reads as a ring rather than a
/// dot.
class _ContextRingPainter extends CustomPainter {
  const _ContextRingPainter({
    required this.value,
    required this.track,
    required this.fill,
    required this.stroke,
  });

  /// The share of the window to sweep, 0…1.
  final double value;
  final Color track;
  final Color fill;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - stroke) / 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (value <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * value,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = fill,
    );
  }

  @override
  bool shouldRepaint(_ContextRingPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.track != track ||
      oldDelegate.fill != fill ||
      oldDelegate.stroke != stroke;
}

/// One queued attachment on the composer's strip: a text card, or an image with
/// whatever its upload has to say drawn over it.
class _PendingAttachment extends StatelessWidget {
  const _PendingAttachment({
    required this.attachment,
    required this.onRemove,
    this.onEdit,
    this.onRetry,
    this.onOpen,
  });

  /// The tile's height, and the width of an image in it.
  static const double _size = 60;

  final InsightAttachment attachment;
  final VoidCallback? onRemove;

  /// Opens the text for editing. Null for a picked image, which has nothing to
  /// edit here.
  final VoidCallback? onEdit;

  /// Sends a failed attachment up again, from the tile itself: the file is
  /// still queued, so the way out is next to the problem.
  final VoidCallback? onRetry;

  /// Opens the picture in the lightbox. Null for a text attachment, which has
  /// no picture to open.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: attachment.isText ? 190 : _size,
      height: _size,
      child: Stack(
        children: [
          Positioned.fill(
            child: attachment.isText
                ? _TextAttachmentCard(attachment: attachment, onTap: onEdit)
                : _ImageAttachmentTile(
                    attachment: attachment,
                    onRetry: onRetry,
                    onOpen: onOpen,
                  ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'delete'.tr(),
              iconSize: 12,
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerLowest,
                minimumSize: const Size(22, 22),
                padding: EdgeInsets.zero,
                // Without this the button keeps a 48-pixel tap target, which on
                // a 60-pixel tile covers the tile it sits on.
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onRemove,
              icon: const Icon(Symbols.close_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

/// A picked or linked image on the composer's strip. The picture is the file
/// on this device while there is one — what was picked is what is shown, with
/// no request standing between the reader and their own file — and the drive's
/// copy once the file is only an id, which is all a linked file ever is. The
/// upload draws on top: how far it has got while it goes, and a retry once it
/// has failed.
class _ImageAttachmentTile extends StatelessWidget {
  const _ImageAttachmentTile({
    required this.attachment,
    this.onRetry,
    this.onOpen,
  });

  final InsightAttachment attachment;
  final VoidCallback? onRetry;

  /// Opens the picture in the lightbox, which is what a tap on a tile that is
  /// not asking to be retried does.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final failed = attachment.hasFailed;
    return Tooltip(
      message: failed
          ? 'attachmentFailed'.tr(
              namedArgs: {
                'name': attachment.name,
                'error': attachment.error ?? 'unknownError'.tr(),
              },
            )
          : attachment.isUploading
          ? 'uploadingAttachment'.tr(namedArgs: {'name': attachment.name})
          : attachment.name,
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: failed ? onRetry : onOpen,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Hero(
                tag: '$_kStripSurface:${attachment.id}',
                child: _AttachmentPicture(attachment: attachment),
              ),
              if (attachment.isUploading)
                _UploadProgressOverlay(progress: attachment.progress),
              if (failed)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(SolRadius.md),
                    ),
                    child: Center(
                      child: Icon(
                        Symbols.refresh_rounded,
                        size: 20,
                        color: scheme.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What an upload in flight shows on its tile: how much of the file has gone,
/// or a moving bar while the count is still unknown.
class _UploadProgressOverlay extends StatelessWidget {
  const _UploadProgressOverlay({required this.progress});

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Positioned.fill(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(SolRadius.md),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (progress != null)
              Text(
                '${(progress * 100).round()}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                borderRadius: BorderRadius.circular(2),
                backgroundColor: Colors.white24,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A queued text attachment, on the composer's attachment strip: the document's
/// name, its size, and a tap that opens it for editing.
class _TextAttachmentCard extends StatelessWidget {
  const _TextAttachmentCard({required this.attachment, this.onTap});

  final InsightAttachment attachment;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Tooltip(
      message: onTap == null
          ? attachment.name
          : 'editAttachment'.tr(namedArgs: {'name': attachment.name}),
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.md,
              SolSpace.sm,
              SolSpace.xxl,
              SolSpace.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Symbols.description_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const Gap(8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attachment.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                      Text(
                        '${_formatCharacters(attachment.characterCount)}'
                        '${onTap == null ? '' : ' · Edit'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A text attachment on a sent turn: the same file the model read, shown by
/// the name it was stored under.
class _TextAttachmentChip extends StatelessWidget {
  const _TextAttachmentChip({required this.attachment});

  final InsightAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final characters = attachment.characterCount;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        SolSpace.md,
        SolSpace.sm,
        SolSpace.md + SolSpace.xs,
        SolSpace.sm,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(SolRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.description_rounded,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          const Gap(8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attachment.name.isEmpty
                      ? 'textAttachment'.tr()
                      : attachment.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                if (characters > 0)
                  Text(
                    _formatCharacters(characters),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onPrimaryContainer.withValues(alpha: 0.75),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The editor behind a queued text attachment: the pasted block, whole, and a
/// way back to the message field.
class _TextAttachmentSheet extends HookWidget {
  const _TextAttachmentSheet({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController(text: text);
    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: Text('save'.tr()),
        ),
      ],
      child: TextField(
        controller: controller,
        autofocus: true,
        minLines: 8,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        decoration: const InputDecoration(),
      ),
    );
  }
}

/// An image attachment's picture wherever it is shown — the composer's strip
/// and a sent turn both wear it, so a picture looks the same on either side of
/// the send.
///
/// The file on this device wins while there is one: it is the picture the
/// reader picked, it costs nothing to draw, and a preview that had to come back
/// over the network would be a slower, blurrier copy of it. What is left when
/// there is no such file — a linked cloud file, or a turn replayed from the
/// server — is the drive's own copy, drawn from the id.
class _AttachmentPicture extends StatelessWidget {
  const _AttachmentPicture({required this.attachment});

  final InsightAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final path = attachment.localPath;
    if (path == null || path.isEmpty) {
      return DriveImage(fileId: attachment.fileId ?? '');
    }
    if (kIsWeb) {
      // A picked file on the web is a blob, not a path.
      return Image.network(path, fit: BoxFit.cover);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        final ratio = MediaQuery.devicePixelRatioOf(context);
        return Image.file(
          File(path),
          fit: BoxFit.cover,
          // The picture is drawn at the size of its box: painting it from a
          // full-resolution file would decode megabytes for a thumbnail.
          cacheWidth: side.isFinite ? (side * ratio).round() : null,
          errorBuilder: (context, _, _) =>
              DriveImage(fileId: attachment.fileId ?? ''),
        );
      },
    );
  }
}

/// What the attach sheet handed back: a file the drive already holds, or the
/// reader's own device to pick one from.
@immutable
class _AttachSelection {
  const _AttachSelection.device() : file = null;

  const _AttachSelection.cloud(PersonalityDriveFile this.file);

  /// The file to link, or null when the pick is the reader's own device.
  final PersonalityDriveFile? file;
}

/// The attach sheet: a file on this device to upload, or one the drive already
/// holds to link.
///
/// Linking is the point of the second half. A file uploaded for an earlier
/// message is already in the drive; attaching it again would push the same
/// bytes over the same link for a second time, so the turn references the id
/// the file already has instead. The list is the account's own drive, newest
/// first and searchable by name — which is how a file from months ago is found
/// by what it was called, rather than by paging back to it — and a file the
/// list does not show can be linked by its id.
class _AttachmentSheet extends HookConsumerWidget {
  const _AttachmentSheet({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final query = useState('');
    // Typing is not a question: the drive is asked again once the reader has
    // stopped, so a name typed out is one request rather than one per letter.
    final asked = useState('');
    useEffect(() {
      final timer = Timer(
        const Duration(milliseconds: 300),
        () => asked.value = query.value,
      );
      return timer.cancel;
    }, [query.value]);

    final files = ref.watch(driveImageFilesProvider(asked.value));
    final images = files.value ?? const <PersonalityDriveFile>[];

    return SheetScaffold(
      heightFactor: 0.7,
      titleText: 'attach'.tr(),
      onClose: onClose,
      actions: [
        IconButton(
          tooltip: 'linkFileById'.tr(),
          onPressed: () => _linkById(context, ref),
          icon: const Icon(Symbols.tag_rounded),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Symbols.photo_library_rounded),
            title: Text('photoFromDevice'.tr()),
            subtitle: Text('uploadToDriveAndSend'.tr()),
            onTap: () =>
                Navigator.of(context).pop(const _AttachSelection.device()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.page,
              SolSpace.xs,
              SolSpace.page,
              SolSpace.md,
            ),
            child: TextField(
              onChanged: (value) => query.value = value,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'searchDrive'.tr(),
                prefixIcon: const Icon(Symbols.search_rounded, size: 18),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: SolSpace.lg,
                  vertical: SolSpace.md,
                ),
              ),
            ),
          ),
          Expanded(
            child: files.hasError
                ? _SheetFailure(
                    message: personalityErrorMessage(files.error!),
                    onRetry: () =>
                        ref.invalidate(driveImageFilesProvider(asked.value)),
                  )
                : files.isLoading && !files.hasValue
                ? const Center(child: CircularProgressIndicator())
                : images.isEmpty
                ? _EmptyState(
                    icon: Symbols.image_search_rounded,
                    title: asked.value.isEmpty
                        ? 'noImagesInDrive'.tr()
                        : 'nothingMatches'.tr(
                            namedArgs: {'query': asked.value},
                          ),
                    description: 'messageCanCarryImage'.tr(),
                  )
                : ScrollEdgeFade(
                    builder: (context, scrollController) => GridView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(
                        SolSpace.page,
                        0,
                        SolSpace.page,
                        SolSpace.xxl,
                      ),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 160,
                            mainAxisSpacing: SolSpace.md,
                            crossAxisSpacing: SolSpace.md,
                            childAspectRatio: 0.88,
                          ),
                      itemCount: images.length,
                      itemBuilder: (context, index) {
                        final file = images[index];
                        return _CloudFileTile(
                          file: file,
                          onTap: () => Navigator.of(
                            context,
                          ).pop(_AttachSelection.cloud(file)),
                        );
                      },
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.page,
              0,
              SolSpace.page,
              SolSpace.lg,
            ),
            child: Text(
              'linkedFilesSentById'.tr(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Asks the drive for the file behind an id and links it: the id the reader
  /// pasted is resolved before it becomes an attachment, so the tile wears the
  /// name the drive keeps rather than the paste.
  Future<void> _linkById(BuildContext context, WidgetRef ref) async {
    final file = await showAppSheet<PersonalityDriveFile>(
      context,
      title: 'linkFileByIdTitle'.tr(),
      heightFactor: 0.58,
      scrollable: false,
      builder: (_) => const _LinkByIdSheet(),
    );
    if (file == null || !context.mounted) return;
    Navigator.of(context).pop(_AttachSelection.cloud(file));
  }
}

/// One file in the attach sheet's grid: its picture, its name, and what the
/// drive says it weighs. Tapping it links the file and closes the sheet.
class _CloudFileTile extends StatelessWidget {
  const _CloudFileTile({required this.file, required this.onTap});

  final PersonalityDriveFile file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = file.byteSize;
    return Tooltip(
      message: 'linkCloudFile'.tr(namedArgs: {'name': file.displayName}),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(SolRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: DriveImage(fileId: file.id)),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  SolSpace.md,
                  SolSpace.sm,
                  SolSpace.md,
                  SolSpace.md,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                    if (size != null && size > 0)
                      Text(
                        _formatBytes(size),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to a file the listing does not show: the reader pastes a drive file
/// id, the drive answers with the file it names, and that file is what gets
/// linked.
class _LinkByIdSheet extends HookConsumerWidget {
  const _LinkByIdSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> link() async {
      final id = controller.text.trim();
      if (id.isEmpty) {
        error.value = 'pasteFileIdFirst'.tr();
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        final file = await ref
            .read(personalityCoreServiceProvider)
            .driveFile(
              id,
              driveBaseUrl: ref.read(personalityDriveBaseUrlProvider),
            );
        if (!context.mounted) return;
        Navigator.of(context).pop(file);
      } catch (e) {
        busy.value = false;
        error.value = personalityErrorMessage(e);
      }
    }

    return SheetFormBody(
      actions: [
        TextButton(
          onPressed: busy.value ? null : () => Navigator.of(context).pop(),
          child: Text('cancel'.tr()),
        ),
        FilledButton(
          onPressed: busy.value ? null : link,
          child: busy.value
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('link'.tr()),
        ),
      ],
      child: TextField(
        controller: controller,
        autofocus: true,
        onSubmitted: (_) => link(),
        decoration: InputDecoration(
          labelText: 'fileId'.tr(),
          helperText: 'fileIdHelper'.tr(),
          errorText: error.value,
          errorMaxLines: 3,
        ),
      ),
    );
  }
}

/// What a failed drive listing leaves in the sheet: why, and the retry.
class _SheetFailure extends StatelessWidget {
  const _SheetFailure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'couldNotReadDrive'.tr(namedArgs: {'message': message}),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const Gap(8),
            TextButton(onPressed: onRetry, child: Text('retry'.tr())),
          ],
        ),
      ),
    );
  }
}

/// A quiet centered placeholder: icon over a title and a one-line hint.
class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    this.description,
  });

  final IconData icon;
  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: scheme.onSurfaceVariant),
            const Gap(10),
            Text(title, style: theme.textTheme.titleSmall),
            if (description != null) ...[
              const Gap(4),
              Text(
                description!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

/// A block pasted into the composer at least this long is hard to read in the
/// message field, so it becomes a text attachment instead. Shorter pastes stay
/// inline, where they read as part of the message.
const int kPasteTextAttachmentChars = 1000;

/// The one contiguous block [after] gained over [before], with where it starts,
/// or null when the change was not a single insertion (a deletion, a typing
/// burst of separate edits, an IME composition).
({int start, String text})? _insertedBlock(String before, String after) {
  if (after.length <= before.length) return null;
  var start = 0;
  while (start < before.length && before[start] == after[start]) {
    start++;
  }
  var suffix = 0;
  while (suffix < before.length - start &&
      suffix < after.length - start &&
      before[before.length - 1 - suffix] == after[after.length - 1 - suffix]) {
    suffix++;
  }
  final text = after.substring(start, after.length - suffix);
  if (after.replaceRange(start, start + text.length, '') != before) return null;
  return (start: start, text: text);
}

/// A file's size as a tile can hold it: `812 B`, `12.3 kB`, `4.5 MB`.
String _formatBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000000) return _scaled(bytes / 1000, 'kB');
  return _scaled(bytes / 1000000, 'MB');
}

/// meter uses, for the same reason: a glance, not a ledger.
String _formatCharacters(int value) {
  if (value <= 0) return 'empty'.tr();
  if (value < 1000) return 'charactersCount'.tr(namedArgs: {'count': '$value'});
  final thousands = value / 1000;
  final text = thousands.toStringAsFixed(thousands < 100 ? 1 : 0);
  final trimmed = text.endsWith('.0')
      ? text.substring(0, text.length - 2)
      : text;
  return 'charactersCountK'.tr(namedArgs: {'count': trimmed});
}
