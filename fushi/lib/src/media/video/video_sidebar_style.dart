import 'dart:convert';
import 'dart:math' as math;

/// One-tap visual preset for the player sidebar (`Subtitles`, `Comments`,
/// `Chat`). Pure Dart (no `package:flutter/*` or `dart:ui`).
enum VideoSidebarStylePreset {
  followTheme('follow_theme'),
  minimal('minimal'),
  pureOled('pure_oled'),
  translucent('translucent'),
  custom('custom');

  const VideoSidebarStylePreset(this.storageValue);

  final String storageValue;

  static VideoSidebarStylePreset fromStorage(String? raw) {
    for (final VideoSidebarStylePreset value in values) {
      if (value.storageValue == raw) return value;
    }
    return VideoSidebarStylePreset.followTheme;
  }
}

/// Visual highlight treatment applied to the currently active subtitle cue.
enum VideoSidebarHighlightStyle {
  filledCard('filled_card'),
  softTint('soft_tint'),
  leftBar('left_bar'),
  textOnly('text_only');

  const VideoSidebarHighlightStyle(this.storageValue);

  final String storageValue;

  static VideoSidebarHighlightStyle fromStorage(String? raw) {
    for (final VideoSidebarHighlightStyle value in values) {
      if (value.storageValue == raw) return value;
    }
    return VideoSidebarHighlightStyle.filledCard;
  }
}

/// User-customizable actions in the `Subtitles` tab toolbar.
enum VideoSubtitleToolbarAction {
  search('search'),
  autoScroll('auto_scroll'),
  showEffects('show_effects'),
  tapLookup('tap_lookup'),
  fontSize('font_size'),
  switchSide('switch_side'),
  customizeSidebar('customize_sidebar');

  const VideoSubtitleToolbarAction(this.storageValue);

  final String storageValue;

  static VideoSubtitleToolbarAction? tryFromStorage(String? raw) {
    for (final VideoSubtitleToolbarAction value in values) {
      if (value.storageValue == raw) return value;
    }
    return null;
  }
}

/// Canonical default order of the `Subtitles` toolbar actions.
const List<VideoSubtitleToolbarAction> kDefaultVideoSubtitleToolbarOrder =
    <VideoSubtitleToolbarAction>[
      VideoSubtitleToolbarAction.search,
      VideoSubtitleToolbarAction.autoScroll,
      VideoSubtitleToolbarAction.showEffects,
      VideoSubtitleToolbarAction.tapLookup,
      VideoSubtitleToolbarAction.fontSize,
      VideoSubtitleToolbarAction.switchSide,
      VideoSubtitleToolbarAction.customizeSidebar,
    ];

/// Schema version for persisted JSON under `video_sidebar_style`.
const int kVideoSidebarStyleSchemaVersion = 1;

/// Masks a color integer down to 24-bit `0x00RRGGBB`.
int? normalizeRgb24(int? raw) {
  if (raw == null) return null;
  return raw & 0x00FFFFFF;
}

List<VideoSubtitleToolbarAction> _normalizeToolbarOrder(
  Iterable<VideoSubtitleToolbarAction>? raw,
) {
  final List<VideoSubtitleToolbarAction> result =
      <VideoSubtitleToolbarAction>[];
  if (raw != null) {
    for (final VideoSubtitleToolbarAction action in raw) {
      if (!result.contains(action)) {
        result.add(action);
      }
    }
  }
  for (final VideoSubtitleToolbarAction action
      in kDefaultVideoSubtitleToolbarOrder) {
    if (!result.contains(action)) {
      result.add(action);
    }
  }
  return List<VideoSubtitleToolbarAction>.unmodifiable(result);
}

Set<VideoSubtitleToolbarAction> _normalizeHiddenActions(
  Iterable<VideoSubtitleToolbarAction>? raw,
) {
  if (raw == null) return const <VideoSubtitleToolbarAction>{};
  final Set<VideoSubtitleToolbarAction> result = <VideoSubtitleToolbarAction>{};
  for (final VideoSubtitleToolbarAction action in raw) {
    // Never allow hiding Customize sidebar so the user can never lose access.
    if (action == VideoSubtitleToolbarAction.customizeSidebar) continue;
    result.add(action);
  }
  return Set<VideoSubtitleToolbarAction>.unmodifiable(result);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  return a.containsAll(b);
}

/// Pure-Dart persisted configuration for sidebar appearance, clean mode, and
/// customizable `Subtitles` toolbar buttons.
class VideoSidebarStyleConfig {
  const VideoSidebarStyleConfig({
    this.preset = VideoSidebarStylePreset.followTheme,
    this.highlightStyle = VideoSidebarHighlightStyle.filledCard,
    this.showTimestamps = true,
    this.showSubtitleToolbar = true,
    this.translucentSurface = false,
    this.surfaceColorRgb,
    this.accentColorRgb,
    this.textColorRgb,
    this.timestampColorRgb,
    this.toolbarOrder = kDefaultVideoSubtitleToolbarOrder,
    this.hiddenToolbarActions = const <VideoSubtitleToolbarAction>{},
  });

  /// Factory default — 100% visually identical to the native app theme.
  static const VideoSidebarStyleConfig defaults = VideoSidebarStyleConfig();

  final VideoSidebarStylePreset preset;
  final VideoSidebarHighlightStyle highlightStyle;
  final bool showTimestamps;
  final bool showSubtitleToolbar;

  /// Whether the sidebar should float over the video edge in landscape using
  /// a translucent scrim. Strictly `false` for `followTheme`, `minimal`, and
  /// `pureOled`.
  final bool translucentSurface;

  /// Optional 24-bit RGB overrides (`0x00RRGGBB`). `null` = Auto / Theme.
  final int? surfaceColorRgb;
  final int? accentColorRgb;
  final int? textColorRgb;
  final int? timestampColorRgb;

  final List<VideoSubtitleToolbarAction> toolbarOrder;
  final Set<VideoSubtitleToolbarAction> hiddenToolbarActions;

  /// Normalized copy ensuring all actions exist once and `customizeSidebar` is
  /// never hidden.
  VideoSidebarStyleConfig normalized() => VideoSidebarStyleConfig(
    preset: preset,
    highlightStyle: highlightStyle,
    showTimestamps: showTimestamps,
    showSubtitleToolbar: showSubtitleToolbar,
    translucentSurface:
        preset == VideoSidebarStylePreset.translucent ||
        (preset == VideoSidebarStylePreset.custom && translucentSurface),
    surfaceColorRgb: normalizeRgb24(surfaceColorRgb),
    accentColorRgb: normalizeRgb24(accentColorRgb),
    textColorRgb: normalizeRgb24(textColorRgb),
    timestampColorRgb: normalizeRgb24(timestampColorRgb),
    toolbarOrder: _normalizeToolbarOrder(toolbarOrder),
    hiddenToolbarActions: _normalizeHiddenActions(hiddenToolbarActions),
  );

  /// Whether every field matches the untouched factory default.
  bool get isFactoryDefault =>
      preset == VideoSidebarStylePreset.followTheme &&
      highlightStyle == VideoSidebarHighlightStyle.filledCard &&
      showTimestamps &&
      showSubtitleToolbar &&
      !translucentSurface &&
      surfaceColorRgb == null &&
      accentColorRgb == null &&
      textColorRgb == null &&
      timestampColorRgb == null &&
      _listEquals(toolbarOrder, kDefaultVideoSubtitleToolbarOrder) &&
      hiddenToolbarActions.isEmpty;

  /// Whether this style requests landscape overlay mode (`overlayMode: true`).
  /// Guaranteed `false` for `followTheme`, `minimal`, and `pureOled`.
  bool get usesTranslucentOverlay =>
      preset == VideoSidebarStylePreset.translucent ||
      (preset == VideoSidebarStylePreset.custom && translucentSurface);

  /// Whether appearance colors/surface follow the native app theme untouched.
  bool get isFollowThemeAppearance =>
      preset == VideoSidebarStylePreset.followTheme &&
      highlightStyle == VideoSidebarHighlightStyle.filledCard &&
      !translucentSurface &&
      surfaceColorRgb == null &&
      accentColorRgb == null &&
      textColorRgb == null &&
      timestampColorRgb == null;

  /// Applies a preset while preserving clean-mode and toolbar preferences.
  VideoSidebarStyleConfig applyPreset(VideoSidebarStylePreset target) {
    switch (target) {
      case VideoSidebarStylePreset.followTheme:
        return copyWith(
          preset: VideoSidebarStylePreset.followTheme,
          highlightStyle: VideoSidebarHighlightStyle.filledCard,
          translucentSurface: false,
          clearSurfaceColor: true,
          clearAccentColor: true,
          clearTextColor: true,
          clearTimestampColor: true,
        );
      case VideoSidebarStylePreset.minimal:
        return copyWith(
          preset: VideoSidebarStylePreset.minimal,
          highlightStyle: VideoSidebarHighlightStyle.leftBar,
          translucentSurface: false,
          clearSurfaceColor: true,
          clearAccentColor: true,
          clearTextColor: true,
          clearTimestampColor: true,
        );
      case VideoSidebarStylePreset.pureOled:
        return copyWith(
          preset: VideoSidebarStylePreset.pureOled,
          highlightStyle: VideoSidebarHighlightStyle.softTint,
          translucentSurface: false,
          surfaceColorRgb: 0x000000,
          clearAccentColor: true,
          textColorRgb: 0xF5F5F5,
          timestampColorRgb: 0x9E9E9E,
        );
      case VideoSidebarStylePreset.translucent:
        return copyWith(
          preset: VideoSidebarStylePreset.translucent,
          highlightStyle: VideoSidebarHighlightStyle.softTint,
          translucentSurface: true,
          clearSurfaceColor: true,
          clearAccentColor: true,
          clearTextColor: true,
          clearTimestampColor: true,
        );
      case VideoSidebarStylePreset.custom:
        return copyWith(preset: VideoSidebarStylePreset.custom);
    }
  }

  /// Resets appearance back to `Follow app theme`, preserving layout & toolbar
  /// toggles.
  VideoSidebarStyleConfig resetToTheme() =>
      applyPreset(VideoSidebarStylePreset.followTheme);

  /// Updates the active subtitle highlight style and auto-promotes preset to
  /// `custom` when diverging from the current preset's default.
  VideoSidebarStyleConfig withHighlightStyle(
    VideoSidebarHighlightStyle nextStyle,
  ) {
    if (nextStyle == highlightStyle) return this;
    return copyWith(
      preset: VideoSidebarStylePreset.custom,
      highlightStyle: nextStyle,
      translucentSurface: usesTranslucentOverlay,
    );
  }

  /// Updates one or more color overrides and auto-promotes preset to `custom`.
  VideoSidebarStyleConfig withColorOverride({
    int? surfaceColorRgb,
    bool clearSurfaceColor = false,
    int? accentColorRgb,
    bool clearAccentColor = false,
    int? textColorRgb,
    bool clearTextColor = false,
    int? timestampColorRgb,
    bool clearTimestampColor = false,
  }) => copyWith(
    preset: VideoSidebarStylePreset.custom,
    translucentSurface: usesTranslucentOverlay,
    surfaceColorRgb: surfaceColorRgb,
    clearSurfaceColor: clearSurfaceColor,
    accentColorRgb: accentColorRgb,
    clearAccentColor: clearAccentColor,
    textColorRgb: textColorRgb,
    clearTextColor: clearTextColor,
    timestampColorRgb: timestampColorRgb,
    clearTimestampColor: clearTimestampColor,
  );

  /// Sets whether [action] is visible in the `Subtitles` toolbar.
  /// [VideoSubtitleToolbarAction.customizeSidebar] can never be hidden.
  VideoSidebarStyleConfig withToolbarActionVisible(
    VideoSubtitleToolbarAction action,
    bool visible,
  ) {
    if (action == VideoSubtitleToolbarAction.customizeSidebar) {
      return this;
    }
    final Set<VideoSubtitleToolbarAction> nextHidden =
        Set<VideoSubtitleToolbarAction>.from(hiddenToolbarActions);
    if (visible) {
      nextHidden.remove(action);
    } else {
      nextHidden.add(action);
    }
    return copyWith(hiddenToolbarActions: _normalizeHiddenActions(nextHidden));
  }

  /// Moves [action] up (`delta == -1`) or down (`delta == +1`) in toolbar
  /// priority order.
  VideoSidebarStyleConfig moveToolbarAction(
    VideoSubtitleToolbarAction action,
    int delta,
  ) {
    final List<VideoSubtitleToolbarAction> nextOrder =
        List<VideoSubtitleToolbarAction>.from(
          _normalizeToolbarOrder(toolbarOrder),
        );
    final int currentIndex = nextOrder.indexOf(action);
    if (currentIndex < 0) return this;
    final int targetIndex = (currentIndex + delta).clamp(
      0,
      nextOrder.length - 1,
    );
    if (targetIndex == currentIndex) return this;
    final VideoSubtitleToolbarAction moved = nextOrder.removeAt(currentIndex);
    nextOrder.insert(targetIndex, moved);
    return copyWith(toolbarOrder: List.unmodifiable(nextOrder));
  }

  VideoSidebarStyleConfig copyWith({
    VideoSidebarStylePreset? preset,
    VideoSidebarHighlightStyle? highlightStyle,
    bool? showTimestamps,
    bool? showSubtitleToolbar,
    bool? translucentSurface,
    int? surfaceColorRgb,
    bool clearSurfaceColor = false,
    int? accentColorRgb,
    bool clearAccentColor = false,
    int? textColorRgb,
    bool clearTextColor = false,
    int? timestampColorRgb,
    bool clearTimestampColor = false,
    List<VideoSubtitleToolbarAction>? toolbarOrder,
    Set<VideoSubtitleToolbarAction>? hiddenToolbarActions,
  }) {
    final VideoSidebarStylePreset nextPreset = preset ?? this.preset;
    final bool nextTranslucent =
        translucentSurface ??
        (nextPreset == VideoSidebarStylePreset.translucent
            ? true
            : (nextPreset == VideoSidebarStylePreset.custom
                  ? this.translucentSurface
                  : false));
    return VideoSidebarStyleConfig(
      preset: nextPreset,
      highlightStyle: highlightStyle ?? this.highlightStyle,
      showTimestamps: showTimestamps ?? this.showTimestamps,
      showSubtitleToolbar: showSubtitleToolbar ?? this.showSubtitleToolbar,
      translucentSurface:
          nextPreset == VideoSidebarStylePreset.translucent ||
          (nextPreset == VideoSidebarStylePreset.custom && nextTranslucent),
      surfaceColorRgb: clearSurfaceColor
          ? null
          : normalizeRgb24(surfaceColorRgb ?? this.surfaceColorRgb),
      accentColorRgb: clearAccentColor
          ? null
          : normalizeRgb24(accentColorRgb ?? this.accentColorRgb),
      textColorRgb: clearTextColor
          ? null
          : normalizeRgb24(textColorRgb ?? this.textColorRgb),
      timestampColorRgb: clearTimestampColor
          ? null
          : normalizeRgb24(timestampColorRgb ?? this.timestampColorRgb),
      toolbarOrder: _normalizeToolbarOrder(toolbarOrder ?? this.toolbarOrder),
      hiddenToolbarActions: _normalizeHiddenActions(
        hiddenToolbarActions ?? this.hiddenToolbarActions,
      ),
    );
  }

  /// Encodes to compact versioned JSON (`v1`). Returns `''` for the untouched
  /// factory default so sync payloads stay minimal.
  String toStorageJson() {
    final VideoSidebarStyleConfig clean = normalized();
    if (clean.isFactoryDefault) return '';
    final Map<String, Object?> map = <String, Object?>{
      'v': kVideoSidebarStyleSchemaVersion,
      'p': clean.preset.storageValue,
      'h': clean.highlightStyle.storageValue,
      'ts': clean.showTimestamps,
      'tb': clean.showSubtitleToolbar,
      if (clean.translucentSurface) 'tr': true,
      if (clean.surfaceColorRgb != null) 'sc': clean.surfaceColorRgb,
      if (clean.accentColorRgb != null) 'ac': clean.accentColorRgb,
      if (clean.textColorRgb != null) 'tx': clean.textColorRgb,
      if (clean.timestampColorRgb != null) 'tc': clean.timestampColorRgb,
      if (!_listEquals(clean.toolbarOrder, kDefaultVideoSubtitleToolbarOrder))
        'to': <String>[
          for (final VideoSubtitleToolbarAction a in clean.toolbarOrder)
            a.storageValue,
        ],
      if (clean.hiddenToolbarActions.isNotEmpty)
        'th': <String>[
          for (final VideoSubtitleToolbarAction a
              in kDefaultVideoSubtitleToolbarOrder)
            if (clean.hiddenToolbarActions.contains(a)) a.storageValue,
        ],
    };
    return jsonEncode(map);
  }

  /// Parses persisted JSON safely. Empty, malformed, or unknown values fall
  /// back to [defaults] without throwing.
  static VideoSidebarStyleConfig fromStorageJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return defaults;
      final VideoSidebarStylePreset preset =
          VideoSidebarStylePreset.fromStorage(decoded['p'] as String?);
      final VideoSidebarHighlightStyle highlight =
          VideoSidebarHighlightStyle.fromStorage(decoded['h'] as String?);
      final bool showTimestamps = decoded['ts'] is bool
          ? decoded['ts']! as bool
          : true;
      final bool showSubtitleToolbar = decoded['tb'] is bool
          ? decoded['tb']! as bool
          : true;
      final bool translucentSurface = decoded['tr'] is bool
          ? decoded['tr']! as bool
          : (preset == VideoSidebarStylePreset.translucent);

      int? readRgb(String key) {
        final Object? v = decoded[key];
        if (v is num) return normalizeRgb24(v.toInt());
        if (v is String) {
          final String trimmed = v.trim();
          final RegExpMatch? match = RegExp(
            r'^#?([0-9a-fA-F]{6})$',
          ).firstMatch(trimmed);
          if (match != null) {
            return int.parse(match.group(1)!, radix: 16);
          }
        }
        return null;
      }

      List<VideoSubtitleToolbarAction>? order;
      final Object? rawOrder = decoded['to'];
      if (rawOrder is List<Object?>) {
        order = <VideoSubtitleToolbarAction>[];
        for (final Object? entry in rawOrder) {
          if (entry is String) {
            final VideoSubtitleToolbarAction? parsed =
                VideoSubtitleToolbarAction.tryFromStorage(entry);
            if (parsed != null) order.add(parsed);
          }
        }
      }

      Set<VideoSubtitleToolbarAction>? hidden;
      final Object? rawHidden = decoded['th'];
      if (rawHidden is List<Object?>) {
        hidden = <VideoSubtitleToolbarAction>{};
        for (final Object? entry in rawHidden) {
          if (entry is String) {
            final VideoSubtitleToolbarAction? parsed =
                VideoSubtitleToolbarAction.tryFromStorage(entry);
            if (parsed != null) hidden.add(parsed);
          }
        }
      }

      return VideoSidebarStyleConfig(
        preset: preset,
        highlightStyle: highlight,
        showTimestamps: showTimestamps,
        showSubtitleToolbar: showSubtitleToolbar,
        translucentSurface: translucentSurface,
        surfaceColorRgb: readRgb('sc'),
        accentColorRgb: readRgb('ac'),
        textColorRgb: readRgb('tx'),
        timestampColorRgb: readRgb('tc'),
        toolbarOrder: _normalizeToolbarOrder(order),
        hiddenToolbarActions: _normalizeHiddenActions(hidden),
      ).normalized();
    } catch (_) {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoSidebarStyleConfig &&
        other.preset == preset &&
        other.highlightStyle == highlightStyle &&
        other.showTimestamps == showTimestamps &&
        other.showSubtitleToolbar == showSubtitleToolbar &&
        other.translucentSurface == translucentSurface &&
        other.surfaceColorRgb == surfaceColorRgb &&
        other.accentColorRgb == accentColorRgb &&
        other.textColorRgb == textColorRgb &&
        other.timestampColorRgb == timestampColorRgb &&
        _listEquals(other.toolbarOrder, toolbarOrder) &&
        _setEquals(other.hiddenToolbarActions, hiddenToolbarActions);
  }

  @override
  int get hashCode => Object.hash(
    preset,
    highlightStyle,
    showTimestamps,
    showSubtitleToolbar,
    translucentSurface,
    surfaceColorRgb,
    accentColorRgb,
    textColorRgb,
    timestampColorRgb,
    Object.hashAll(toolbarOrder),
    Object.hashAll(
      kDefaultVideoSubtitleToolbarOrder.where(hiddenToolbarActions.contains),
    ),
  );
}

/// Resolves the ordered list of visible `Subtitles` toolbar actions shared by
/// both the M3E (`FushiAdaptiveActionStrip`) and Classic/Glass (`FushiToolbar`)
/// renderers.
List<VideoSubtitleToolbarAction> resolveVisibleSubtitleToolbarActions(
  VideoSidebarStyleConfig config, {
  required bool supportsSwitchSide,
  required bool supportsShowEffects,
  required bool supportsTapLookup,
  required bool supportsFontSize,
  required bool supportsCustomize,
}) {
  final List<VideoSubtitleToolbarAction> order = _normalizeToolbarOrder(
    config.toolbarOrder,
  );
  final Set<VideoSubtitleToolbarAction> hidden = _normalizeHiddenActions(
    config.hiddenToolbarActions,
  );
  final List<VideoSubtitleToolbarAction> visible =
      <VideoSubtitleToolbarAction>[];
  for (final VideoSubtitleToolbarAction action in order) {
    if (action != VideoSubtitleToolbarAction.customizeSidebar &&
        hidden.contains(action)) {
      continue;
    }
    switch (action) {
      case VideoSubtitleToolbarAction.search:
      case VideoSubtitleToolbarAction.autoScroll:
        visible.add(action);
      case VideoSubtitleToolbarAction.showEffects:
        if (supportsShowEffects) visible.add(action);
      case VideoSubtitleToolbarAction.tapLookup:
        if (supportsTapLookup) visible.add(action);
      case VideoSubtitleToolbarAction.fontSize:
        if (supportsFontSize) visible.add(action);
      case VideoSubtitleToolbarAction.switchSide:
        if (supportsSwitchSide) visible.add(action);
      case VideoSubtitleToolbarAction.customizeSidebar:
        if (supportsCustomize) visible.add(action);
    }
  }
  return List<VideoSubtitleToolbarAction>.unmodifiable(visible);
}

// ── WCAG 2.1 pure-Dart luminance & contrast helpers ─────────────────────────

double _linearizeChannel(int channel) {
  final double srgb = channel / 255.0;
  if (srgb <= 0.03928) return srgb / 12.92;
  return math.pow((srgb + 0.055) / 1.055, 2.4).toDouble();
}

/// Relative luminance (0.0 .. 1.0) per WCAG 2.1 for a 24-bit RGB integer.
double relativeLuminanceRgb(int rgb) {
  final int r = (rgb >> 16) & 0xFF;
  final int g = (rgb >> 8) & 0xFF;
  final int b = rgb & 0xFF;
  return 0.2126 * _linearizeChannel(r) +
      0.7152 * _linearizeChannel(g) +
      0.0722 * _linearizeChannel(b);
}

/// Contrast ratio (1.0 .. 21.0) between two 24-bit RGB colors per WCAG 2.1.
double contrastRatioRgb(int fgRgb, int bgRgb) {
  final double l1 = relativeLuminanceRgb(fgRgb);
  final double l2 = relativeLuminanceRgb(bgRgb);
  final double lighter = math.max(l1, l2);
  final double darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

/// Alpha-composites a translucent foreground color (`alpha` in 0..1) over an
/// opaque backdrop RGB color.
int compositeRgbOverBackdrop({
  required int overlayRgb,
  required double alpha,
  required int backdropRgb,
}) {
  final double a = alpha.clamp(0.0, 1.0);
  int blend(int shift) {
    final int o = (overlayRgb >> shift) & 0xFF;
    final int b = (backdropRgb >> shift) & 0xFF;
    return (o * a + b * (1.0 - a)).round().clamp(0, 255);
  }

  return (blend(16) << 16) | (blend(8) << 8) | blend(0);
}

int _lerpRgb(int fromRgb, int toRgb, double t) {
  final double c = t.clamp(0.0, 1.0);
  int lerpChannel(int shift) {
    final int a = (fromRgb >> shift) & 0xFF;
    final int b = (toRgb >> shift) & 0xFF;
    return (a + (b - a) * c).round().clamp(0, 255);
  }

  return (lerpChannel(16) << 16) | (lerpChannel(8) << 8) | lerpChannel(0);
}

/// Returns `true` if [foregroundRgb] falls below [minRatio] against
/// [backgroundRgb].
bool needsContrastProtection({
  required int foregroundRgb,
  required int backgroundRgb,
  double minRatio = 4.5,
}) => contrastRatioRgb(foregroundRgb, backgroundRgb) < minRatio;

/// Ensures [preferredRgb] achieves at least [minRatio] contrast against
/// [backgroundRgb]. If it already passes, returns [preferredRgb] untouched.
/// Otherwise nudges it toward `#FFFFFF` or `#121212` (whichever produces higher
/// contrast against [backgroundRgb]).
int ensureReadableForegroundRgb({
  required int preferredRgb,
  required int backgroundRgb,
  double minRatio = 4.5,
}) {
  final int pref = preferredRgb & 0x00FFFFFF;
  final int bg = backgroundRgb & 0x00FFFFFF;
  if (contrastRatioRgb(pref, bg) >= minRatio) {
    return pref;
  }
  const int white = 0xFFFFFF;
  const int dark = 0x121212;
  final int target = contrastRatioRgb(white, bg) >= contrastRatioRgb(dark, bg)
      ? white
      : dark;
  for (int step = 1; step <= 20; step++) {
    final int candidate = _lerpRgb(pref, target, step / 20.0);
    if (contrastRatioRgb(candidate, bg) >= minRatio) {
      return candidate;
    }
  }
  return target;
}
