package app.fushi.reader;

import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Choreographer;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;

import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/**
 * Dual-stick 120 Hz analog bridge, hat-to-DPAD synthesizer with async FIFO
 * redispatch immunity, synthetic touch dispatcher (for virtual cursor click,
 * long-press, and drag across both Flutter and Hybrid Composition WebViews),
 * and early {@code Toggle virtual cursor} shortcut interceptor.
 *
 * <p>When virtual cursor is disabled ({@code enabled == false}), this bridge
 * steps out of the way completely so Android handles motion/key events as
 * before. When enabled, consuming {@link InputDevice#SOURCE_CLASS_JOYSTICK}
 * motion events eliminates Chromium's internal {@code JoystickHandler}
 * infinite/jerky continuous EPUB scroll bug and prevents Android's
 * {@code ViewRootImpl.SyntheticJoystickHandler} from synthesizing fake D-pad
 * arrows from the left stick. Because consuming those events also disables
 * framework hat-to-DPAD synthesis, {@link HatDpadSynthesizer} takes over
 * {@code AXIS_HAT_X} / {@code AXIS_HAT_Y} with full bidirectional dedup against
 * physical {@code KEYCODE_DPAD_*} keys.
 */
public final class GamepadAnalogBridge {

    /** Distinct sentinel device ID for synthetic virtual cursor MotionEvents. */
    static final int SYNTHETIC_DEVICE_ID = -99;

    static final float HAT_PRESS_THRESHOLD = 0.5f;
    static final float HAT_RELEASE_THRESHOLD = 0.35f;
    static final float ANALOG_EPSILON = 0.003f;

    static final int DEFAULT_REPEAT_DELAY_MS = 400;
    static final int DEFAULT_REPEAT_INTERVAL_MS = 50;

    static final int TOUCH_DOWN = 0;
    static final int TOUCH_MOVE = 1;
    static final int TOUCH_UP = 2;
    static final int TOUCH_CANCEL = 3;

    // Exact stick ergonomics constants matching Dart's GamepadAnalogMath / GamepadCursorDefaults.
    static final float CURSOR_CURVE_EXPONENT = 1.65f;
    static final float DEFAULT_CURSOR_SPEED = 900.0f;
    static final float MIN_CURSOR_SPEED = 300.0f;
    static final float MAX_CURSOR_SPEED = 2000.0f;
    static final float DEFAULT_DEADZONE = 0.24f;
    static final float MIN_DEADZONE = 0.05f;
    static final float MAX_DEADZONE = 0.60f;
    static final int DEFAULT_AUTO_HIDE_SECONDS = 3;
    static final float MAX_DT_SECONDS = 0.05f;
    static final float FIRST_FRAME_DT_SECONDS = 1.0f / 120.0f;
    static final long HOVER_LOOKUP_THROTTLE_MS = 120L;
    static final float CURSOR_PIGGYBACK_DELTA_PX = 0.5f;

    /** Callback sink for all events emitted toward Dart and Android views. */
    interface BridgeCallbacks {
        void onAnalogState(float lx, float ly, float rx, float ry);
        default void onAnalogStateWithCursor(
                float lx, float ly, float rx, float ry, float cursorX, float cursorY) {
            onAnalogState(lx, ly, rx, ry);
        }
        void onToggleCursorShortcut();
        default void onCursorStateChanged(boolean visible, float cursorX, float cursorY) {}
        default void onCursorHoverMove(float cursorX, float cursorY) {}
        void onCursorPrimaryButton(boolean down);
        default void onCursorPrimaryButtonWithPos(boolean down, float cursorX, float cursorY) {
            onCursorPrimaryButton(down);
        }
        void onRealTouchDetected();
        default void onRealTouchDetectedWithPos(float cursorX, float cursorY) {
            onRealTouchDetected();
        }
        void onPhysicalDpadUsed();
        default void onPhysicalDpadUsedWithPos(float cursorX, float cursorY) {
            onPhysicalDpadUsed();
        }
        void onAnalogReset();
        void dispatchSynthesizedDpad(
                int action,
                int keyCode,
                int deviceId,
                int repeatCount,
                long downTime,
                long eventTime,
                int source);
        void injectSyntheticTouch(int touchAction, float windowX, float windowY, long downTime, long eventTime);
    }

    /** Injectable delayed task scheduler (Android Handler in prod, fake clock in tests). */
    interface Scheduler {
        void postDelayed(Runnable task, long delayMs);
        void cancel(Runnable task);
    }

    /** Injectable uptime clock so repeat timestamps stay unit-testable on the JVM. */
    interface Clock {
        long uptimeMillis();
    }

    /** Injectable VSync frame pacer (Android Choreographer in prod, fake in tests). */
    interface FramePacer {
        void postFrame(Runnable task);
        void cancel(Runnable task);
    }

    /** Frame callback receiving exact VSync timestamp in nanoseconds. */
    interface CursorFrameCallback {
        void onFrame(long frameTimeNanos);
    }

    /** Injectable VSync pacer for the native 120 Hz cursor loop. */
    interface CursorFramePacer {
        void postFrame(CursorFrameCallback callback);
        void cancel(CursorFrameCallback callback);
    }

    /** Abstraction over {@link GamepadCursorOverlayWindow} for JVM unit testing. */
    interface CursorOverlaySink {
        void showAt(float logicalX, float logicalY, float dpr);
        void updatePosition(float logicalX, float logicalY, float dpr, boolean activelyMoving);
        void setActivelyMoving(boolean moving);
        void hide();
        void setPressedVisual(boolean pressed);
        /** Returns {@code [logicalWidth, logicalHeight, dpr]}. */
        float[] getViewportMetrics(float fallbackDpr);
        /** Returns {@code [decorTouchX, decorTouchY]}. */
        float[] resolveDecorTouchCoords(
                float logicalX, float logicalY, float dpr, boolean refreshGeometry);
    }

    /** Motion-range query abstraction for JVM unit testing. */
    interface AxisRanges {
        boolean hasAxis(int axis);
        float minOf(int axis);
    }

    /** Resolved stick axes for one controller device. */
    static final class StickAxes {
        final int leftX;
        final int leftY;
        final int rightX;
        final int rightY;

        StickAxes(int leftX, int leftY, int rightX, int rightY) {
            this.leftX = leftX;
            this.leftY = leftY;
            this.rightX = rightX;
            this.rightY = rightY;
        }
    }

    static StickAxes resolveStickAxes(AxisRanges ranges) {
        final int lx = ranges.hasAxis(MotionEvent.AXIS_X) ? MotionEvent.AXIS_X : -1;
        final int ly = ranges.hasAxis(MotionEvent.AXIS_Y) ? MotionEvent.AXIS_Y : -1;

        final boolean hasCenteredZ =
                ranges.hasAxis(MotionEvent.AXIS_Z) && ranges.minOf(MotionEvent.AXIS_Z) < -0.5f;
        final boolean hasCenteredRz =
                ranges.hasAxis(MotionEvent.AXIS_RZ) && ranges.minOf(MotionEvent.AXIS_RZ) < -0.5f;

        final int rx;
        final int ry;
        if (hasCenteredZ && hasCenteredRz) {
            rx = MotionEvent.AXIS_Z;
            ry = MotionEvent.AXIS_RZ;
        } else if (ranges.hasAxis(MotionEvent.AXIS_RX) && ranges.hasAxis(MotionEvent.AXIS_RY)) {
            rx = MotionEvent.AXIS_RX;
            ry = MotionEvent.AXIS_RY;
        } else {
            rx = hasCenteredZ
                    ? MotionEvent.AXIS_Z
                    : (ranges.hasAxis(MotionEvent.AXIS_RX) ? MotionEvent.AXIS_RX : -1);
            ry = hasCenteredRz
                    ? MotionEvent.AXIS_RZ
                    : (ranges.hasAxis(MotionEvent.AXIS_RY) ? MotionEvent.AXIS_RY : -1);
        }
        return new StickAxes(lx, ly, rx, ry);
    }

    static int hatAxisState(int current, float value) {
        if (current == 0) {
            if (value <= -HAT_PRESS_THRESHOLD) return -1;
            if (value >= HAT_PRESS_THRESHOLD) return 1;
            return 0;
        }
        if (current < 0) {
            if (value >= HAT_PRESS_THRESHOLD) return 1;
            return value > -HAT_RELEASE_THRESHOLD ? 0 : -1;
        }
        if (value <= -HAT_PRESS_THRESHOLD) return -1;
        return value < HAT_RELEASE_THRESHOLD ? 0 : 1;
    }

    static boolean isDpadKeyCode(int keyCode) {
        return keyCode == KeyEvent.KEYCODE_DPAD_UP
                || keyCode == KeyEvent.KEYCODE_DPAD_DOWN
                || keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                || keyCode == KeyEvent.KEYCODE_DPAD_RIGHT;
    }

    static boolean isGamepadKeySource(int source) {
        return (source & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD
                || (source & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK
                || (source & InputDevice.SOURCE_DPAD) == InputDevice.SOURCE_DPAD;
    }

    static boolean isGamepadButtonKeyCode(int keyCode) {
        return (keyCode >= KeyEvent.KEYCODE_BUTTON_A && keyCode <= KeyEvent.KEYCODE_BUTTON_MODE)
                || (keyCode >= KeyEvent.KEYCODE_BUTTON_1 && keyCode <= KeyEvent.KEYCODE_BUTTON_16);
    }

    /**
     * Returns true when an unconsumed gamepad key event should be routed
     * directly to {@code FlutterView.dispatchKeyEvent} WITHOUT calling
     * {@code flutterView.requestFocus()} (avoiding WebView {@code window.blur}
     * that would cancel 120 Hz rAF analog scroll or disturb text selection).
     */
    static boolean shouldRouteGamepadKeyDirectlyToFlutterView(
            int keyCode,
            int source,
            boolean hasFlutterView,
            boolean hasFocusedView,
            boolean focusedIsInsideFlutterView,
            boolean focusedIsWebView,
            boolean alreadyDirectDispatching) {
        if (!hasFlutterView
                || !hasFocusedView
                || focusedIsInsideFlutterView
                || !focusedIsWebView
                || alreadyDirectDispatching) {
            return false;
        }
        return isGamepadButtonKeyCode(keyCode) || isGamepadKeySource(source);
    }

    static float clampUnit(float v) {
        if (Float.isNaN(v)) return 0f;
        if (v < -1f) return -1f;
        if (v > 1f) return 1f;
        return v;
    }

    static float[] logicalToWindowPx(
            float logicalX,
            float logicalY,
            float devicePixelRatio,
            int viewLocX,
            int viewLocY) {
        return new float[] {
            viewLocX + logicalX * devicePixelRatio,
            viewLocY + logicalY * devicePixelRatio,
        };
    }

    /**
     * Pure hat-axis to DPAD key synthesizer with native repeat scheduling and
     * bidirectional physical DPAD deduplication (including async FIFO tracker).
     */
    static final class HatDpadSynthesizer {
        private static final int AXIS_X = 0;
        private static final int AXIS_Y = 1;

        private static final class DeviceHat {
            final int[] axisState = new int[2]; // -1, 0, +1
            final int[] heldKeyCode = new int[2]; // 0 = none
            final long[] downTime = new long[2];
            final int[] repeatCount = new int[2];
            final Runnable[] repeatTask = new Runnable[2];
            boolean nativeDpadObserved = false;
            int lastSource = InputDevice.SOURCE_GAMEPAD | InputDevice.SOURCE_DPAD;
        }

        private final BridgeCallbacks callbacks;
        private final Scheduler scheduler;
        private final Clock clock;
        private final long repeatDelayMs;
        private final long repeatIntervalMs;
        private final Map<Integer, DeviceHat> devices = new HashMap<>();
        private final GamepadTriggerKeySynthesizer.SynthesizedKeyTracker synthesizedTracker =
                new GamepadTriggerKeySynthesizer.SynthesizedKeyTracker();

        HatDpadSynthesizer(
                BridgeCallbacks callbacks,
                Scheduler scheduler,
                Clock clock,
                long repeatDelayMs,
                long repeatIntervalMs) {
            this.callbacks = callbacks;
            this.scheduler = scheduler;
            this.clock = clock;
            this.repeatDelayMs = repeatDelayMs;
            this.repeatIntervalMs = repeatIntervalMs;
        }

        private static int keyCodeFor(int axis, int state) {
            if (axis == AXIS_X) {
                return state < 0 ? KeyEvent.KEYCODE_DPAD_LEFT : KeyEvent.KEYCODE_DPAD_RIGHT;
            }
            return state < 0 ? KeyEvent.KEYCODE_DPAD_UP : KeyEvent.KEYCODE_DPAD_DOWN;
        }

        private static int axisForKeyCode(int keyCode) {
            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT || keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                return AXIS_X;
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_UP || keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                return AXIS_Y;
            }
            return -1;
        }

        void recordDispatchedSynthesizedDpad(
                Object token,
                int deviceId,
                int keyCode,
                int action,
                long downTime,
                long eventTime,
                int scanCode,
                int source) {
            synthesizedTracker.record(
                    token, deviceId, keyCode, action, downTime, eventTime, scanCode, source);
        }

        boolean consumeSynthesizedRedispatch(
                Object token,
                int deviceId,
                int keyCode,
                int action,
                long downTime,
                long eventTime,
                int scanCode,
                int source) {
            return synthesizedTracker.consumeIfTracked(
                    token, deviceId, keyCode, action, downTime, eventTime, scanCode, source);
        }

        /**
         * Observes a physical (non-synthesized, non-redispatch) DPAD key event.
         * Returns {@code true} if it is a duplicate physical {@code ACTION_DOWN}
         * while hat synthesis is already holding that same direction.
         *
         * <p>Crucially, {@code nativeDpadObserved} is ONLY set on a real physical
         * {@code ACTION_DOWN} — never on an orphan {@code ACTION_UP}.
         */
        boolean shouldConsumePhysicalDpadKey(int deviceId, int keyCode, int action, int repeatCount) {
            final int axis = axisForKeyCode(keyCode);
            if (axis < 0) return false;
            final DeviceHat hat = getOrCreate(deviceId);
            if (action == KeyEvent.ACTION_DOWN) {
                hat.nativeDpadObserved = true;
                cancelRepeat(hat, axis);
                if (repeatCount == 0 && hat.heldKeyCode[axis] == keyCode) {
                    // Hand release ownership over to the physical ACTION_UP so hat
                    // returning to neutral won't emit a duplicate UP.
                    hat.heldKeyCode[axis] = 0;
                    hat.axisState[axis] = 0;
                    hat.repeatCount[axis] = 0;
                    return true;
                }
                return false;
            }
            if (action == KeyEvent.ACTION_UP) {
                if (hat.heldKeyCode[axis] == keyCode) {
                    cancelRepeat(hat, axis);
                    hat.heldKeyCode[axis] = 0;
                    hat.axisState[axis] = 0;
                    hat.repeatCount[axis] = 0;
                }
                return false;
            }
            return false;
        }

        void stepHat(int deviceId, float hatX, float hatY, long eventTime) {
            final DeviceHat hat = getOrCreate(deviceId);
            if (hat.nativeDpadObserved) return;
            stepAxis(deviceId, hat, AXIS_X, hatX, eventTime);
            stepAxis(deviceId, hat, AXIS_Y, hatY, eventTime);
        }

        private void stepAxis(int deviceId, DeviceHat hat, int axis, float value, long eventTime) {
            final int prev = hat.axisState[axis];
            final int next = hatAxisState(prev, value);
            if (next == prev) return;
            if (prev != 0 && hat.heldKeyCode[axis] != 0) {
                final int oldCode = hat.heldKeyCode[axis];
                final long oldDown = hat.downTime[axis];
                cancelRepeat(hat, axis);
                hat.heldKeyCode[axis] = 0;
                hat.repeatCount[axis] = 0;
                callbacks.dispatchSynthesizedDpad(
                        KeyEvent.ACTION_UP, oldCode, deviceId, 0, oldDown, eventTime, hat.lastSource);
            }
            hat.axisState[axis] = next;
            if (next != 0) {
                final int newCode = keyCodeFor(axis, next);
                hat.heldKeyCode[axis] = newCode;
                hat.downTime[axis] = eventTime;
                hat.repeatCount[axis] = 0;
                callbacks.dispatchSynthesizedDpad(
                        KeyEvent.ACTION_DOWN,
                        newCode,
                        deviceId,
                        0,
                        eventTime,
                        eventTime,
                        hat.lastSource);
                scheduleRepeat(deviceId, hat, axis, newCode);
            }
        }

        private void scheduleRepeat(
                final int deviceId,
                final DeviceHat hat,
                final int axis,
                final int expectedKeyCode) {
            cancelRepeat(hat, axis);
            final Runnable task = new Runnable() {
                @Override
                public void run() {
                    final DeviceHat current = devices.get(deviceId);
                    if (current != hat
                            || hat.nativeDpadObserved
                            || hat.heldKeyCode[axis] != expectedKeyCode) {
                        return;
                    }
                    hat.repeatCount[axis] += 1;
                    final long now = clock.uptimeMillis();
                    callbacks.dispatchSynthesizedDpad(
                            KeyEvent.ACTION_DOWN,
                            expectedKeyCode,
                            deviceId,
                            hat.repeatCount[axis],
                            hat.downTime[axis],
                            now,
                            hat.lastSource);
                    scheduler.postDelayed(this, repeatIntervalMs);
                }
            };
            hat.repeatTask[axis] = task;
            scheduler.postDelayed(task, repeatDelayMs);
        }

        private void cancelRepeat(DeviceHat hat, int axis) {
            final Runnable task = hat.repeatTask[axis];
            if (task != null) {
                scheduler.cancel(task);
                hat.repeatTask[axis] = null;
            }
        }

        void releaseDevice(int deviceId, long time) {
            final DeviceHat hat = devices.remove(deviceId);
            if (hat == null) return;
            for (int axis = 0; axis < 2; axis++) {
                cancelRepeat(hat, axis);
                if (hat.heldKeyCode[axis] != 0) {
                    final int code = hat.heldKeyCode[axis];
                    final long down = hat.downTime[axis];
                    hat.heldKeyCode[axis] = 0;
                    hat.axisState[axis] = 0;
                    callbacks.dispatchSynthesizedDpad(
                            KeyEvent.ACTION_UP, code, deviceId, 0, down, time, hat.lastSource);
                }
            }
        }

        void releaseAll(long time) {
            for (Map.Entry<Integer, DeviceHat> entry : devices.entrySet()) {
                final int deviceId = entry.getKey();
                final DeviceHat hat = entry.getValue();
                for (int axis = 0; axis < 2; axis++) {
                    cancelRepeat(hat, axis);
                    if (hat.heldKeyCode[axis] != 0) {
                        final int code = hat.heldKeyCode[axis];
                        final long down = hat.downTime[axis];
                        hat.heldKeyCode[axis] = 0;
                        hat.axisState[axis] = 0;
                        callbacks.dispatchSynthesizedDpad(
                                KeyEvent.ACTION_UP, code, deviceId, 0, down, time, hat.lastSource);
                    }
                }
            }
            devices.clear();
            synthesizedTracker.clear();
        }

        private DeviceHat getOrCreate(int deviceId) {
            DeviceHat hat = devices.get(deviceId);
            if (hat == null) {
                hat = new DeviceHat();
                devices.put(deviceId, hat);
            }
            return hat;
        }
    }

    /**
     * Pure JVM-testable core state machine owning config, stick samples, hat
     * synthesis, toggle shortcut interception, primary-button synthetic touch
     * lifecycle, and real-touch/reset cleanup.
     */
    static final class BridgeCore {
        private final BridgeCallbacks callbacks;
        final HatDpadSynthesizer hatDpad;
        private final Scheduler scheduler;
        private final Clock clock;
        private final FramePacer framePacer;
        private final CursorFramePacer cursorFramePacer;
        private CursorOverlaySink overlay;
        private final boolean nativeCursorMode;

        private boolean enabled = false;
        private boolean cursorVisible = false;
        private boolean shortcutCaptureActive = false;
        private boolean rawInputClaimed = false;
        private boolean suspendSelectForLookup = false;
        private boolean inPictureInPicture = false;
        private final Set<Integer> toggleKeyCodes = new HashSet<>();
        private final Set<Integer> clickKeyCodes = new HashSet<>();

        // Unified cursor configuration (single source of truth pushed from Dart).
        private boolean activationAutoWake = true;
        private boolean shortcutAutoHide = false;
        private boolean cursorStickRight = true;
        private float cursorSpeedPxPerSec = DEFAULT_CURSOR_SPEED;
        private float deadzone = DEFAULT_DEADZONE;
        private int autoHideSeconds = DEFAULT_AUTO_HIDE_SECONDS;
        private boolean hoverLookup = false;

        // Latest raw stick samples (snapped against noise epsilon).
        private float rawLx = 0f;
        private float rawLy = 0f;
        private float rawRx = 0f;
        private float rawRy = 0f;

        // Scroll/legacy analog IPC coalescing state.
        private float sentLx = 0f;
        private float sentLy = 0f;
        private float sentRx = 0f;
        private float sentRy = 0f;
        private float sentCursorX = 0f;
        private float sentCursorY = 0f;
        private float pendingLx = 0f;
        private float pendingLy = 0f;
        private float pendingRx = 0f;
        private float pendingRy = 0f;
        private boolean hasPendingAnalog = false;
        private boolean analogFrameScheduled = false;
        private boolean hasSentNonZero = false;
        private final Runnable analogFlushTask = this::flushPendingAnalog;

        // Native 120 Hz cursor physics state.
        private boolean hasCursorPosition = false;
        private float cursorLogicalX = 0f;
        private float cursorLogicalY = 0f;
        private float cursorDpr = 0f;
        private float accumRemX = 0f;
        private float accumRemY = 0f;
        private long lastCursorFrameNanos = 0L;
        private boolean cursorFrameScheduled = false;
        private boolean autoHideScheduled = false;
        private long lastHoverLookupMs = 0L;
        private final CursorFrameCallback cursorFrameCallback = this::onCursorFrame;
        private final Runnable autoHideTask = this::onAutoHideTimerFired;

        private boolean cursorButtonDown = false;
        private int activeClickKeyCode = KeyEvent.KEYCODE_UNKNOWN;
        private boolean syntheticTouchActive = false;
        private long syntheticDownTime = 0L;
        private float cursorWindowX = 0f;
        private float cursorWindowY = 0f;

        private int activeStickDeviceId = -1;
        private int lastGamepadDeviceId = -1;
        private final Map<Integer, StickAxes> stickAxesByDevice = new HashMap<>();

        BridgeCore(
                BridgeCallbacks callbacks,
                Scheduler scheduler,
                Clock clock,
                long repeatDelayMs,
                long repeatIntervalMs) {
            this(
                    callbacks,
                    scheduler,
                    clock,
                    new FramePacer() {
                        @Override
                        public void postFrame(Runnable task) {
                            task.run();
                        }

                        @Override
                        public void cancel(Runnable task) {}
                    },
                    null,
                    null,
                    false,
                    repeatDelayMs,
                    repeatIntervalMs);
        }

        BridgeCore(
                BridgeCallbacks callbacks,
                Scheduler scheduler,
                Clock clock,
                FramePacer framePacer,
                long repeatDelayMs,
                long repeatIntervalMs) {
            this(
                    callbacks,
                    scheduler,
                    clock,
                    framePacer,
                    null,
                    null,
                    false,
                    repeatDelayMs,
                    repeatIntervalMs);
        }

        BridgeCore(
                BridgeCallbacks callbacks,
                Scheduler scheduler,
                Clock clock,
                FramePacer framePacer,
                CursorFramePacer cursorFramePacer,
                CursorOverlaySink overlay,
                boolean nativeCursorMode,
                long repeatDelayMs,
                long repeatIntervalMs) {
            this.callbacks = callbacks;
            this.scheduler = scheduler;
            this.clock = clock;
            this.framePacer = framePacer;
            this.cursorFramePacer = cursorFramePacer;
            this.overlay = overlay;
            this.nativeCursorMode = nativeCursorMode;
            this.hatDpad = new HatDpadSynthesizer(
                    callbacks, scheduler, clock, repeatDelayMs, repeatIntervalMs);
            this.clickKeyCodes.add(KeyEvent.KEYCODE_BUTTON_A);
        }

        void setCursorOverlay(CursorOverlaySink overlay) {
            this.overlay = overlay;
        }

        private static float snapNoise(float v) {
            final float c = clampUnit(v);
            return Math.abs(c) < ANALOG_EPSILON ? 0f : c;
        }

        private static float clampFinite(float v, float fallback, float min, float max) {
            if (Float.isNaN(v) || Float.isInfinite(v)) return fallback;
            if (v < min) return min;
            if (v > max) return max;
            return v;
        }

        private boolean isSignificantChange(float lx, float ly, float rx, float ry) {
            return !hasSentNonZero
                    || Math.abs(lx - sentLx) >= ANALOG_EPSILON
                    || Math.abs(ly - sentLy) >= ANALOG_EPSILON
                    || Math.abs(rx - sentRx) >= ANALOG_EPSILON
                    || Math.abs(ry - sentRy) >= ANALOG_EPSILON
                    || (nativeCursorMode
                            && (Math.abs(cursorLogicalX - sentCursorX) >= CURSOR_PIGGYBACK_DELTA_PX
                                    || Math.abs(cursorLogicalY - sentCursorY)
                                            >= CURSOR_PIGGYBACK_DELTA_PX));
        }

        private void cancelPendingAnalogFrame() {
            if (analogFrameScheduled) {
                analogFrameScheduled = false;
                framePacer.cancel(analogFlushTask);
            }
            hasPendingAnalog = false;
        }

        private void flushPendingAnalog() {
            analogFrameScheduled = false;
            if (!enabled || !hasPendingAnalog) {
                hasPendingAnalog = false;
                return;
            }
            hasPendingAnalog = false;
            final float lx = pendingLx;
            final float ly = pendingLy;
            final float rx = pendingRx;
            final float ry = pendingRy;
            final boolean isZero = lx == 0f && ly == 0f && rx == 0f && ry == 0f;
            if (isZero) {
                if (hasSentNonZero) {
                    sentLx = 0f;
                    sentLy = 0f;
                    sentRx = 0f;
                    sentRy = 0f;
                    sentCursorX = cursorLogicalX;
                    sentCursorY = cursorLogicalY;
                    hasSentNonZero = false;
                    emitAnalogState(0f, 0f, 0f, 0f);
                }
                return;
            }
            if (isSignificantChange(lx, ly, rx, ry)) {
                sentLx = lx;
                sentLy = ly;
                sentRx = rx;
                sentRy = ry;
                sentCursorX = cursorLogicalX;
                sentCursorY = cursorLogicalY;
                hasSentNonZero = true;
                emitAnalogState(sentLx, sentLy, sentRx, sentRy);
            }
        }

        private void emitAnalogState(float lx, float ly, float rx, float ry) {
            if (nativeCursorMode) {
                callbacks.onAnalogStateWithCursor(
                        lx, ly, rx, ry, cursorLogicalX, cursorLogicalY);
            } else {
                callbacks.onAnalogState(lx, ly, rx, ry);
            }
        }

        private float[] applyRadialCurve(float x, float y, float exponent) {
            final float sx = Float.isFinite(x) ? x : 0f;
            final float sy = Float.isFinite(y) ? y : 0f;
            final float mag = (float) Math.sqrt(sx * sx + sy * sy);
            final float dz = Math.max(0f, Math.min(0.9f, deadzone));
            if (mag <= dz || mag <= 0f) {
                return null;
            }
            final float normalized = Math.max(0f, Math.min(1f, (mag - dz) / (1f - dz)));
            final float curved = (float) Math.pow(normalized, exponent);
            final float scale = curved / mag;
            return new float[] { sx * scale, sy * scale };
        }

        private float cursorRawX() {
            return cursorStickRight ? rawRx : rawLx;
        }

        private float cursorRawY() {
            return cursorStickRight ? rawRy : rawLy;
        }

        private float scrollRawX() {
            return cursorStickRight ? rawLx : rawRx;
        }

        private float scrollRawY() {
            return cursorStickRight ? rawLy : rawRy;
        }

        private boolean isCursorStickActive() {
            return applyRadialCurve(cursorRawX(), cursorRawY(), CURSOR_CURVE_EXPONENT) != null;
        }

        private boolean isScrollStickActive() {
            final float sx = scrollRawX();
            final float sy = scrollRawY();
            final float mag = (float) Math.sqrt(sx * sx + sy * sy);
            return mag > deadzone;
        }

        private boolean isAutoHideEnabled() {
            if (autoHideSeconds <= 0) return false;
            return activationAutoWake || shortcutAutoHide;
        }

        private void cancelAutoHideTimer() {
            if (autoHideScheduled) {
                autoHideScheduled = false;
                scheduler.cancel(autoHideTask);
            }
        }

        private void syncAutoHideTimer() {
            cancelAutoHideTimer();
            if (!nativeCursorMode || !enabled || !cursorVisible || cursorButtonDown) return;
            if (!isAutoHideEnabled() || isCursorStickActive()) return;
            autoHideScheduled = true;
            scheduler.postDelayed(autoHideTask, autoHideSeconds * 1000L);
        }

        private void onAutoHideTimerFired() {
            autoHideScheduled = false;
            if (!nativeCursorMode || !cursorVisible || cursorButtonDown || isCursorStickActive()) {
                return;
            }
            hideCursorNative(clock.uptimeMillis(), /* emitCallback= */ true);
        }

        private void startCursorLoopIfNeeded() {
            if (!nativeCursorMode || cursorFramePacer == null || cursorFrameScheduled) return;
            if (!enabled || !cursorVisible || inPictureInPicture) return;
            lastCursorFrameNanos = 0L;
            cursorFrameScheduled = true;
            cursorFramePacer.postFrame(cursorFrameCallback);
        }

        private void stopCursorLoop() {
            lastCursorFrameNanos = 0L;
            if (cursorFrameScheduled && cursorFramePacer != null) {
                cursorFrameScheduled = false;
                cursorFramePacer.cancel(cursorFrameCallback);
            } else {
                cursorFrameScheduled = false;
            }
            accumRemX = 0f;
            accumRemY = 0f;
            if (overlay != null) {
                overlay.setActivelyMoving(false);
            }
        }

        private float effectiveCursorDpr() {
            return (cursorDpr > 0f && Float.isFinite(cursorDpr)) ? cursorDpr : 1f;
        }

        private float[] viewportMetrics() {
            if (overlay != null) {
                return overlay.getViewportMetrics(cursorDpr);
            }
            return new float[] { 0f, 0f, cursorDpr };
        }

        private void ensureInitialCursorPosition() {
            final float[] vp = viewportMetrics();
            final float vw = vp[0];
            final float vh = vp[1];
            if (vp[2] > 0f && Float.isFinite(vp[2])) {
                cursorDpr = vp[2];
            }
            if (hasCursorPosition) {
                if (vw > 0f && vh > 0f) {
                    cursorLogicalX = Math.max(0f, Math.min(vw, cursorLogicalX));
                    cursorLogicalY = Math.max(0f, Math.min(vh, cursorLogicalY));
                }
                return;
            }
            if (vw > 0f && vh > 0f) {
                cursorLogicalX = vw * 0.5f;
                cursorLogicalY = vh * 0.5f;
                hasCursorPosition = true;
            } else {
                cursorLogicalX = 0f;
                cursorLogicalY = 0f;
                hasCursorPosition = false;
            }
        }

        private void showCursorNative(boolean resetTimer, boolean emitCallback) {
            if (!nativeCursorMode || !enabled || inPictureInPicture) return;
            final boolean wasVisible = cursorVisible;
            ensureInitialCursorPosition();
            cursorVisible = true;
            if (!wasVisible) {
                if (overlay != null) {
                    overlay.showAt(cursorLogicalX, cursorLogicalY, effectiveCursorDpr());
                }
                if (emitCallback) {
                    callbacks.onCursorStateChanged(true, cursorLogicalX, cursorLogicalY);
                }
            }
            if (resetTimer) {
                syncAutoHideTimer();
            } else {
                cancelAutoHideTimer();
            }
        }

        private void hideCursorNative(long now, boolean emitCallback) {
            cancelAutoHideTimer();
            stopCursorLoop();
            if (cursorButtonDown || syntheticTouchActive) {
                cancelSyntheticTouch(now);
            }
            final boolean wasVisible = cursorVisible;
            cursorVisible = false;
            if (overlay != null) {
                overlay.hide();
            }
            if (wasVisible && emitCallback) {
                callbacks.onCursorStateChanged(false, cursorLogicalX, cursorLogicalY);
            }
        }

        private void onCursorFrame(long frameTimeNanos) {
            cursorFrameScheduled = false;
            if (!nativeCursorMode || !enabled || !cursorVisible || inPictureInPicture) {
                lastCursorFrameNanos = 0L;
                accumRemX = 0f;
                accumRemY = 0f;
                if (overlay != null) overlay.setActivelyMoving(false);
                return;
            }
            final float[] vec = applyRadialCurve(cursorRawX(), cursorRawY(), CURSOR_CURVE_EXPONENT);
            if (vec == null) {
                stopCursorLoop();
                syncAutoHideTimer();
                return;
            }
            final float dtSeconds;
            if (lastCursorFrameNanos == 0L || frameTimeNanos <= lastCursorFrameNanos) {
                dtSeconds = FIRST_FRAME_DT_SECONDS;
            } else {
                dtSeconds = Math.min(
                        MAX_DT_SECONDS,
                        (frameTimeNanos - lastCursorFrameNanos) / 1_000_000_000.0f);
            }
            lastCursorFrameNanos = frameTimeNanos;

            final float[] vp = viewportMetrics();
            final float vw = vp[0];
            final float vh = vp[1];
            if (vp[2] > 0f && Float.isFinite(vp[2])) {
                cursorDpr = vp[2];
            }
            if (!hasCursorPosition && vw > 0f && vh > 0f) {
                cursorLogicalX = vw * 0.5f;
                cursorLogicalY = vh * 0.5f;
                hasCursorPosition = true;
            }
            final float activeDpr = effectiveCursorDpr();
            final float stepSize = activeDpr > 1.0f ? (1.0f / activeDpr) : 1.0f;
            accumRemX += vec[0] * cursorSpeedPxPerSec * dtSeconds;
            accumRemY += vec[1] * cursorSpeedPxPerSec * dtSeconds;
            // Truncation toward zero matches Dart's SubPixelAccumulator.consumeStep().
            final float tx = (float) ((long) (accumRemX / stepSize)) * stepSize;
            final float ty = (float) ((long) (accumRemY / stepSize)) * stepSize;
            accumRemX -= tx;
            accumRemY -= ty;

            final boolean hadStep = tx != 0f || ty != 0f;
            boolean moved = false;
            if (hadStep) {
                float nextX = cursorLogicalX + tx;
                float nextY = cursorLogicalY + ty;
                if (vw > 0f && vh > 0f) {
                    nextX = Math.max(0f, Math.min(vw, nextX));
                    nextY = Math.max(0f, Math.min(vh, nextY));
                }
                if (nextX != cursorLogicalX || nextY != cursorLogicalY) {
                    cursorLogicalX = nextX;
                    cursorLogicalY = nextY;
                    hasCursorPosition = true;
                    moved = true;
                }
            }

            if (moved) {
                if (overlay != null) {
                    overlay.updatePosition(cursorLogicalX, cursorLogicalY, activeDpr, true);
                }
                final long now = clock.uptimeMillis();
                if (syntheticTouchActive && overlay != null) {
                    final float[] decor = overlay.resolveDecorTouchCoords(
                            cursorLogicalX, cursorLogicalY, activeDpr, /* refreshGeometry= */ false);
                    cursorWindowX = decor[0];
                    cursorWindowY = decor[1];
                    callbacks.injectSyntheticTouch(
                            TOUCH_MOVE, cursorWindowX, cursorWindowY, syntheticDownTime, now);
                }
                if (hasSentNonZero
                        && (Math.abs(cursorLogicalX - sentCursorX) >= CURSOR_PIGGYBACK_DELTA_PX
                                || Math.abs(cursorLogicalY - sentCursorY)
                                        >= CURSOR_PIGGYBACK_DELTA_PX)) {
                    hasPendingAnalog = true;
                    if (!analogFrameScheduled) {
                        analogFrameScheduled = true;
                        framePacer.postFrame(analogFlushTask);
                    }
                }
                if (hoverLookup && !cursorButtonDown
                        && (now - lastHoverLookupMs >= HOVER_LOOKUP_THROTTLE_MS)) {
                    lastHoverLookupMs = now;
                    callbacks.onCursorHoverMove(cursorLogicalX, cursorLogicalY);
                }
            } else if (!hadStep && overlay != null) {
                // Keep LTPO HIGH vote active while a slow sub-pixel move is accumulating.
                overlay.setActivelyMoving(true);
            } else if (overlay != null) {
                // Clamped at screen edge with zero delta: release HIGH vote cleanly.
                overlay.setActivelyMoving(false);
            }

            if (cursorFramePacer != null) {
                cursorFrameScheduled = true;
                cursorFramePacer.postFrame(cursorFrameCallback);
            }
        }

        boolean isEnabled() {
            return enabled;
        }

        boolean isCursorVisible() {
            return cursorVisible;
        }

        boolean isCursorButtonDown() {
            return cursorButtonDown;
        }

        float getCursorLogicalX() {
            return cursorLogicalX;
        }

        float getCursorLogicalY() {
            return cursorLogicalY;
        }

        boolean isCursorLoopActive() {
            return cursorFrameScheduled;
        }

        boolean isAutoHideScheduled() {
            return autoHideScheduled;
        }

        void syncConfig(
                boolean enabled,
                int[] toggleKeyCodes,
                boolean shortcutCaptureActive,
                boolean rawInputClaimed,
                boolean suspendSelectForLookup,
                boolean cursorVisible,
                long now) {
            syncConfig(
                    enabled,
                    toggleKeyCodes,
                    shortcutCaptureActive,
                    rawInputClaimed,
                    suspendSelectForLookup,
                    cursorVisible,
                    this.activationAutoWake,
                    this.shortcutAutoHide,
                    this.cursorStickRight,
                    this.cursorSpeedPxPerSec,
                    this.deadzone,
                    this.autoHideSeconds,
                    this.hoverLookup,
                    now);
        }

        void syncConfig(
                boolean enabled,
                int[] toggleKeyCodes,
                boolean shortcutCaptureActive,
                boolean rawInputClaimed,
                boolean suspendSelectForLookup,
                boolean cursorVisible,
                boolean activationAutoWake,
                boolean shortcutAutoHide,
                boolean cursorStickRight,
                float cursorSpeedPxPerSec,
                float deadzone,
                int autoHideSeconds,
                boolean hoverLookup,
                long now) {
            final int[] currentClickCodes = copyClickKeyCodes();
            syncConfig(
                    enabled,
                    toggleKeyCodes,
                    currentClickCodes,
                    shortcutCaptureActive,
                    rawInputClaimed,
                    suspendSelectForLookup,
                    cursorVisible,
                    activationAutoWake,
                    shortcutAutoHide,
                    cursorStickRight,
                    cursorSpeedPxPerSec,
                    deadzone,
                    autoHideSeconds,
                    hoverLookup,
                    now);
        }

        private int[] copyClickKeyCodes() {
            final int[] copy = new int[clickKeyCodes.size()];
            int idx = 0;
            for (Integer code : clickKeyCodes) {
                copy[idx++] = code;
            }
            return copy;
        }

        void syncConfig(
                boolean enabled,
                int[] toggleKeyCodes,
                int[] clickKeyCodes,
                boolean shortcutCaptureActive,
                boolean rawInputClaimed,
                boolean suspendSelectForLookup,
                boolean cursorVisible,
                boolean activationAutoWake,
                boolean shortcutAutoHide,
                boolean cursorStickRight,
                float cursorSpeedPxPerSec,
                float deadzone,
                int autoHideSeconds,
                boolean hoverLookup,
                long now) {
            final boolean wasEnabled = this.enabled;
            final boolean stickChanged = this.cursorStickRight != cursorStickRight;
            this.enabled = enabled;
            this.toggleKeyCodes.clear();
            if (toggleKeyCodes != null) {
                for (int code : toggleKeyCodes) {
                    if (code > 0) this.toggleKeyCodes.add(code);
                }
            }
            this.clickKeyCodes.clear();
            if (clickKeyCodes != null) {
                for (int code : clickKeyCodes) {
                    if (code > 0) this.clickKeyCodes.add(code);
                }
            }
            if ((cursorButtonDown || syntheticTouchActive)
                    && activeClickKeyCode != KeyEvent.KEYCODE_UNKNOWN
                    && !this.clickKeyCodes.contains(activeClickKeyCode)) {
                cancelSyntheticTouch(now);
            }
            this.shortcutCaptureActive = shortcutCaptureActive;
            this.rawInputClaimed = rawInputClaimed;
            this.suspendSelectForLookup = suspendSelectForLookup;
            this.activationAutoWake = activationAutoWake;
            this.shortcutAutoHide = shortcutAutoHide;
            this.cursorStickRight = cursorStickRight;
            this.cursorSpeedPxPerSec = clampFinite(
                    cursorSpeedPxPerSec, DEFAULT_CURSOR_SPEED, MIN_CURSOR_SPEED, MAX_CURSOR_SPEED);
            this.deadzone = clampFinite(deadzone, DEFAULT_DEADZONE, MIN_DEADZONE, MAX_DEADZONE);
            this.autoHideSeconds = Math.max(0, autoHideSeconds);
            this.hoverLookup = hoverLookup;

            if (nativeCursorMode) {
                if (!enabled) {
                    if (wasEnabled || this.cursorVisible) {
                        resetAndHide(now);
                    }
                    return;
                }
                if (stickChanged) {
                    cancelPendingAnalogFrame();
                    if (hasSentNonZero) {
                        sentLx = 0f;
                        sentLy = 0f;
                        sentRx = 0f;
                        sentRy = 0f;
                        hasSentNonZero = false;
                        emitAnalogState(0f, 0f, 0f, 0f);
                    }
                }
                if (this.cursorVisible) {
                    syncAutoHideTimer();
                    if (isCursorStickActive()) {
                        startCursorLoopIfNeeded();
                    } else {
                        stopCursorLoop();
                    }
                }
                return;
            }

            setCursorVisible(enabled && cursorVisible, now);
            if (wasEnabled && !enabled) {
                resetAll(now);
            }
        }

        void setShortcutCaptureActive(boolean active) {
            this.shortcutCaptureActive = active;
        }

        void setSuspendToggle(boolean rawInputClaimed, boolean suspendSelectForLookup) {
            this.rawInputClaimed = rawInputClaimed;
            this.suspendSelectForLookup = suspendSelectForLookup;
        }

        void toggleCursor(long now) {
            if (!enabled) return;
            if (!nativeCursorMode) {
                callbacks.onToggleCursorShortcut();
                return;
            }
            if (cursorVisible) {
                hideCursorNative(now, /* emitCallback= */ true);
            } else {
                showCursorNative(/* resetTimer= */ true, /* emitCallback= */ true);
            }
        }

        void setCursorVisible(boolean visible, long now) {
            if (nativeCursorMode) {
                if (visible) {
                    showCursorNative(/* resetTimer= */ true, /* emitCallback= */ false);
                } else {
                    hideCursorNative(now, /* emitCallback= */ false);
                }
                return;
            }
            if (!visible && (cursorButtonDown || syntheticTouchActive)) {
                cancelSyntheticTouch(now);
            }
            this.cursorVisible = visible;
        }

        void setInPictureInPicture(boolean inPiP, long now) {
            this.inPictureInPicture = inPiP;
            if (inPiP) {
                resetAndHide(now);
            }
        }

        void updateCursorWindowPosition(float windowX, float windowY, long now) {
            this.cursorWindowX = windowX;
            this.cursorWindowY = windowY;
            if (syntheticTouchActive) {
                callbacks.injectSyntheticTouch(
                        TOUCH_MOVE, cursorWindowX, cursorWindowY, syntheticDownTime, now);
            }
        }

        void dispatchSyntheticTouch(int touchAction, float windowX, float windowY, long now) {
            switch (touchAction) {
                case TOUCH_DOWN:
                    if (!enabled || !cursorVisible) return;
                    if (syntheticTouchActive) {
                        callbacks.injectSyntheticTouch(
                                TOUCH_CANCEL,
                                cursorWindowX,
                                cursorWindowY,
                                syntheticDownTime,
                                now);
                    }
                    syntheticTouchActive = true;
                    syntheticDownTime = now;
                    cursorWindowX = windowX;
                    cursorWindowY = windowY;
                    callbacks.injectSyntheticTouch(
                            TOUCH_DOWN, windowX, windowY, syntheticDownTime, now);
                    break;
                case TOUCH_MOVE:
                    if (!syntheticTouchActive) return;
                    cursorWindowX = windowX;
                    cursorWindowY = windowY;
                    callbacks.injectSyntheticTouch(
                            TOUCH_MOVE, windowX, windowY, syntheticDownTime, now);
                    break;
                case TOUCH_UP:
                    if (!syntheticTouchActive) return;
                    syntheticTouchActive = false;
                    cursorWindowX = windowX;
                    cursorWindowY = windowY;
                    callbacks.injectSyntheticTouch(
                            TOUCH_UP, windowX, windowY, syntheticDownTime, now);
                    break;
                case TOUCH_CANCEL:
                default:
                    cancelSyntheticTouch(now);
                    break;
            }
        }

        void cancelSyntheticTouch(long now) {
            final boolean wasTouch = syntheticTouchActive;
            final boolean wasButton = cursorButtonDown;
            syntheticTouchActive = false;
            cursorButtonDown = false;
            activeClickKeyCode = KeyEvent.KEYCODE_UNKNOWN;
            if (overlay != null) {
                overlay.setPressedVisual(false);
            }
            if (wasTouch) {
                callbacks.injectSyntheticTouch(
                        TOUCH_CANCEL, cursorWindowX, cursorWindowY, syntheticDownTime, now);
            }
            if (wasButton) {
                callbacks.onCursorPrimaryButtonWithPos(false, cursorLogicalX, cursorLogicalY);
            }
        }

        StickAxes axesForDevice(int deviceId, AxisRanges ranges) {
            StickAxes axes = stickAxesByDevice.get(deviceId);
            if (axes == null) {
                axes = resolveStickAxes(ranges);
                stickAxesByDevice.put(deviceId, axes);
            }
            return axes;
        }

        /**
         * Processes one joystick motion sample. Returns {@code true} when the
         * event is consumed (whenever {@code enabled == true}).
         */
        boolean onJoystickMotion(
                int deviceId,
                float lx,
                float ly,
                float rx,
                float ry,
                float hatX,
                float hatY,
                long eventTime) {
            if (!enabled) return false;
            final float nlx = snapNoise(lx);
            final float nly = snapNoise(ly);
            final float nrx = snapNoise(rx);
            final float nry = snapNoise(ry);
            rawLx = nlx;
            rawLy = nly;
            rawRx = nrx;
            rawRy = nry;
            final boolean isZero =
                    nlx == 0f && nly == 0f && nrx == 0f && nry == 0f;
            if (!isZero) {
                activeStickDeviceId = deviceId;
                lastGamepadDeviceId = deviceId;
            }

            if (nativeCursorMode) {
                // 1. Cursor stick drives native 120 Hz sub-window (0 IPC when scroll is neutral).
                if (isCursorStickActive()) {
                    if (activationAutoWake && !cursorVisible && !inPictureInPicture) {
                        showCursorNative(/* resetTimer= */ false, /* emitCallback= */ true);
                    } else if (cursorVisible) {
                        cancelAutoHideTimer();
                    }
                    if (cursorVisible && !inPictureInPicture) {
                        startCursorLoopIfNeeded();
                    }
                } else {
                    stopCursorLoop();
                    if (cursorVisible) {
                        syncAutoHideTimer();
                    }
                }

                // 2. Scroll stick routes to Dart ONLY when outside deadzone (zeroes cursor slots
                // and piggybacks exact cursorLogicalX/Y).
                if (isScrollStickActive()) {
                    pendingLx = cursorStickRight ? nlx : 0f;
                    pendingLy = cursorStickRight ? nly : 0f;
                    pendingRx = cursorStickRight ? 0f : nrx;
                    pendingRy = cursorStickRight ? 0f : nry;
                    if (isSignificantChange(pendingLx, pendingLy, pendingRx, pendingRy)) {
                        hasPendingAnalog = true;
                        if (!analogFrameScheduled) {
                            analogFrameScheduled = true;
                            framePacer.postFrame(analogFlushTask);
                        }
                    }
                } else {
                    cancelPendingAnalogFrame();
                    if (hasSentNonZero) {
                        sentLx = 0f;
                        sentLy = 0f;
                        sentRx = 0f;
                        sentRy = 0f;
                        sentCursorX = cursorLogicalX;
                        sentCursorY = cursorLogicalY;
                        hasSentNonZero = false;
                        emitAnalogState(0f, 0f, 0f, 0f);
                    }
                }
                hatDpad.stepHat(deviceId, hatX, hatY, eventTime);
                return true;
            }

            if (isZero) {
                cancelPendingAnalogFrame();
                if (hasSentNonZero) {
                    sentLx = 0f;
                    sentLy = 0f;
                    sentRx = 0f;
                    sentRy = 0f;
                    hasSentNonZero = false;
                    callbacks.onAnalogState(0f, 0f, 0f, 0f);
                }
            } else {
                pendingLx = nlx;
                pendingLy = nly;
                pendingRx = nrx;
                pendingRy = nry;
                if (isSignificantChange(nlx, nly, nrx, nry)) {
                    hasPendingAnalog = true;
                    if (!analogFrameScheduled) {
                        analogFrameScheduled = true;
                        framePacer.postFrame(analogFlushTask);
                    }
                }
            }
            hatDpad.stepHat(deviceId, hatX, hatY, eventTime);
            return true;
        }

        private boolean isClickKeyIntercepted(int keyCode, int source) {
            if (!enabled || !cursorVisible || shortcutCaptureActive || rawInputClaimed) {
                return false;
            }
            if (!clickKeyCodes.contains(keyCode)) return false;
            return isGamepadButtonKeyCode(keyCode) || isGamepadKeySource(source);
        }

        private boolean isToggleKeyIntercepted(int keyCode, int source) {
            if (!enabled || shortcutCaptureActive) return false;
            if (!toggleKeyCodes.contains(keyCode)) return false;
            if (rawInputClaimed) return false;
            if (suspendSelectForLookup && keyCode == KeyEvent.KEYCODE_BUTTON_SELECT) {
                return false;
            }
            return isGamepadButtonKeyCode(keyCode) || isGamepadKeySource(source);
        }

        /**
         * Handles key events before {@code super.dispatchKeyEvent} (and therefore
         * before focused WebViews). Returns {@code true} to consume the event.
         */
        boolean handleKeyEvent(
                Object token,
                int deviceId,
                int keyCode,
                int action,
                int repeatCount,
                long downTime,
                long eventTime,
                int scanCode,
                int source,
                boolean isDispatchingSynthesizedDpad) {
            if (!isDispatchingSynthesizedDpad
                    && hatDpad.consumeSynthesizedRedispatch(
                            token, deviceId, keyCode, action, downTime, eventTime, scanCode, source)) {
                return false;
            }
            if (!enabled) return false;
            if (isGamepadKeySource(source) && deviceId > 0) {
                lastGamepadDeviceId = deviceId;
            }

            if (!isDispatchingSynthesizedDpad
                    && hatDpad.shouldConsumePhysicalDpadKey(deviceId, keyCode, action, repeatCount)) {
                if (cursorVisible && !shortcutCaptureActive && action == KeyEvent.ACTION_DOWN) {
                    if (nativeCursorMode) {
                        hideCursorNative(eventTime, /* emitCallback= */ false);
                    } else {
                        setCursorVisible(false, eventTime);
                    }
                    callbacks.onPhysicalDpadUsedWithPos(cursorLogicalX, cursorLogicalY);
                }
                return true;
            }

            if (isToggleKeyIntercepted(keyCode, source)) {
                if (action == KeyEvent.ACTION_DOWN && repeatCount == 0) {
                    if (cursorButtonDown || syntheticTouchActive) {
                        cancelSyntheticTouch(eventTime);
                    }
                    if (nativeCursorMode) {
                        toggleCursor(eventTime);
                    } else {
                        callbacks.onToggleCursorShortcut();
                    }
                }
                return true;
            }

            if (isClickKeyIntercepted(keyCode, source)
                    || (cursorButtonDown
                            && keyCode == activeClickKeyCode
                            && action == KeyEvent.ACTION_UP)) {
                if (action == KeyEvent.ACTION_DOWN) {
                    if (repeatCount == 0 && !cursorButtonDown) {
                        activeClickKeyCode = keyCode;
                        cursorButtonDown = true;
                        if (nativeCursorMode) {
                            cancelAutoHideTimer();
                            if (overlay != null) {
                                ensureInitialCursorPosition();
                                overlay.setPressedVisual(true);
                                final float[] decor = overlay.resolveDecorTouchCoords(
                                        cursorLogicalX,
                                        cursorLogicalY,
                                        effectiveCursorDpr(),
                                        /* refreshGeometry= */ true);
                                cursorWindowX = decor[0];
                                cursorWindowY = decor[1];
                            }
                            // FIFO order: notify Dart BEFORE TOUCH_DOWN so
                            // _syntheticPointerDepth increments before PointerDownEvent.
                            callbacks.onCursorPrimaryButtonWithPos(
                                    true, cursorLogicalX, cursorLogicalY);
                            syntheticTouchActive = true;
                            syntheticDownTime = eventTime;
                            callbacks.injectSyntheticTouch(
                                    TOUCH_DOWN,
                                    cursorWindowX,
                                    cursorWindowY,
                                    syntheticDownTime,
                                    eventTime);
                        } else {
                            callbacks.onCursorPrimaryButton(true);
                        }
                    }
                    // Consume and ignore repeatCount > 0 (enables long-press & drag).
                    return true;
                }
                if (action == KeyEvent.ACTION_UP) {
                    if (cursorButtonDown
                            && (activeClickKeyCode == KeyEvent.KEYCODE_UNKNOWN
                                    || keyCode == activeClickKeyCode)) {
                        activeClickKeyCode = KeyEvent.KEYCODE_UNKNOWN;
                        cursorButtonDown = false;
                        if (nativeCursorMode) {
                            if (overlay != null) {
                                overlay.setPressedVisual(false);
                            }
                            // FIFO order: inject TOUCH_UP BEFORE notifying Dart so
                            // PointerUpEvent runs while _syntheticPointerDepth > 0.
                            if (syntheticTouchActive) {
                                syntheticTouchActive = false;
                                callbacks.injectSyntheticTouch(
                                        TOUCH_UP,
                                        cursorWindowX,
                                        cursorWindowY,
                                        syntheticDownTime,
                                        eventTime);
                            }
                            callbacks.onCursorPrimaryButtonWithPos(
                                    false, cursorLogicalX, cursorLogicalY);
                            syncAutoHideTimer();
                        } else {
                            callbacks.onCursorPrimaryButton(false);
                        }
                    }
                    return true;
                }
                return true;
            }

            if (cursorVisible
                    && !shortcutCaptureActive
                    && action == KeyEvent.ACTION_DOWN
                    && isDpadKeyCode(keyCode)
                    && isGamepadKeySource(source)) {
                if (nativeCursorMode) {
                    hideCursorNative(eventTime, /* emitCallback= */ false);
                } else {
                    setCursorVisible(false, eventTime);
                }
                callbacks.onPhysicalDpadUsedWithPos(cursorLogicalX, cursorLogicalY);
                // Do NOT consume: let the first D-pad press immediately drive focus/action.
                return false;
            }

            return false;
        }

        void onRealTouchDown(int toolType, int deviceId, boolean isDispatchingSynthetic, long now) {
            if (isDispatchingSynthetic || deviceId == SYNTHETIC_DEVICE_ID) return;
            if (!enabled || !cursorVisible) return;
            if (toolType == MotionEvent.TOOL_TYPE_FINGER
                    || toolType == MotionEvent.TOOL_TYPE_STYLUS) {
                if (nativeCursorMode) {
                    hideCursorNative(now, /* emitCallback= */ false);
                } else {
                    setCursorVisible(false, now);
                }
                callbacks.onRealTouchDetectedWithPos(cursorLogicalX, cursorLogicalY);
            }
        }

        void onDeviceRemoved(int deviceId, long now) {
            stickAxesByDevice.remove(deviceId);
            hatDpad.releaseDevice(deviceId, now);
            if (activeStickDeviceId == deviceId || lastGamepadDeviceId == deviceId) {
                activeStickDeviceId = -1;
                lastGamepadDeviceId = -1;
                zeroAxes();
                if (nativeCursorMode) {
                    hideCursorNative(now, /* emitCallback= */ true);
                } else if (cursorButtonDown || syntheticTouchActive) {
                    cancelSyntheticTouch(now);
                }
                callbacks.onAnalogReset();
            }
        }

        void resetAndHide(long now) {
            hideCursorNative(now, /* emitCallback= */ true);
            hatDpad.releaseAll(now);
            zeroAxes();
            stickAxesByDevice.clear();
            activeStickDeviceId = -1;
            lastGamepadDeviceId = -1;
            callbacks.onAnalogReset();
        }

        void resetAll(long now) {
            if (nativeCursorMode) {
                cancelAutoHideTimer();
                stopCursorLoop();
            }
            if (cursorButtonDown || syntheticTouchActive) {
                cancelSyntheticTouch(now);
            }
            hatDpad.releaseAll(now);
            zeroAxes();
            stickAxesByDevice.clear();
            activeStickDeviceId = -1;
            callbacks.onAnalogReset();
        }

        private void zeroAxes() {
            cancelPendingAnalogFrame();
            rawLx = 0f;
            rawLy = 0f;
            rawRx = 0f;
            rawRy = 0f;
            sentLx = 0f;
            sentLy = 0f;
            sentRx = 0f;
            sentRy = 0f;
            pendingLx = 0f;
            pendingLy = 0f;
            pendingRx = 0f;
            pendingRy = 0f;
            hasSentNonZero = false;
        }
    }

    /** Listener notified by {@link GamepadAnalogBridge} to talk to Flutter / Activity. */
    public interface Host {
        void sendEvent(String method, Object arguments);
        void dispatchSynthesizedDpadKey(KeyEvent event);
        View getDecorView();
        View getFlutterView();
    }

    private final Host host;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final int[] viewLocation = new int[2];
    private final MotionEvent.PointerProperties[] pointerProps =
            new MotionEvent.PointerProperties[1];
    private final MotionEvent.PointerCoords[] pointerCoords =
            new MotionEvent.PointerCoords[1];

    private boolean dispatchingSyntheticTouch = false;
    private float cachedLogicalX = 0f;
    private float cachedLogicalY = 0f;
    private float cachedDpr = 0f;
    private int cachedViewLocX = 0;
    private int cachedViewLocY = 0;
    private boolean hasCachedViewLocation = false;
    private final Map<Runnable, Choreographer.FrameCallback> frameCallbacks = new HashMap<>();
    private final Map<CursorFrameCallback, Choreographer.FrameCallback> cursorFrameCallbacks =
            new HashMap<>();
    private GamepadCursorOverlayWindow cursorOverlayWindow;

    final BridgeCore core;

    public GamepadAnalogBridge(Host host, android.content.Context context) {
        this.host = host;
        pointerProps[0] = new MotionEvent.PointerProperties();
        pointerProps[0].id = 0;
        pointerProps[0].toolType = MotionEvent.TOOL_TYPE_FINGER;
        pointerCoords[0] = new MotionEvent.PointerCoords();
        pointerCoords[0].pressure = 1.0f;
        pointerCoords[0].size = 0.01f;

        final long repeatDelay = Math.max(
                100L, ViewConfiguration.getKeyRepeatTimeout());
        final long repeatInterval = Math.max(
                16L, ViewConfiguration.getKeyRepeatDelay());

        final Scheduler scheduler = new Scheduler() {
            @Override
            public void postDelayed(Runnable task, long delayMs) {
                mainHandler.postDelayed(task, delayMs);
            }

            @Override
            public void cancel(Runnable task) {
                mainHandler.removeCallbacks(task);
            }
        };

        final BridgeCallbacks callbacks = new BridgeCallbacks() {
            @Override
            public void onAnalogState(float lx, float ly, float rx, float ry) {
                host.sendEvent(
                        "onAnalogState",
                        Arrays.asList((double) lx, (double) ly, (double) rx, (double) ry));
            }

            @Override
            public void onAnalogStateWithCursor(
                    float lx, float ly, float rx, float ry, float cursorX, float cursorY) {
                host.sendEvent(
                        "onAnalogState",
                        Arrays.asList(
                                (double) lx,
                                (double) ly,
                                (double) rx,
                                (double) ry,
                                (double) cursorX,
                                (double) cursorY));
            }

            @Override
            public void onToggleCursorShortcut() {
                host.sendEvent("onToggleCursorShortcut", null);
            }

            @Override
            public void onCursorStateChanged(boolean visible, float cursorX, float cursorY) {
                host.sendEvent(
                        "onCursorStateChanged",
                        Arrays.asList(visible, (double) cursorX, (double) cursorY));
            }

            @Override
            public void onCursorHoverMove(float cursorX, float cursorY) {
                host.sendEvent(
                        "onCursorHoverMove",
                        Arrays.asList((double) cursorX, (double) cursorY));
            }

            @Override
            public void onCursorPrimaryButton(boolean down) {
                host.sendEvent("onCursorPrimaryButton", down);
            }

            @Override
            public void onCursorPrimaryButtonWithPos(boolean down, float cursorX, float cursorY) {
                host.sendEvent(
                        "onCursorPrimaryButton",
                        Arrays.asList(down, (double) cursorX, (double) cursorY));
            }

            @Override
            public void onRealTouchDetected() {
                host.sendEvent("onRealTouchDetected", null);
            }

            @Override
            public void onRealTouchDetectedWithPos(float cursorX, float cursorY) {
                host.sendEvent(
                        "onRealTouchDetected",
                        Arrays.asList((double) cursorX, (double) cursorY));
            }

            @Override
            public void onPhysicalDpadUsed() {
                host.sendEvent("onPhysicalDpadUsed", null);
            }

            @Override
            public void onPhysicalDpadUsedWithPos(float cursorX, float cursorY) {
                host.sendEvent(
                        "onPhysicalDpadUsed",
                        Arrays.asList((double) cursorX, (double) cursorY));
            }

            @Override
            public void onAnalogReset() {
                host.sendEvent("onAnalogReset", null);
            }

            @Override
            public void dispatchSynthesizedDpad(
                    int action,
                    int keyCode,
                    int deviceId,
                    int repeatCount,
                    long downTime,
                    long eventTime,
                    int source) {
                host.dispatchSynthesizedDpadKey(new KeyEvent(
                        downTime,
                        eventTime,
                        action,
                        keyCode,
                        repeatCount,
                        /* metaState= */ 0,
                        deviceId,
                        /* scancode= */ 0,
                        /* flags= */ 0,
                        source));
            }

            @Override
            public void injectSyntheticTouch(
                    int touchAction, float windowX, float windowY, long downTime, long eventTime) {
                dispatchTouchOnDecorView(touchAction, windowX, windowY, downTime, eventTime);
            }
        };

        final FramePacer framePacer = new FramePacer() {
            @Override
            public void postFrame(Runnable task) {
                Choreographer.FrameCallback cb = frameCallbacks.get(task);
                if (cb == null) {
                    cb = frameTimeNanos -> {
                        frameCallbacks.remove(task);
                        task.run();
                    };
                    frameCallbacks.put(task, cb);
                }
                Choreographer.getInstance().postFrameCallback(cb);
            }

            @Override
            public void cancel(Runnable task) {
                final Choreographer.FrameCallback cb = frameCallbacks.remove(task);
                if (cb != null) {
                    Choreographer.getInstance().removeFrameCallback(cb);
                }
            }
        };

        final CursorFramePacer cursorFramePacer = new CursorFramePacer() {
            @Override
            public void postFrame(CursorFrameCallback callback) {
                Choreographer.FrameCallback cb = cursorFrameCallbacks.get(callback);
                if (cb == null) {
                    cb = frameTimeNanos -> {
                        cursorFrameCallbacks.remove(callback);
                        callback.onFrame(frameTimeNanos);
                    };
                    cursorFrameCallbacks.put(callback, cb);
                }
                Choreographer.getInstance().postFrameCallback(cb);
            }

            @Override
            public void cancel(CursorFrameCallback callback) {
                final Choreographer.FrameCallback cb = cursorFrameCallbacks.remove(callback);
                if (cb != null) {
                    Choreographer.getInstance().removeFrameCallback(cb);
                }
            }
        };

        this.core = new BridgeCore(
                callbacks,
                scheduler,
                SystemClock::uptimeMillis,
                framePacer,
                cursorFramePacer,
                null,
                /* nativeCursorMode= */ true,
                repeatDelay,
                repeatInterval);
    }

    public void attachCursorOverlay(GamepadCursorOverlayWindow overlayWindow) {
        this.cursorOverlayWindow = overlayWindow;
        if (overlayWindow == null) {
            core.setCursorOverlay(null);
            return;
        }
        core.setCursorOverlay(new CursorOverlaySink() {
            @Override
            public void showAt(float logicalX, float logicalY, float dpr) {
                overlayWindow.showAt(logicalX, logicalY, dpr);
            }

            @Override
            public void updatePosition(
                    float logicalX, float logicalY, float dpr, boolean activelyMoving) {
                overlayWindow.updatePosition(logicalX, logicalY, dpr, activelyMoving);
            }

            @Override
            public void setActivelyMoving(boolean moving) {
                overlayWindow.setActivelyMoving(moving);
            }

            @Override
            public void hide() {
                overlayWindow.hide();
            }

            @Override
            public void setPressedVisual(boolean pressed) {
                overlayWindow.setPressedVisual(pressed);
            }

            @Override
            public float[] getViewportMetrics(float fallbackDpr) {
                return overlayWindow.getViewportMetrics(fallbackDpr);
            }

            @Override
            public float[] resolveDecorTouchCoords(
                    float logicalX, float logicalY, float dpr, boolean refreshGeometry) {
                return overlayWindow.resolveDecorTouchCoords(
                        logicalX, logicalY, dpr, refreshGeometry);
            }
        });
    }

    public boolean isEnabled() {
        return core.isEnabled();
    }

    public void syncConfig(
            boolean enabled,
            int[] toggleKeyCodes,
            int[] clickKeyCodes,
            boolean shortcutCaptureActive,
            boolean rawInputClaimed,
            boolean suspendSelectForLookup,
            boolean cursorVisible,
            boolean activationAutoWake,
            boolean shortcutAutoHide,
            boolean cursorStickRight,
            float cursorSpeedPxPerSec,
            float deadzone,
            int autoHideSeconds,
            boolean hoverLookup) {
        core.syncConfig(
                enabled,
                toggleKeyCodes,
                clickKeyCodes,
                shortcutCaptureActive,
                rawInputClaimed,
                suspendSelectForLookup,
                cursorVisible,
                activationAutoWake,
                shortcutAutoHide,
                cursorStickRight,
                cursorSpeedPxPerSec,
                deadzone,
                autoHideSeconds,
                hoverLookup,
                SystemClock.uptimeMillis());
    }

    public void syncConfig(
            boolean enabled,
            int[] toggleKeyCodes,
            boolean shortcutCaptureActive,
            boolean rawInputClaimed,
            boolean suspendSelectForLookup,
            boolean cursorVisible,
            boolean activationAutoWake,
            boolean shortcutAutoHide,
            boolean cursorStickRight,
            float cursorSpeedPxPerSec,
            float deadzone,
            int autoHideSeconds,
            boolean hoverLookup) {
        core.syncConfig(
                enabled,
                toggleKeyCodes,
                shortcutCaptureActive,
                rawInputClaimed,
                suspendSelectForLookup,
                cursorVisible,
                activationAutoWake,
                shortcutAutoHide,
                cursorStickRight,
                cursorSpeedPxPerSec,
                deadzone,
                autoHideSeconds,
                hoverLookup,
                SystemClock.uptimeMillis());
    }

    public void toggleCursor() {
        core.toggleCursor(SystemClock.uptimeMillis());
    }

    public void setCursorStyle(GamepadCursorStyle style) {
        if (cursorOverlayWindow != null) {
            cursorOverlayWindow.setStyle(style);
        }
    }

    public void setCursorVisible(boolean visible) {
        core.setCursorVisible(visible, SystemClock.uptimeMillis());
    }

    public void setShortcutCaptureActive(boolean active) {
        core.setShortcutCaptureActive(active);
    }

    public void setSuspendToggle(boolean rawInputClaimed, boolean suspendSelectForLookup) {
        core.setSuspendToggle(rawInputClaimed, suspendSelectForLookup);
    }

    public void onActivityAttachedToWindow() {
        if (cursorOverlayWindow != null) {
            cursorOverlayWindow.onActivityAttachedToWindow();
        }
    }

    public void onActivityDetachedFromWindow() {
        core.resetAndHide(SystemClock.uptimeMillis());
        if (cursorOverlayWindow != null) {
            cursorOverlayWindow.onActivityDetachedFromWindow();
        }
    }

    public void onConfigurationChanged() {
        hasCachedViewLocation = false;
        if (cursorOverlayWindow != null) {
            cursorOverlayWindow.onConfigurationChanged();
        }
    }

    public void onPictureInPictureModeChanged(boolean inPiP, long now) {
        core.setInPictureInPicture(inPiP, now);
        if (cursorOverlayWindow != null) {
            cursorOverlayWindow.onPictureInPictureModeChanged(inPiP);
        }
    }

    public void onWindowFocusChanged(boolean hasFocus, long now) {
        if (!hasFocus) {
            core.resetAndHide(now);
        }
    }

    public void onPause(long now) {
        core.resetAndHide(now);
    }

    public void destroy(long now) {
        core.resetAndHide(now);
        if (cursorOverlayWindow != null) {
            cursorOverlayWindow.destroy();
            cursorOverlayWindow = null;
        }
        core.setCursorOverlay(null);
    }

    public void updateCursorPosition(float logicalX, float logicalY, float devicePixelRatio) {
        cachedLogicalX = logicalX;
        cachedLogicalY = logicalY;
        if (devicePixelRatio > 0f && !Float.isNaN(devicePixelRatio)) {
            cachedDpr = devicePixelRatio;
        }
        final float[] win = resolveWindowCoords(/* refreshLocation= */ true);
        core.updateCursorWindowPosition(win[0], win[1], SystemClock.uptimeMillis());
    }

    public void dispatchSyntheticTouch(
            int touchAction, float logicalX, float logicalY, float devicePixelRatio) {
        cachedLogicalX = logicalX;
        cachedLogicalY = logicalY;
        if (devicePixelRatio > 0f && !Float.isNaN(devicePixelRatio)) {
            cachedDpr = devicePixelRatio;
        }
        final boolean refreshLoc = touchAction == TOUCH_DOWN || !hasCachedViewLocation;
        final float[] win = resolveWindowCoords(refreshLoc);
        core.dispatchSyntheticTouch(touchAction, win[0], win[1], SystemClock.uptimeMillis());
    }

    public void cancelSyntheticTouch() {
        core.cancelSyntheticTouch(SystemClock.uptimeMillis());
    }

    private float[] resolveWindowCoords(boolean refreshLocation) {
        final View flutterView = host.getFlutterView();
        float dpr = cachedDpr;
        if (flutterView != null) {
            if (refreshLocation) {
                flutterView.getLocationInWindow(viewLocation);
                cachedViewLocX = viewLocation[0];
                cachedViewLocY = viewLocation[1];
                hasCachedViewLocation = true;
            }
            if (dpr <= 0f) {
                dpr = flutterView.getResources().getDisplayMetrics().density;
            }
        }
        return logicalToWindowPx(
                cachedLogicalX, cachedLogicalY, dpr, cachedViewLocX, cachedViewLocY);
    }

    private void dispatchTouchOnDecorView(
            int touchAction, float windowX, float windowY, long downTime, long eventTime) {
        final View decorView = host.getDecorView();
        if (decorView == null) return;
        final int action;
        switch (touchAction) {
            case TOUCH_DOWN:
                action = MotionEvent.ACTION_DOWN;
                break;
            case TOUCH_MOVE:
                action = MotionEvent.ACTION_MOVE;
                break;
            case TOUCH_UP:
                action = MotionEvent.ACTION_UP;
                break;
            default:
                action = MotionEvent.ACTION_CANCEL;
                break;
        }
        pointerCoords[0].x = windowX;
        pointerCoords[0].y = windowY;
        final MotionEvent ev = MotionEvent.obtain(
                downTime,
                eventTime,
                action,
                /* pointerCount= */ 1,
                pointerProps,
                pointerCoords,
                /* metaState= */ 0,
                /* buttonState= */ 0,
                /* xPrecision= */ 1.0f,
                /* yPrecision= */ 1.0f,
                SYNTHETIC_DEVICE_ID,
                /* edgeFlags= */ 0,
                InputDevice.SOURCE_TOUCHSCREEN,
                /* flags= */ 0);
        dispatchingSyntheticTouch = true;
        try {
            decorView.dispatchTouchEvent(ev);
        } finally {
            dispatchingSyntheticTouch = false;
            ev.recycle();
        }
    }

    public void recordDispatchedSynthesizedDpadKey(KeyEvent event) {
        core.hatDpad.recordDispatchedSynthesizedDpad(
                event,
                event.getDeviceId(),
                event.getKeyCode(),
                event.getAction(),
                event.getDownTime(),
                event.getEventTime(),
                event.getScanCode(),
                event.getSource());
    }

    public boolean handleKeyEvent(KeyEvent event, boolean isDispatchingSynthesizedDpad) {
        return core.handleKeyEvent(
                event,
                event.getDeviceId(),
                event.getKeyCode(),
                event.getAction(),
                event.getRepeatCount(),
                event.getDownTime(),
                event.getEventTime(),
                event.getScanCode(),
                event.getSource(),
                isDispatchingSynthesizedDpad);
    }

    public boolean onGenericMotionEvent(MotionEvent event) {
        if (!core.isEnabled()) return false;
        if (!event.isFromSource(InputDevice.SOURCE_CLASS_JOYSTICK)
                || event.getAction() != MotionEvent.ACTION_MOVE) {
            return false;
        }
        final InputDevice device = event.getDevice();
        final int deviceId = event.getDeviceId();
        final StickAxes axes;
        if (device != null) {
            axes = core.axesForDevice(deviceId, rangesOf(device));
        } else {
            axes = new StickAxes(
                    MotionEvent.AXIS_X,
                    MotionEvent.AXIS_Y,
                    MotionEvent.AXIS_Z,
                    MotionEvent.AXIS_RZ);
        }
        final float lx = axes.leftX >= 0 ? event.getAxisValue(axes.leftX) : 0f;
        final float ly = axes.leftY >= 0 ? event.getAxisValue(axes.leftY) : 0f;
        final float rx = axes.rightX >= 0 ? event.getAxisValue(axes.rightX) : 0f;
        final float ry = axes.rightY >= 0 ? event.getAxisValue(axes.rightY) : 0f;
        final float hatX = event.getAxisValue(MotionEvent.AXIS_HAT_X);
        final float hatY = event.getAxisValue(MotionEvent.AXIS_HAT_Y);
        return core.onJoystickMotion(deviceId, lx, ly, rx, ry, hatX, hatY, event.getEventTime());
    }

    public void onActivityTouchEvent(MotionEvent ev) {
        if (ev.getActionMasked() != MotionEvent.ACTION_DOWN) return;
        final int toolType = ev.getPointerCount() > 0
                ? ev.getToolType(0)
                : MotionEvent.TOOL_TYPE_UNKNOWN;
        core.onRealTouchDown(
                toolType, ev.getDeviceId(), dispatchingSyntheticTouch, SystemClock.uptimeMillis());
    }

    public void onDeviceRemoved(int deviceId, long now) {
        core.onDeviceRemoved(deviceId, now);
    }

    public void resetAll(long now) {
        core.resetAll(now);
    }

    private static AxisRanges rangesOf(final InputDevice device) {
        return new AxisRanges() {
            private InputDevice.MotionRange range(int axis) {
                final InputDevice.MotionRange joystick =
                        device.getMotionRange(axis, InputDevice.SOURCE_JOYSTICK);
                return joystick != null ? joystick : device.getMotionRange(axis);
            }

            @Override
            public boolean hasAxis(int axis) {
                return range(axis) != null;
            }

            @Override
            public float minOf(int axis) {
                return range(axis).getMin();
            }
        };
    }
}
