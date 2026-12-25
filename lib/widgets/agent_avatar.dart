import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:persynth/auth/solar_auth_service.dart';
import 'package:persynth/personality/personality_network.dart';
import 'package:persynth/personality/personality_service.dart';
import 'package:persynth/theme/app_theme.dart';

/// Mood variants for agents that ship bundled character artwork.
enum AgentAvatarMood { idle, thinking, done, happy, angry }

const _bundledAgentSprites = <String, Map<AgentAvatarMood, String>>{
  'michan': {
    AgentAvatarMood.idle: 'assets/agents/michan/idle.webp',
    AgentAvatarMood.thinking: 'assets/agents/michan/thinking.webp',
    AgentAvatarMood.done: 'assets/agents/michan/done.webp',
    AgentAvatarMood.happy: 'assets/agents/michan/happy.webp',
    AgentAvatarMood.angry: 'assets/agents/michan/angry.webp',
  },
};

String? _bundledSpriteForAgent(String? agentId, AgentAvatarMood mood) {
  final normalized = agentId?.trim().toLowerCase() ?? '';
  if (normalized.isEmpty) return null;
  for (final entry in _bundledAgentSprites.entries) {
    if (normalized == entry.key || normalized.contains(entry.key)) {
      return entry.value[mood] ?? entry.value[AgentAvatarMood.idle];
    }
  }
  return null;
}

/// Deterministic accent tones for agents, inspired by Grok Bot's distinct
/// per-agent avatars while staying soft enough for Persynth's dawn/dusk
/// palette. Each entry is `(lightFill, lightInk, darkFill, darkInk)`.
const _agentAvatarTones = <(Color, Color, Color, Color)>[
  (Color(0xFFE7DEFB), Color(0xFF4C2889), Color(0xFF362859), Color(0xFFD9C7FF)),
  (Color(0xFFD9ECFC), Color(0xFF174F82), Color(0xFF1C3852), Color(0xFFB5DCFF)),
  (Color(0xFFD7F2E3), Color(0xFF175C3B), Color(0xFF1B3F2E), Color(0xFFAEE8C8)),
  (Color(0xFFF6E4C8), Color(0xFF7A4300), Color(0xFF463314), Color(0xFFFBD38D)),
  (Color(0xFFFADFD8), Color(0xFF832D1B), Color(0xFF4A251E), Color(0xFFFFC1B3)),
  (Color(0xFFD6F0EE), Color(0xFF155855), Color(0xFF1B3D3B), Color(0xFFA9E4DF)),
  (Color(0xFFE1E5FB), Color(0xFF2E3B8A), Color(0xFF252B52), Color(0xFFC3CBFF)),
  (Color(0xFFF7DDE9), Color(0xFF7E244F), Color(0xFF472134), Color(0xFFFFBDD9)),
];

(Color fill, Color ink) _toneForAgent(
  String? agentId,
  ColorScheme scheme,
  Brightness brightness,
) {
  if (agentId == null || agentId.isEmpty) {
    return (scheme.surfaceContainerHigh, scheme.onSurface);
  }
  var hash = 0;
  for (final codeUnit in agentId.codeUnits) {
    hash = (hash * 31 + codeUnit) & 0x7fffffff;
  }
  final tone = _agentAvatarTones[hash % _agentAvatarTones.length];
  return brightness == Brightness.dark
      ? (tone.$3, tone.$4)
      : (tone.$1, tone.$2);
}

/// The live status of a companion: idle (green) or answering (pulsing).
class AgentStatusDot extends StatefulWidget {
  const AgentStatusDot({super.key, required this.busy, this.size = 10});

  final bool busy;
  final double size;

  @override
  State<AgentStatusDot> createState() => _AgentStatusDotState();
}

class _AgentStatusDotState extends State<AgentStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.busy) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant AgentStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.busy && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final unit = widget.size / 10;
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.busy)
            AnimatedBuilder(
              animation: _controller,
              builder: (context, child) => Container(
                width: 10 * (0.4 + _controller.value * 0.6) * unit,
                height: 10 * (0.4 + _controller.value * 0.6) * unit,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary.withValues(
                    alpha: 0.6 - _controller.value * 0.6,
                  ),
                ),
              ),
            ),
          Container(
            width: 8 * unit,
            height: 8 * unit,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.busy ? scheme.primary : Colors.green,
            ),
          ),
        ],
      ),
    );
  }
}

/// A companion's face in a round chip, tinted per agent so multiple agents are
/// recognizable at a glance in the sidebar and mobile hub.
class AgentAvatar extends StatelessWidget {
  const AgentAvatar({
    super.key,
    required this.size,
    required this.busy,
    this.agentId,
    this.mood,
    this.ringColor,
    this.showPresence = true,
    this.hasAttention = false,
  });

  final double size;
  final bool busy;
  final String? agentId;
  final AgentAvatarMood? mood;
  final Color? ringColor;
  final bool showPresence;
  final bool hasAttention;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (fill, ink) = _toneForAgent(agentId, scheme, theme.brightness);
    final dotSize = size >= 52 ? 13.0 : (size <= 32 ? 9.0 : 10.0);
    final effectiveMood =
        mood ?? (busy ? AgentAvatarMood.thinking : AgentAvatarMood.idle);
    final spriteAsset = _bundledSpriteForAgent(agentId, effectiveMood);

    final fallbackFace = Text(
      busy ? '0.o' : '0.0',
      maxLines: 1,
      style: TextStyle(
        fontFamily: PersynthFonts.sans,
        fontSize: size * 0.34,
        fontWeight: FontWeight.w700,
        height: 1,
        letterSpacing: -size * 0.02,
        color: ink,
      ),
    );

    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
            clipBehavior: Clip.antiAlias,
            child: spriteAsset != null
                ? Image.asset(
                    spriteAsset,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                    errorBuilder: (_, _, _) => Center(child: fallbackFace),
                  )
                : fallbackFace,
          ),
          if (hasAttention)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ringColor ?? scheme.surface,
                ),
                child: Container(
                  width: dotSize * 0.85,
                  height: dotSize * 0.85,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary,
                  ),
                ),
              ),
            )
          else if (showPresence)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ringColor ?? scheme.surface,
                ),
                child: AgentStatusDot(busy: busy, size: dotSize),
              ),
            ),
        ],
      ),
    );
  }
}

/// The signed-in Solar Network account's avatar, decoded to its rendered size
/// and falling back to a quiet person icon when no picture is set.
class AccountAvatar extends ConsumerWidget {
  const AccountAvatar({super.key, this.user, this.size = 36});

  final SolarUser? user;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final radius = size / 2;
    final fallback = Icon(
      Symbols.person_rounded,
      size: size * 0.55,
      color: scheme.onPrimaryContainer,
    );
    final pictureId = user?.pictureId;
    final token = ref.watch(solarAccessTokenProvider).value?.trim() ?? '';
    if (pictureId == null || token.isEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: scheme.primaryContainer,
        child: fallback,
      );
    }
    final provider = NetworkImage(
      user!.pictureUrl ??
          PersonalityCoreService.driveFileUrl(
            ref.watch(personalityDriveBaseUrlProvider),
            pictureId,
          ),
      headers: {'Authorization': 'Bearer $token'},
    );
    return CircleAvatar(
      radius: radius,
      backgroundColor: scheme.primaryContainer,
      foregroundImage: ResizeImage(
        provider,
        width: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        policy: ResizeImagePolicy.fit,
      ),
      onForegroundImageError: (_, _) {},
      child: fallback,
    );
  }
}
