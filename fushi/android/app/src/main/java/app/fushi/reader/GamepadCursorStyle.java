package app.fushi.reader;

import java.util.Objects;

/**
 * Immutable visual configuration for {@link GamepadCursorView}.
 *
 * <p>Round 2 settings will plug directly into this contract via
 * {@code syncCursorStyle}. Defaults match Dart's {@code _VirtualCursorPainter}
 * pixel-for-pixel so switching between Flutter (Desktop/iOS) and native Android
 * looks identical.
 */
public final class GamepadCursorStyle {
    public static final String STYLE_RING_DOT = "ring_dot";
    public static final String STYLE_DOT = "dot";
    public static final String STYLE_POINTER = "pointer";
    public static final String STYLE_CROSSHAIR = "crosshair";

    public static final float DEFAULT_SIZE_DP = 48.0f;
    public static final float POINTER_BASE_SIZE_DP = 64.0f;
    public static final float MIN_SIZE_DP = 24.0f;
    public static final float MAX_SIZE_DP = 128.0f;

    public static final float DEFAULT_SIZE_SCALE = 1.0f;
    public static final float MIN_SIZE_SCALE = 0.60f;
    public static final float MAX_SIZE_SCALE = 2.00f;

    public static final int DEFAULT_COLOR_ARGB = 0xF5FFFFFF;
    public static final int DEFAULT_PRESSED_COLOR_ARGB = 0xFFE0F2FE;
    public static final int DEFAULT_PRESSED_FILL_ARGB = 0x4438BDF8;
    public static final int DEFAULT_OUTLINE_COLOR_ARGB = 0x99000000;
    public static final int DEFAULT_CENTER_HALO_COLOR_ARGB = 0xB3000000;
    public static final int DEFAULT_CENTER_DOT_COLOR_ARGB = 0xFFFFFFFF;

    public static final float DEFAULT_OPACITY = 1.0f;
    public static final float MIN_OPACITY = 0.35f;
    public static final float MAX_OPACITY = 1.0f;

    public static final float DEFAULT_OUTLINE_SCALE = 1.0f;
    public static final float MIN_OUTLINE_SCALE = 0.50f;
    public static final float MAX_OUTLINE_SCALE = 2.00f;

    public static final boolean DEFAULT_CLICK_FEEDBACK = true;

    public static final GamepadCursorStyle DEFAULT = new GamepadCursorStyle(
            STYLE_RING_DOT,
            DEFAULT_SIZE_DP,
            DEFAULT_SIZE_SCALE,
            DEFAULT_COLOR_ARGB,
            DEFAULT_PRESSED_COLOR_ARGB,
            DEFAULT_PRESSED_FILL_ARGB,
            DEFAULT_OUTLINE_COLOR_ARGB,
            DEFAULT_CENTER_HALO_COLOR_ARGB,
            DEFAULT_CENTER_DOT_COLOR_ARGB,
            DEFAULT_OPACITY,
            DEFAULT_OUTLINE_SCALE,
            DEFAULT_CLICK_FEEDBACK);

    public final String style;
    public final float sizeDp;
    public final float sizeScale;
    public final int colorArgb;
    public final int pressedColorArgb;
    public final int pressedFillArgb;
    public final int outlineColorArgb;
    public final int centerHaloColorArgb;
    public final int centerDotColorArgb;
    public final float opacity;
    public final float outlineScale;
    public final boolean clickFeedback;

    public GamepadCursorStyle(
            String style,
            float sizeDp,
            int colorArgb,
            int pressedColorArgb,
            int pressedFillArgb,
            float opacity) {
        this(
                style,
                sizeDp,
                clampFinite(sizeDp / DEFAULT_SIZE_DP, DEFAULT_SIZE_SCALE, MIN_SIZE_SCALE, MAX_SIZE_SCALE),
                colorArgb,
                pressedColorArgb,
                pressedFillArgb,
                DEFAULT_OUTLINE_COLOR_ARGB,
                DEFAULT_CENTER_HALO_COLOR_ARGB,
                DEFAULT_CENTER_DOT_COLOR_ARGB,
                opacity,
                DEFAULT_OUTLINE_SCALE,
                DEFAULT_CLICK_FEEDBACK);
    }

    public GamepadCursorStyle(
            String style,
            float sizeDp,
            float sizeScale,
            int colorArgb,
            int pressedColorArgb,
            int pressedFillArgb,
            int outlineColorArgb,
            int centerHaloColorArgb,
            int centerDotColorArgb,
            float opacity,
            float outlineScale,
            boolean clickFeedback) {
        final String resolvedStyle = normalizeStyle(style);
        final float resolvedScale =
                clampFinite(sizeScale, DEFAULT_SIZE_SCALE, MIN_SIZE_SCALE, MAX_SIZE_SCALE);
        final float minBoxForStyle = STYLE_POINTER.equals(resolvedStyle)
                ? Math.min(MAX_SIZE_DP, POINTER_BASE_SIZE_DP * resolvedScale)
                : MIN_SIZE_DP;
        final float baseDp = STYLE_POINTER.equals(resolvedStyle)
                ? POINTER_BASE_SIZE_DP * resolvedScale
                : DEFAULT_SIZE_DP * resolvedScale;
        final float requestedDp = Float.isNaN(sizeDp) || Float.isInfinite(sizeDp) || sizeDp <= 0f
                ? baseDp
                : Math.max(sizeDp, minBoxForStyle);

        this.style = resolvedStyle;
        this.sizeScale = resolvedScale;
        this.sizeDp = clampFinite(requestedDp, baseDp, MIN_SIZE_DP, MAX_SIZE_DP);
        this.colorArgb = colorArgb;
        this.pressedColorArgb = pressedColorArgb;
        this.pressedFillArgb = pressedFillArgb;
        this.outlineColorArgb = outlineColorArgb;
        this.centerHaloColorArgb = centerHaloColorArgb;
        this.centerDotColorArgb = centerDotColorArgb;
        this.opacity = clampFinite(opacity, DEFAULT_OPACITY, MIN_OPACITY, MAX_OPACITY);
        this.outlineScale =
                clampFinite(outlineScale, DEFAULT_OUTLINE_SCALE, MIN_OUTLINE_SCALE, MAX_OUTLINE_SCALE);
        this.clickFeedback = clickFeedback;
    }

    private static String normalizeStyle(String raw) {
        if (STYLE_DOT.equals(raw) || STYLE_POINTER.equals(raw) || STYLE_CROSSHAIR.equals(raw)) {
            return raw;
        }
        return STYLE_RING_DOT;
    }

    private static float clampFinite(float value, float fallback, float min, float max) {
        if (Float.isNaN(value) || Float.isInfinite(value)) return fallback;
        if (value < min) return min;
        if (value > max) return max;
        return value;
    }

    @Override
    public boolean equals(Object o) {
        if (this == o) return true;
        if (!(o instanceof GamepadCursorStyle)) return false;
        GamepadCursorStyle that = (GamepadCursorStyle) o;
        return Float.compare(that.sizeDp, sizeDp) == 0
                && Float.compare(that.sizeScale, sizeScale) == 0
                && colorArgb == that.colorArgb
                && pressedColorArgb == that.pressedColorArgb
                && pressedFillArgb == that.pressedFillArgb
                && outlineColorArgb == that.outlineColorArgb
                && centerHaloColorArgb == that.centerHaloColorArgb
                && centerDotColorArgb == that.centerDotColorArgb
                && Float.compare(that.opacity, opacity) == 0
                && Float.compare(that.outlineScale, outlineScale) == 0
                && clickFeedback == that.clickFeedback
                && style.equals(that.style);
    }

    @Override
    public int hashCode() {
        return Objects.hash(
                style,
                sizeDp,
                sizeScale,
                colorArgb,
                pressedColorArgb,
                pressedFillArgb,
                outlineColorArgb,
                centerHaloColorArgb,
                centerDotColorArgb,
                opacity,
                outlineScale,
                clickFeedback);
    }
}
