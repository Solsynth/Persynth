import 'dart:async';

import 'package:flutter/material.dart';

/// The overlay every island surface is inserted into: the sheets and the
/// snackbars `island_ui_foundation` draws reach it through a static it is
/// configured with, so a snackbar raised outside a widget tree still lands on
/// screen.
final globalOverlay = GlobalKey<OverlayState>();

/// Shows a dialog over the app-wide overlay without needing a Navigator
/// ancestor, matching Solian's overlay dialog contract.
Future<T?> showOverlayDialog<T>({
  required Widget Function(BuildContext context, void Function(T? result) close)
  builder,
  bool barrierDismissible = true,
}) {
  final completer = Completer<T?>();
  final state = globalOverlay.currentState;
  if (state == null) return Future<T?>.value();

  late final OverlayEntry entry;
  var closed = false;
  void close(T? result) {
    if (closed) return;
    closed = true;
    entry.remove();
    if (!completer.isCompleted) completer.complete(result);
  }

  entry = OverlayEntry(
    builder: (context) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: barrierDismissible ? () => close(null) : null,
            behavior: HitTestBehavior.opaque,
            child: const ColoredBox(color: Colors.black54),
          ),
        ),
        Center(
          child: Builder(
            builder: (dialogContext) => Material(
              type: MaterialType.transparency,
              child: builder(dialogContext, close),
            ),
          ),
        ),
      ],
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!closed && globalOverlay.currentState != null) {
      globalOverlay.currentState!.insert(entry);
    } else if (!closed) {
      closed = true;
      if (!completer.isCompleted) completer.complete(null);
    }
  });
  return completer.future;
}
