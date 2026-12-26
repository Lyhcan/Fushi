import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:material_ui/material_ui.dart';

/// Immutable snapshot driving the isolated 120 Hz reader touch gesture OSD.
@immutable
class ReaderTouchOsdState {
  const ReaderTouchOsdState({
    required this.label,
    required this.icon,
    this.subtitle,
    this.progress,
    this.alignment = Alignment.topCenter,
  });

  final String label;
  final String? subtitle;
  final IconData icon;

  /// Optional normalized progress (`0.0..1.0`) rendered as a thin capsule bar.
  final double? progress;
  final Alignment alignment;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReaderTouchOsdState &&
          other.label == label &&
          other.subtitle == subtitle &&
          other.icon == icon &&
          other.progress == progress &&
          other.alignment == alignment);

  @override
  int get hashCode => Object.hash(label, subtitle, icon, progress, alignment);
}

/// Isolated 120 Hz OSD overlay driven purely by a [ValueListenable].
///
/// Always wrapped in `IgnorePointer` + `RepaintBoundary` and collapses to
/// `const SizedBox.shrink()` when idle (`macOS BUG-1692` safe).
class ReaderTouchOsdOverlay extends StatelessWidget {
  const ReaderTouchOsdOverlay({super.key, required this.stateListenable});

  final ValueListenable<ReaderTouchOsdState?> stateListenable;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: ValueListenableBuilder<ReaderTouchOsdState?>(
          valueListenable: stateListenable,
          builder: (BuildContext context, ReaderTouchOsdState? state, _) {
            if (state == null) return const SizedBox.shrink();
            final ColorScheme cs = Theme.of(context).colorScheme;
            final double? progress = state.progress?.clamp(0.0, 1.0).toDouble();
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                child: Align(
                  alignment: state.alignment,
                  child: DecoratedBox(
                    key: const ValueKey<String>('reader_touch_osd_capsule'),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.45),
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 112),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                FushiIcon(
                                  state.icon,
                                  size: 18,
                                  color: cs.onSurface,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    state.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: cs.onSurface,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (state.subtitle case final String sub
                                when sub.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 2),
                              Text(
                                sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                            if (progress != null) ...<Widget>[
                              const SizedBox(height: 8),
                              SizedBox(
                                width: 112,
                                height: 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: cs.onSurface.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: FractionallySizedBox(
                                      widthFactor: progress,
                                      heightFactor: 1,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: cs.primary,
                                          borderRadius: BorderRadius.circular(
                                            2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
