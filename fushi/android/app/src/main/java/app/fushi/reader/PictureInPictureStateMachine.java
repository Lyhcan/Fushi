package app.fushi.reader;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * Pure-Java state machine and parameter helpers for Android Picture-in-Picture.
 *
 * <p>Kept free of Android framework types (like {@code MoveTaskToBackCoordinator})
 * so every lifecycle ordering, action-selection, rect-parsing, and aspect-ratio
 * invariant is covered directly by fast Kotlin JVM unit tests.
 */
public final class PictureInPictureStateMachine {
    public enum Mode {
        IDLE,
        IN_PIP,
        STOPPED_IN_PIP,
        RESUMED_IN_PIP,
        PENDING_EXIT
    }

    public enum ActionKind {
        BACKGROUND_AUDIO,
        PLAY_PAUSE,
        NEXT
    }

    /** Immutable event forwarded to Dart via {@code onChanged}. */
    public static final class ModeEvent {
        public final boolean active;
        public final boolean dismissed;
        public final boolean backgroundAudio;

        public ModeEvent(boolean active, boolean dismissed, boolean backgroundAudio) {
            this.active = active;
            this.dismissed = dismissed;
            this.backgroundAudio = backgroundAudio;
        }

        @Override
        public boolean equals(@Nullable Object o) {
            if (this == o) return true;
            if (!(o instanceof ModeEvent)) return false;
            ModeEvent that = (ModeEvent) o;
            return active == that.active
                    && dismissed == that.dismissed
                    && backgroundAudio == that.backgroundAudio;
        }

        @Override
        public int hashCode() {
            return Objects.hash(active, dismissed, backgroundAudio);
        }

        @Override
        @NonNull
        public String toString() {
            return "ModeEvent{active=" + active
                    + ", dismissed=" + dismissed
                    + ", backgroundAudio=" + backgroundAudio + '}';
        }
    }

    /** Immutable physical-pixel rect validated before constructing {@code android.graphics.Rect}. */
    public static final class IntRect {
        public final int left;
        public final int top;
        public final int right;
        public final int bottom;

        public IntRect(int left, int top, int right, int bottom) {
            this.left = left;
            this.top = top;
            this.right = right;
            this.bottom = bottom;
        }

        @Nullable
        public static IntRect parseRect(@Nullable Object raw) {
            if (!(raw instanceof Map<?, ?>)) {
                return null;
            }
            final Map<?, ?> map = (Map<?, ?>) raw;
            final Integer left = asInt(map.get("left"));
            final Integer top = asInt(map.get("top"));
            final Integer right = asInt(map.get("right"));
            final Integer bottom = asInt(map.get("bottom"));
            if (left == null || top == null || right == null || bottom == null) {
                return null;
            }
            if (right <= left || bottom <= top) {
                return null;
            }
            return new IntRect(left, top, right, bottom);
        }

        @Nullable
        private static Integer asInt(@Nullable Object raw) {
            if (raw instanceof Number) {
                final double v = ((Number) raw).doubleValue();
                if (Double.isNaN(v) || Double.isInfinite(v)) {
                    return null;
                }
                return (int) Math.round(v);
            }
            return null;
        }

        @Override
        public boolean equals(@Nullable Object o) {
            if (this == o) return true;
            if (!(o instanceof IntRect)) return false;
            IntRect intRect = (IntRect) o;
            return left == intRect.left
                    && top == intRect.top
                    && right == intRect.right
                    && bottom == intRect.bottom;
        }

        @Override
        public int hashCode() {
            return Objects.hash(left, top, right, bottom);
        }

        @Override
        @NonNull
        public String toString() {
            return "IntRect{" + left + ", " + top + ", " + right + ", " + bottom + '}';
        }
    }

    /**
     * Fixed-denominator rational bounds keeping the ratio strictly inside
     * {@code [1/2.39, 2.39]} after rounding:
     * 4185/10000 = 0.4185 >= 1/2.39 (0.4184100...),
     * 23899/10000 = 2.3899 <= 2.39.
     */
    public static final int ASPECT_DENOMINATOR = 10000;
    public static final int MIN_ASPECT_NUMERATOR = 4185;
    public static final int MAX_ASPECT_NUMERATOR = 23899;
    public static final double DEFAULT_ASPECT_RATIO = 16.0 / 9.0;

    public static int toAspectNumerator(double aspectRatio) {
        double value = aspectRatio;
        if (Double.isNaN(value) || Double.isInfinite(value) || value <= 0) {
            value = DEFAULT_ASPECT_RATIO;
        }
        long numerator = Math.round(value * ASPECT_DENOMINATOR);
        if (numerator < MIN_ASPECT_NUMERATOR) {
            numerator = MIN_ASPECT_NUMERATOR;
        } else if (numerator > MAX_ASPECT_NUMERATOR) {
            numerator = MAX_ASPECT_NUMERATOR;
        }
        return (int) numerator;
    }

    /**
     * Selects the ordered PiP actions respecting {@code maxActions}:
     * <ul>
     *   <li>{@code !hasControls || maxActions <= 0} → empty list (clears stale buttons).</li>
     *   <li>{@code maxActions == 1} → {@code [PLAY_PAUSE]}.</li>
     *   <li>{@code maxActions == 2} → {@code [BACKGROUND_AUDIO, PLAY_PAUSE]} when available,
     *       else {@code [PLAY_PAUSE, NEXT]} when available, else {@code [PLAY_PAUSE]}.</li>
     *   <li>{@code maxActions >= 3} → ordered subset of {@code [BACKGROUND_AUDIO, PLAY_PAUSE, NEXT]}.</li>
     * </ul>
     */
    @NonNull
    public static List<ActionKind> selectActions(
            int maxActions,
            boolean hasControls,
            boolean includeBackgroundAudio,
            boolean includeNext) {
        if (!hasControls || maxActions <= 0) {
            return Collections.emptyList();
        }
        if (maxActions == 1) {
            return Collections.singletonList(ActionKind.PLAY_PAUSE);
        }
        final List<ActionKind> result = new ArrayList<>(3);
        if (maxActions == 2) {
            if (includeBackgroundAudio) {
                result.add(ActionKind.BACKGROUND_AUDIO);
                result.add(ActionKind.PLAY_PAUSE);
            } else if (includeNext) {
                result.add(ActionKind.PLAY_PAUSE);
                result.add(ActionKind.NEXT);
            } else {
                result.add(ActionKind.PLAY_PAUSE);
            }
            return result;
        }
        if (includeBackgroundAudio) {
            result.add(ActionKind.BACKGROUND_AUDIO);
        }
        result.add(ActionKind.PLAY_PAUSE);
        if (includeNext) {
            result.add(ActionKind.NEXT);
        }
        return result;
    }

    private Mode mode = Mode.IDLE;
    private boolean autoEnterArmed = false;
    private boolean exitingToBackgroundAudio = false;

    public Mode getMode() {
        return mode;
    }

    public boolean isAutoEnterArmed() {
        return autoEnterArmed;
    }

    public void setAutoEnterArmed(boolean armed) {
        autoEnterArmed = armed;
    }

    /**
     * Synchronously disarms auto-enter and returns whether it was previously armed.
     */
    public boolean disableAutoEnter() {
        final boolean wasArmed = autoEnterArmed;
        autoEnterArmed = false;
        return wasArmed;
    }

    public boolean isInPipOrExiting() {
        return mode != Mode.IDLE;
    }

    public boolean isExitingToBackgroundAudio() {
        return exitingToBackgroundAudio;
    }

    /**
     * API 26–30 fallback gate for {@code Activity.onUserLeaveHint()}.
     * API 31+ uses {@code setAutoEnterEnabled} instead so this returns {@code false}.
     */
    public boolean shouldEnterOnUserLeaveHint(
            int sdkInt,
            boolean moveTaskToBackPending,
            boolean currentlyInPip,
            boolean finishing,
            boolean changingConfigurations) {
        return sdkInt >= 26
                && sdkInt < 31
                && autoEnterArmed
                && !moveTaskToBackPending
                && !currentlyInPip
                && !finishing
                && !changingConfigurations;
    }

    public void markExitingToBackgroundAudio() {
        autoEnterArmed = false;
        if (mode == Mode.IN_PIP
                || mode == Mode.STOPPED_IN_PIP
                || mode == Mode.PENDING_EXIT) {
            exitingToBackgroundAudio = true;
        }
    }

    public void cancelExitingToBackgroundAudio() {
        exitingToBackgroundAudio = false;
    }

    @Nullable
    public ModeEvent onPictureInPictureModeChanged(boolean inPictureInPicture) {
        if (inPictureInPicture) {
            final boolean wasIdle = (mode == Mode.IDLE);
            mode = Mode.IN_PIP;
            exitingToBackgroundAudio = false;
            return wasIdle ? new ModeEvent(true, false, false) : null;
        }
        switch (mode) {
            case IDLE:
                return null;
            case STOPPED_IN_PIP: {
                final boolean bg = exitingToBackgroundAudio;
                mode = Mode.IDLE;
                exitingToBackgroundAudio = false;
                return new ModeEvent(false, !bg, bg);
            }
            case RESUMED_IN_PIP:
                mode = Mode.IDLE;
                exitingToBackgroundAudio = false;
                return new ModeEvent(false, false, false);
            case IN_PIP:
                if (exitingToBackgroundAudio) {
                    mode = Mode.IDLE;
                    exitingToBackgroundAudio = false;
                    return new ModeEvent(false, false, true);
                }
                mode = Mode.PENDING_EXIT;
                return null;
            case PENDING_EXIT:
            default:
                return null;
        }
    }

    @Nullable
    public ModeEvent onStop() {
        switch (mode) {
            case IN_PIP:
                mode = Mode.STOPPED_IN_PIP;
                return null;
            case PENDING_EXIT: {
                final boolean bg = exitingToBackgroundAudio;
                mode = Mode.IDLE;
                exitingToBackgroundAudio = false;
                return new ModeEvent(false, !bg, bg);
            }
            default:
                return null;
        }
    }

    public void onStart() {
        if (mode == Mode.STOPPED_IN_PIP) {
            // Screen was locked while in PiP and unlocked later: not a dismiss.
            mode = Mode.IN_PIP;
        }
    }

    @Nullable
    public ModeEvent onResume() {
        switch (mode) {
            case IN_PIP:
            case STOPPED_IN_PIP:
                mode = Mode.RESUMED_IN_PIP;
                return null;
            case PENDING_EXIT:
                mode = Mode.IDLE;
                exitingToBackgroundAudio = false;
                return new ModeEvent(false, false, false);
            default:
                return null;
        }
    }

    @Nullable
    public ModeEvent onNewIntent() {
        autoEnterArmed = false;
        exitingToBackgroundAudio = false;
        if (mode == Mode.STOPPED_IN_PIP) {
            // Clear pending dismiss state so a new external intent (e.g. Flow Tube)
            // never gets torn down as a false PiP dismiss.
            mode = Mode.IN_PIP;
            return null;
        }
        if (mode == Mode.PENDING_EXIT) {
            mode = Mode.IDLE;
            return new ModeEvent(false, false, false);
        }
        return null;
    }

    public void reset() {
        mode = Mode.IDLE;
        autoEnterArmed = false;
        exitingToBackgroundAudio = false;
    }
}
