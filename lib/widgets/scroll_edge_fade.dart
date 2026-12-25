import 'package:material_ui/material_ui.dart';

/// Softens a scrollable's leading and trailing edges while there is more
/// content to scroll past them.
///
/// The fade follows the [ScrollController]'s position: an edge only masks the
/// child while the scrollable can still travel in that direction, so the top
/// and bottom are never dimmed at rest. The builder receives the controller the
/// wrapper listens to and must hand it to the scroll view it returns.
class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({
    super.key,
    required this.builder,
    this.axis = Axis.vertical,
    this.extent = 28,
    this.controller,
  });

  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  final Axis axis;

  /// How far the fade reaches into the viewport, capped to the viewport size.
  final double extent;

  /// An existing controller to listen to. When omitted the wrapper owns one
  /// and hands it to [builder].
  final ScrollController? controller;

  @override
  State<ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

class _ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  late ScrollController _controller;
  bool _ownsController = false;
  bool _canScrollBackward = false;
  bool _canScrollForward = false;
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    _attachController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  void _attachController() {
    _controller = widget.controller ?? ScrollController();
    _ownsController = widget.controller == null;
    _controller.addListener(_handleScroll);
  }

  void _detachController() {
    _controller.removeListener(_handleScroll);
    if (_ownsController) _controller.dispose();
  }

  @override
  void didUpdateWidget(covariant ScrollEdgeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _detachController();
      _attachController();
      _scheduleSync();
    }
  }

  @override
  void dispose() {
    _detachController();
    super.dispose();
  }

  void _handleScroll() {
    _sync();
  }

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (mounted) _sync();
    });
  }

  void _sync() {
    if (!mounted || !_controller.hasClients) {
      return;
    }
    final positions = _controller.positions;
    if (positions.isEmpty) {
      return;
    }
    final position = positions.last;
    if (!position.hasContentDimensions || !position.hasViewportDimension) {
      return;
    }
    final backward = position.pixels > position.minScrollExtent + 0.5;
    final forward = position.pixels < position.maxScrollExtent - 0.5;
    if (backward == _canScrollBackward && forward == _canScrollForward) {
      return;
    }
    setState(() {
      _canScrollBackward = backward;
      _canScrollForward = forward;
    });
  }

  @override
  Widget build(BuildContext context) {
    final content = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _scheduleSync();
        return false;
      },
      child: widget.builder(context, _controller),
    );
    final position = _controller.hasClients ? _controller.position : null;
    final axisDirection =
        position?.axisDirection ??
        (widget.axis == Axis.vertical
            ? AxisDirection.down
            : AxisDirection.right);
    final reversed =
        axisDirection == AxisDirection.up ||
        axisDirection == AxisDirection.left;
    final hasPhysicalLeading = reversed
        ? _canScrollForward
        : _canScrollBackward;
    final hasPhysicalTrailing = reversed
        ? _canScrollBackward
        : _canScrollForward;
    if (!hasPhysicalLeading && !hasPhysicalTrailing) return content;
    final fallback = MediaQuery.sizeOf(context);
    final viewport = position?.hasViewportDimension == true
        ? position!.viewportDimension
        : (widget.axis == Axis.vertical ? fallback.height : fallback.width);
    final fraction = viewport <= 0
        ? 0.08
        : (widget.extent / viewport).clamp(0.02, 0.5).toDouble();

    final vertical = widget.axis == Axis.vertical;
    final leadingAlignment = vertical
        ? Alignment.topCenter
        : Alignment.centerLeft;
    final trailingAlignment = vertical
        ? Alignment.bottomCenter
        : Alignment.centerRight;

    final transparent = Colors.white.withValues(alpha: 0);
    late final LinearGradient gradient;
    if (hasPhysicalLeading && hasPhysicalTrailing) {
      gradient = LinearGradient(
        begin: leadingAlignment,
        end: trailingAlignment,
        colors: [transparent, Colors.white, Colors.white, transparent],
        stops: [0, fraction, 1 - fraction, 1],
      );
    } else if (hasPhysicalLeading) {
      gradient = LinearGradient(
        begin: leadingAlignment,
        end: trailingAlignment,
        colors: [transparent, Colors.white],
        stops: [0, fraction],
      );
    } else {
      gradient = LinearGradient(
        begin: leadingAlignment,
        end: trailingAlignment,
        colors: [Colors.white, transparent],
        stops: [1 - fraction, 1],
      );
    }

    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => gradient.createShader(
        Rect.fromLTWH(0, 0, bounds.width, bounds.height),
      ),
      child: content,
    );
  }
}
