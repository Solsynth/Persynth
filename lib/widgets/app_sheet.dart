import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gap/gap.dart';
import 'package:island_ui_foundation/island_ui_foundation.dart';

import 'package:persynth/theme/app_theme.dart';
import 'package:persynth/widgets/scroll_edge_fade.dart';

/// Shows a modal bottom sheet built with [SheetScaffold], the app's one modal
/// surface: a titled header with a close control, a scrollable body, and no
/// floating dialog. The builder receives the sheet's own context, so a form
/// can pop its result with `Navigator.of(sheetContext).pop(value)`.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext sheetContext) builder,
  double heightFactor = 0.75,
  double? height,
  EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(
    SolSpace.xl,
    0,
    SolSpace.xl,
    SolSpace.xl,
  ),
  bool scrollable = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final body = builder(sheetContext);
      return SheetScaffold(
        titleText: title,
        heightFactor: heightFactor,
        height: height,
        onClose: () => Navigator.of(sheetContext).maybePop(),
        child: scrollable
            ? ScrollEdgeFade(
                builder: (context, controller) => SingleChildScrollView(
                  controller: controller,
                  padding: padding,
                  child: body,
                ),
              )
            : body,
      );
    },
  );
}

/// The body of a form sheet: fields scroll above a pinned action bar, so the
/// save control stays reachable while the keyboard is up and the sheet is
/// short. Use with [showAppSheet] and `scrollable: false`.
class SheetFormBody extends StatelessWidget {
  const SheetFormBody({
    super.key,
    required this.child,
    this.actions = const [],
  });

  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ScrollEdgeFade(
            builder: (context, controller) => SingleChildScrollView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(
                SolSpace.xl,
                0,
                SolSpace.xl,
                SolSpace.xl,
              ),
              child: child,
            ),
          ),
        ),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              SolSpace.xl,
              SolSpace.xs,
              SolSpace.xl,
              SolSpace.xl,
            ),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: SolSpace.sm,
              runSpacing: SolSpace.xs,
              children: actions,
            ),
          ),
      ],
    );
  }
}

/// A yes/no confirmation as a compact bottom sheet. Returns false when the
/// reader cancels or swipes it away.
Future<bool> showConfirmSheet(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool isDanger = false,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final scheme = theme.colorScheme;
      void close(bool value) => Navigator.of(sheetContext).pop(value);
      return SheetScaffold(
        titleText: title,
        height: 240,
        onClose: () => close(false),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            SolSpace.xl,
            0,
            SolSpace.xl,
            SolSpace.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ScrollEdgeFade(
                  builder: (context, controller) => SingleChildScrollView(
                    controller: controller,
                    child: Text(
                      message,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
              const Gap(SolSpace.lg),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: SolSpace.sm,
                runSpacing: SolSpace.xs,
                children: [
                  TextButton(
                    onPressed: () => close(false),
                    child: Text('cancel'.tr()),
                  ),
                  FilledButton(
                    style: isDanger
                        ? FilledButton.styleFrom(
                            backgroundColor: scheme.error,
                            foregroundColor: scheme.onError,
                          )
                        : null,
                    onPressed: () => close(true),
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return result ?? false;
}
