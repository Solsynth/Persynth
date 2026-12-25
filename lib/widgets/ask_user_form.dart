import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gap/gap.dart';

import 'package:persynth/personality/personality_api.dart';
import 'package:persynth/theme/app_theme.dart';

/// Renders an `ask_user` request: structured choices, multi-select options and
/// optional free text, then hands the normalized answers to [onSubmit].
///
/// Used inline above the composer while a run is paused, and inside the inbox
/// sheet/dialog for questions waiting on another conversation.
class AskUserForm extends StatefulWidget {
  const AskUserForm({
    super.key,
    required this.questions,
    required this.onSubmit,
    this.submitLabel = 'sendAnswer',
  });

  final List<SnAskUserQuestion> questions;
  final Future<void> Function(List<SnAskUserAnswer> answers) onSubmit;
  final String submitLabel;

  @override
  State<AskUserForm> createState() => _AskUserFormState();
}

class _AskUserFormState extends State<AskUserForm> {
  final Map<String, Set<String>> _selected = {};
  final Map<String, TextEditingController> _text = {};
  String? _error;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    for (final question in widget.questions) {
      _selected[question.id] = {
        if (question.defaultValue.isNotEmpty) question.defaultValue,
      };
      _text[question.id] = TextEditingController(text: question.defaultValue);
    }
  }

  @override
  void didUpdateWidget(covariant AskUserForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = {for (final q in oldWidget.questions) q.id};
    final newIds = {for (final q in widget.questions) q.id};
    if (oldIds.length == newIds.length && oldIds.containsAll(newIds)) return;
    for (final id in oldIds.difference(newIds)) {
      _text.remove(id)?.dispose();
      _selected.remove(id);
    }
    for (final question in widget.questions) {
      if (newIds.contains(question.id) && !oldIds.contains(question.id)) {
        _selected[question.id] = {
          if (question.defaultValue.isNotEmpty) question.defaultValue,
        };
        _text[question.id] = TextEditingController(text: question.defaultValue);
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _text.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _toggle(SnAskUserQuestion question, String label) {
    final current = _selected.putIfAbsent(question.id, () => <String>{});
    setState(() {
      _error = null;
      if (question.multiSelect) {
        if (!current.add(label)) current.remove(label);
      } else if (current.contains(label) && current.length == 1) {
        current.remove(label);
      } else {
        current
          ..clear()
          ..add(label);
      }
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final answers = <SnAskUserAnswer>[];
    for (final question in widget.questions) {
      final selected = _selected[question.id] ?? const <String>{};
      final text = _text[question.id]?.text.trim() ?? '';
      if (selected.isEmpty && text.isEmpty) {
        setState(() => _error = 'answerAllQuestions'.tr());
        return;
      }
      answers.add(
        SnAskUserAnswer(
          id: question.id,
          selected: selected.toList(),
          text: text,
        ),
      );
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.onSubmit(answers);
    } catch (error) {
      if (mounted) {
        setState(() => _error = personalityErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final question in widget.questions) ...[
          Container(
            padding: const EdgeInsets.all(SolSpace.lg),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(SolRadius.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (question.header.isNotEmpty) ...[
                  Text(
                    question.header,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Gap(4),
                ],
                Text(
                  question.question.isEmpty ? question.id : question.question,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (question.options.isNotEmpty) ...[
                  const Gap(8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in question.options)
                        FilterChip(
                          label: Text(option.label),
                          tooltip: option.description.isEmpty
                              ? null
                              : option.description,
                          selected: (_selected[question.id] ?? const {})
                              .contains(option.label),
                          onSelected: _submitting
                              ? null
                              : (_) => _toggle(question, option.label),
                        ),
                    ],
                  ),
                ],
                if (question.allowFreeText) ...[
                  const Gap(8),
                  TextField(
                    controller: _text[question.id],
                    enabled: !_submitting,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    decoration: InputDecoration(
                      hintText: question.options.isEmpty
                          ? 'typeAnswer'.tr()
                          : 'additionalComments'.tr(),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: SolSpace.lg,
                        vertical: SolSpace.md,
                      ),
                      isDense: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Gap(SolSpace.md),
        ],
        if (_error != null) ...[
          Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
          ),
          const Gap(8),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: _submitting ? null : _submit,
            icon: _submitting
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, size: 18),
            label: Text(widget.submitLabel.tr()),
          ),
        ),
      ],
    );
  }
}
