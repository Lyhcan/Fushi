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
    public static final float DEFAULT_SIZE_DP = 48.0f;
    public static final float MIN_SIZE_DP = 24.0f;
    public static final float MAX_SIZE_DP = 96.0f;
    public static final int DEFAULT_COLOR_ARGB = 0xF5FFFFFF;
    public static final int DEFAULT_PRESSED_COLOR_ARGB = 0xFFE0F2FE;
    public static final int DEFAULT_PRESSED_FILL_ARGB = 0x4438BDF8;
    public static final float DEFAULT_OPACITY = 1.0f;
    public static final float MIN_OPACITY = 0.15f;
    public static final float MAX_OPACITY = 1.0f;

    public static final GamepadCursorStyle DEFAULT = new GamepadCursorStyle(
            STYLE_RING_DOT,
            DEFAULT_SIZE_DP,
            DEFAULT_COLOR_ARGB,
            DEFAULT_PRESSED_COLOR_ARGB,
            DEFAULT_PRESSED_FILL_ARGB,
            DEFAULT_OPACITY);

    public final String style;
    public final float sizeDp;
    public final int colorArgb;
    public final int pressedColorArgb;
    public final int pressedFillArgb;
    public final float opacity;

    public GamepadCursorStyle(
            String style,
            float sizeDp,
            int colorArgb,
            int pressedColorArgb,
            int pressedFillArgb,
            float opacity) {
        this.style = (style == null || style.isEmpty()) ? STYLE_RING_DOT : style;
        this.sizeDp = clampFinite(sizeDp, DEFAULT_SIZE_DP, MIN_SIZE_DP, MAX_SIZE_DP);
        this.colorArgb = colorArgb;
        this.pressedColorArgb = pressedColorArgb;
        this.pressedFillArgb = pressedFillArgb;
        this.opacity = clampFinite(opacity, DEFAULT_OPACITY, MIN_OPACITY, MAX_OPACITY);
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
                && colorArgb == that.colorArgb
                && pressedColorArgb == that.pressedColorArgb
                && pressedFillArgb == that.pressedFillArgb
                && Float.compare(that.opacity, opacity) == 0
                && style.equals(that.style);
    }

    @Override
    public int hashCode() {
        return Objects.hash(style, sizeDp, colorArgb, pressedColorArgb, pressedFillArgb, opacity);
    }
}
