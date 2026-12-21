package app.fushi.reader

import android.view.KeyEvent
import android.view.MotionEvent
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * Pure-logic contract of the trigger → L2 / R2 bridge: which motion axis carries
 * a trigger on a given controller layout, and the press / release hysteresis.
 * The Android-typed shell ([GamepadTriggerKeySynthesizer.onGenericMotionEvent])
 * only samples depths and hands them to [GamepadTriggerKeySynthesizer.DeviceTriggers.step].
 */
class GamepadTriggerKeySynthesizerTest {
    /** A controller exposing exactly [axes], with the given range minimum per axis. */
    private fun layout(vararg axes: Pair<Int, Float>): GamepadTriggerKeySynthesizer.AxisRanges {
        val ranges = axes.toMap()
        return object : GamepadTriggerKeySynthesizer.AxisRanges {
            override fun hasAxis(axis: Int): Boolean = ranges.containsKey(axis)
            override fun minOf(axis: Int): Float = ranges.getValue(axis)
        }
    }

    private val left = GamepadTriggerKeySynthesizer.SIDE_LEFT
    private val right = GamepadTriggerKeySynthesizer.SIDE_RIGHT

    @Test
    fun xboxLayoutsUseTheTriggerAxes() {
        // Every Xbox layout shipped in AOSP (02fd / 02e0 / 0b12 / 028e / 02ea) maps
        // the triggers to LTRIGGER / RTRIGGER and the right stick to Z / RZ.
        val xbox = layout(
            MotionEvent.AXIS_LTRIGGER to 0f,
            MotionEvent.AXIS_RTRIGGER to 0f,
            MotionEvent.AXIS_Z to -1f,
            MotionEvent.AXIS_RZ to -1f,
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_LTRIGGER),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(xbox, left),
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_RTRIGGER),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(xbox, right),
        )
    }

    @Test
    fun brakeGasAliasIsSampledToo() {
        // Android's input docs: read LTRIGGER *or* BRAKE, RTRIGGER *or* GAS. A
        // layout exposing both gets both sampled (deepest pull wins downstream).
        val both = layout(
            MotionEvent.AXIS_LTRIGGER to 0f,
            MotionEvent.AXIS_BRAKE to 0f,
            MotionEvent.AXIS_GAS to 0f,
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_LTRIGGER, MotionEvent.AXIS_BRAKE),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(both, left),
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_GAS),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(both, right),
        )
    }

    @Test
    fun unipolarZIsATriggerButCentredZIsTheRightStick() {
        // Wired Xbox pad without its vendor layout: kernel ABS_Z / ABS_RZ come
        // through Generic.kl as AXIS_Z / AXIS_RZ with a 0..1 range.
        val genericWired = layout(
            MotionEvent.AXIS_Z to 0f,
            MotionEvent.AXIS_RZ to 0f,
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_Z),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(genericWired, left),
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_RZ),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(genericWired, right),
        )
        // A centred Z / RZ (-1..1) is the right stick under Android's standard
        // mapping — never read it as a trigger, or pushing the stick right would
        // "press" RT.
        val rightStickOnZ = layout(
            MotionEvent.AXIS_Z to -1f,
            MotionEvent.AXIS_RZ to -1f,
        )
        assertContentEquals(
            intArrayOf(),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(rightStickOnZ, left),
        )
        assertContentEquals(
            intArrayOf(),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(rightStickOnZ, right),
        )
    }

    @Test
    fun legacyZIsIgnoredWhenARealTriggerAxisExists() {
        val mixed = layout(
            MotionEvent.AXIS_LTRIGGER to 0f,
            MotionEvent.AXIS_Z to 0f,
        )
        assertContentEquals(
            intArrayOf(MotionEvent.AXIS_LTRIGGER),
            GamepadTriggerKeySynthesizer.resolveTriggerAxes(mixed, left),
        )
    }

    @Test
    fun edgeHasHysteresis() {
        val press = GamepadTriggerKeySynthesizer.PRESS_DEPTH
        val release = GamepadTriggerKeySynthesizer.RELEASE_DEPTH
        assertTrue(release < press, "release point must sit below the press point")
        // Not pressed: only crossing the press point is an edge.
        assertEquals(0, GamepadTriggerKeySynthesizer.edge(false, 0f))
        assertEquals(0, GamepadTriggerKeySynthesizer.edge(false, press - 0.01f))
        assertEquals(1, GamepadTriggerKeySynthesizer.edge(false, press))
        assertEquals(1, GamepadTriggerKeySynthesizer.edge(false, 1f))
        // Pressed: hovering between the two points is NOT a release.
        assertEquals(0, GamepadTriggerKeySynthesizer.edge(true, press - 0.01f))
        assertEquals(0, GamepadTriggerKeySynthesizer.edge(true, release + 0.01f))
        assertEquals(-1, GamepadTriggerKeySynthesizer.edge(true, release))
        assertEquals(-1, GamepadTriggerKeySynthesizer.edge(true, 0f))
    }

    @Test
    fun pullHoldReleaseEmitsExactlyOneDownAndOneUpPerSide() {
        val triggers = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        val nan = Float.NaN
        // Ramp LT up: nothing until the press point, one DOWN, then silence while held.
        assertContentEquals(intArrayOf(0, 0), triggers.step(floatArrayOf(0.1f, 0f), 10L))
        assertContentEquals(intArrayOf(0, 0), triggers.step(floatArrayOf(0.4f, 0f), 11L))
        assertContentEquals(intArrayOf(1, 0), triggers.step(floatArrayOf(0.6f, 0f), 12L))
        assertEquals(12L, triggers.downTime[left])
        assertContentEquals(intArrayOf(0, 0), triggers.step(floatArrayOf(1.0f, 0f), 13L))
        assertContentEquals(intArrayOf(0, 0), triggers.step(floatArrayOf(0.7f, 0f), 14L))
        // Dip into the hysteresis band: still held.
        assertContentEquals(intArrayOf(0, 0), triggers.step(floatArrayOf(0.35f, 0f), 15L))
        assertTrue(triggers.pressed[left])
        // Below the release point: one UP.
        assertContentEquals(intArrayOf(-1, 0), triggers.step(floatArrayOf(0.1f, 0f), 16L))
        assertFalse(triggers.pressed[left])
        // Both sides are independent; RT pressed in the same frame LT is idle.
        assertContentEquals(intArrayOf(0, 1), triggers.step(floatArrayOf(0f, 0.9f), 17L))
        assertContentEquals(intArrayOf(0, -1), triggers.step(floatArrayOf(0f, 0f), 18L))
        // A side without a trigger axis (NaN depth) never changes state.
        assertContentEquals(intArrayOf(0, 0), triggers.step(floatArrayOf(nan, nan), 19L))
    }

    @Test
    fun sideWithoutAnyTriggerAxisStaysSilent() {
        val leftOnly = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f),
        )
        assertContentEquals(intArrayOf(), leftOnly.axes[right])
        assertContentEquals(intArrayOf(1, 0), leftOnly.step(floatArrayOf(1f, Float.NaN), 1L))
        assertFalse(leftOnly.pressed[right])
    }

    private val none = GamepadTriggerKeySynthesizer.STICK_NONE

    @Test
    fun rightStickAxisPrefersCentredZThenRx() {
        assertEquals(
            MotionEvent.AXIS_Z,
            GamepadTriggerKeySynthesizer.resolveRightStickXAxis(
                layout(MotionEvent.AXIS_Z to -1f, MotionEvent.AXIS_RX to -1f),
            ),
        )
        // Unipolar Z is a trigger, not a stick: fall through to RX.
        assertEquals(
            MotionEvent.AXIS_RX,
            GamepadTriggerKeySynthesizer.resolveRightStickXAxis(
                layout(MotionEvent.AXIS_Z to 0f, MotionEvent.AXIS_RX to -1f),
            ),
        )
        assertEquals(
            MotionEvent.AXIS_RX,
            GamepadTriggerKeySynthesizer.resolveRightStickXAxis(layout(MotionEvent.AXIS_RX to -1f)),
        )
        assertEquals(
            -1,
            GamepadTriggerKeySynthesizer.resolveRightStickXAxis(layout(MotionEvent.AXIS_Z to 0f)),
        )
        assertEquals(-1, GamepadTriggerKeySynthesizer.resolveRightStickXAxis(layout()))
    }

    @Test
    fun stickPressReleaseHasHysteresisAndNoChatter() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(layout(MotionEvent.AXIS_Z to -1f))
        assertContentEquals(intArrayOf(none, none), t.stepStick(0.5f, 1L))
        assertContentEquals(intArrayOf(none, right), t.stepStick(0.6f, 2L))
        assertEquals(2L, t.stickDownTime)
        // Hovering in the hysteresis band does not release or re-press.
        assertContentEquals(intArrayOf(none, none), t.stepStick(0.4f, 3L))
        assertContentEquals(intArrayOf(none, none), t.stepStick(0.9f, 4L))
        assertContentEquals(intArrayOf(right, none), t.stepStick(0.3f, 5L))
        assertContentEquals(intArrayOf(none, left), t.stepStick(-0.7f, 6L))
        assertContentEquals(intArrayOf(none, none), t.stepStick(-0.4f, 7L))
        assertContentEquals(intArrayOf(left, none), t.stepStick(-0.2f, 8L))
    }

    @Test
    fun stickSwingAcrossReleasesOldBeforePressingNew() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(layout(MotionEvent.AXIS_RX to -1f))
        assertContentEquals(intArrayOf(none, left), t.stepStick(-1f, 1L))
        assertContentEquals(intArrayOf(left, right), t.stepStick(1f, 2L))
        assertEquals(1, t.stickHeld)
        assertContentEquals(intArrayOf(right, left), t.stepStick(-1f, 3L))
        assertEquals(-1, t.stickHeld)
    }

    @Test
    fun stickStateIsPureAndSymmetric() {
        assertEquals(0, GamepadTriggerKeySynthesizer.stickState(0, 0.59f))
        assertEquals(1, GamepadTriggerKeySynthesizer.stickState(0, 0.6f))
        assertEquals(-1, GamepadTriggerKeySynthesizer.stickState(0, -0.6f))
        assertEquals(1, GamepadTriggerKeySynthesizer.stickState(1, 0.35f))
        assertEquals(0, GamepadTriggerKeySynthesizer.stickState(1, 0.34f))
        assertEquals(-1, GamepadTriggerKeySynthesizer.stickState(-1, -0.35f))
        assertEquals(0, GamepadTriggerKeySynthesizer.stickState(-1, -0.34f))
    }

    @Test
    fun deviceWithoutStickAxisIsNotBridged() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(layout(MotionEvent.AXIS_LTRIGGER to 0f))
        assertEquals(-1, t.stickAxis)
    }

    @Test
    fun physicalThenAnalogSuppressesAnalogAndForwardsPhysical() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        // Physical RT DOWN arrives first: forwarded (1 DOWN).
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertTrue(t.nativeKeyObserved[right])
        assertTrue(t.nativeKeyDown[right])
        // Analog RT crosses 0.5f and later falls below 0.25f: completely suppressed.
        assertContentEquals(intArrayOf(0, 0), t.step(floatArrayOf(0f, 0.8f), 10L))
        assertContentEquals(intArrayOf(0, 0), t.step(floatArrayOf(0f, 0.1f), 11L))
        // Physical RT UP arrives: forwarded (1 UP).
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
        assertFalse(t.nativeKeyDown[right])
        // Subsequent pull stays native-only.
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertContentEquals(intArrayOf(0, 0), t.step(floatArrayOf(0f, 1f), 12L))
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
    }

    @Test
    fun analogThenPhysicalFirstPullSwallowsDuplicateDownAndDeliversOnePair() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        // Order A: analog crosses 0.5f first (synthetic DOWN), then physical DOWN
        // (swallowed), then analog drops below 0.25f (silent), then physical UP (forwarded).
        assertContentEquals(intArrayOf(0, 1), t.step(floatArrayOf(0f, 0.6f), 1L))
        assertTrue(t.pressed[right])
        assertTrue(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertFalse(t.pressed[right])
        assertTrue(t.nativeKeyObserved[right])
        assertTrue(t.nativeKeyDown[right])
        assertContentEquals(intArrayOf(0, 0), t.step(floatArrayOf(0f, 0.1f), 2L))
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
        assertFalse(t.nativeKeyDown[right])
        // Subsequent pull: physical forwarded, analog stays suppressed.
        assertContentEquals(intArrayOf(0, 0), t.step(floatArrayOf(0f, 0.9f), 3L))
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
    }

    @Test
    fun analogThenPhysicalWithPhysicalUpBeforeAnalogDropDeliversOnePair() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        // Order B: analog DOWN -> physical DOWN (swallowed) -> physical UP (forwarded)
        // -> analog drops below release depth (silent).
        assertContentEquals(intArrayOf(0, 1), t.step(floatArrayOf(0f, 0.7f), 1L))
        assertTrue(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
        assertContentEquals(intArrayOf(0, 0), t.step(floatArrayOf(0f, 0.0f), 2L))
        assertFalse(t.pressed[right])
        assertFalse(t.nativeKeyDown[right])
    }

    @Test
    fun leftAndRightDedupAreIndependent() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        // Physical RT marks only RIGHT as native.
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertFalse(t.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
        // LT continues pure analog synthesis normally while RT stays suppressed.
        assertContentEquals(intArrayOf(1, 0), t.step(floatArrayOf(0.8f, 0.9f), 10L))
        assertContentEquals(intArrayOf(-1, 0), t.step(floatArrayOf(0.1f, 0.0f), 11L))
        assertFalse(t.nativeKeyObserved[left])
        assertTrue(t.nativeKeyObserved[right])
    }

    @Test
    fun pureAnalogLtSurvivesFlutterAsyncRedispatchAcrossRepeatedPulls() {
        val tracker = GamepadTriggerKeySynthesizer.SynthesizedKeyTracker()
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        for (pull in 1..4) {
            val downTime = pull * 100L
            val upTime = downTime + 40L
            // Analog LT DOWN emitted and recorded in tracker before Flutter dispatch.
            assertContentEquals(intArrayOf(1, 0), t.step(floatArrayOf(0.8f, 0f), downTime))
            val downToken = Any()
            tracker.record(
                downToken,
                7,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_DOWN,
                downTime,
                downTime,
                GamepadTriggerKeySynthesizer.SCAN_CODE_BTN_TL2,
                0x401,
            )
            // Flutter asynchronously redispatches unhandled DOWN (e.g. exact token).
            val downIsRedispatch = tracker.consumeIfTracked(
                downToken,
                7,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_DOWN,
                downTime,
                downTime,
                GamepadTriggerKeySynthesizer.SCAN_CODE_BTN_TL2,
                0x401,
            )
            assertTrue(downIsRedispatch, "pull $pull: synthesized DOWN redispatch must be recognized")
            // Because it was recognized as redispatch, onPhysicalTriggerKey is NOT called.
            assertFalse(t.nativeKeyObserved[left])

            // Analog LT UP emitted and recorded.
            assertContentEquals(intArrayOf(-1, 0), t.step(floatArrayOf(0.1f, 0f), upTime))
            val upToken = Any()
            tracker.record(
                upToken,
                7,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_UP,
                downTime,
                upTime,
                GamepadTriggerKeySynthesizer.SCAN_CODE_BTN_TL2,
                0x401,
            )
            // Simulate OEM-cloned object on Flutter async redispatch (different token, identical 7 fields).
            val clonedUpToken = Any()
            val upIsRedispatch = tracker.consumeIfTracked(
                clonedUpToken,
                7,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_UP,
                downTime,
                upTime,
                GamepadTriggerKeySynthesizer.SCAN_CODE_BTN_TL2,
                0x401,
            )
            assertTrue(upIsRedispatch, "pull $pull: cloned synthesized UP redispatch must be recognized")
            assertFalse(t.nativeKeyObserved[left])
        }
    }

    @Test
    fun mixedLtAnalogAndRtPhysicalWithAsyncRedispatchDeliverOneToOneInBothOrders() {
        // Order 1: RT physical DOWN before analog; LT pure analog with async UP redispatch.
        val tracker1 = GamepadTriggerKeySynthesizer.SynthesizedKeyTracker()
        val t1 = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        assertFalse(t1.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        assertContentEquals(intArrayOf(1, 0), t1.step(floatArrayOf(0.9f, 0.9f), 10L))
        val ltDown = Any()
        tracker1.record(ltDown, 9, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.ACTION_DOWN, 10L, 10L, 0x138, 0x401)
        assertTrue(tracker1.consumeIfTracked(ltDown, 9, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.ACTION_DOWN, 10L, 10L, 0x138, 0x401))
        assertFalse(t1.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
        assertContentEquals(intArrayOf(-1, 0), t1.step(floatArrayOf(0.0f, 0.0f), 20L))
        val ltUp = Any()
        tracker1.record(ltUp, 9, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.ACTION_UP, 10L, 20L, 0x138, 0x401)
        assertTrue(tracker1.consumeIfTracked(ltUp, 9, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.ACTION_UP, 10L, 20L, 0x138, 0x401))
        assertFalse(t1.nativeKeyObserved[left])
        assertTrue(t1.nativeKeyObserved[right])
        // Second pull still works 1-to-1 on both sides.
        assertContentEquals(intArrayOf(1, 0), t1.step(floatArrayOf(0.8f, 0.8f), 30L))
        assertFalse(t1.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))

        // Order 2: RT analog before physical DOWN; duplicate physical DOWN swallowed; async UP ignored.
        val tracker2 = GamepadTriggerKeySynthesizer.SynthesizedKeyTracker()
        val t2 = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        assertContentEquals(intArrayOf(1, 1), t2.step(floatArrayOf(0.8f, 0.8f), 100L))
        val rtSynDown = Any()
        tracker2.record(rtSynDown, 9, KeyEvent.KEYCODE_BUTTON_R2, KeyEvent.ACTION_DOWN, 100L, 100L, 0x139, 0x401)
        // Genuine physical RT DOWN does NOT match tracker and IS swallowed because analog already fired.
        assertFalse(tracker2.consumeIfTracked(Any(), 9, KeyEvent.KEYCODE_BUTTON_R2, KeyEvent.ACTION_DOWN, 100L, 101L, 0x139, 0x401))
        assertTrue(t2.onPhysicalTriggerKey(right, KeyEvent.ACTION_DOWN, 0))
        // Redispatched synthesized RT DOWN matches tracker and does NOT poison anything.
        assertTrue(tracker2.consumeIfTracked(rtSynDown, 9, KeyEvent.KEYCODE_BUTTON_R2, KeyEvent.ACTION_DOWN, 100L, 100L, 0x139, 0x401))
        assertFalse(t2.nativeKeyObserved[left])
        assertTrue(t2.nativeKeyObserved[right])
        // Physical RT UP forwarded; LT analog UP emitted.
        assertFalse(t2.onPhysicalTriggerKey(right, KeyEvent.ACTION_UP, 0))
        assertContentEquals(intArrayOf(-1, 0), t2.step(floatArrayOf(0.0f, 0.0f), 140L))
    }

    @Test
    fun orphanPhysicalUpDoesNotDisableAnalogSynthesis() {
        val t = GamepadTriggerKeySynthesizer.DeviceTriggers(
            layout(MotionEvent.AXIS_LTRIGGER to 0f, MotionEvent.AXIS_RTRIGGER to 0f),
        )
        assertFalse(t.onPhysicalTriggerKey(left, KeyEvent.ACTION_UP, 0))
        assertFalse(t.nativeKeyObserved[left])
        assertContentEquals(intArrayOf(1, 0), t.step(floatArrayOf(0.9f, 0f), 10L))
        assertContentEquals(intArrayOf(-1, 0), t.step(floatArrayOf(0.0f, 0f), 20L))
    }

    @Test
    fun synthesizedKeyTrackerIsBoundedAndClearsOnPause() {
        val tracker = GamepadTriggerKeySynthesizer.SynthesizedKeyTracker()
        val first = Any()
        tracker.record(first, 1, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.ACTION_DOWN, 0L, 0L, 0x138, 0x401)
        for (i in 1..GamepadTriggerKeySynthesizer.SynthesizedKeyTracker.MAX_ENTRIES) {
            tracker.record(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_DOWN,
                i.toLong(),
                i.toLong(),
                0x138,
                0x401,
            )
        }
        assertEquals(GamepadTriggerKeySynthesizer.SynthesizedKeyTracker.MAX_ENTRIES, tracker.size())
        // Oldest entry was evicted when capacity was exceeded.
        assertFalse(tracker.consumeIfTracked(first, 1, KeyEvent.KEYCODE_BUTTON_L2, KeyEvent.ACTION_DOWN, 0L, 0L, 0x138, 0x401))
        tracker.clear()
        assertEquals(0, tracker.size())
    }

    @Test
    fun rightStickSynthesisToggleAndDeviceRelease() {
        val emitted = mutableListOf<KeyEvent>()
        val synth = GamepadTriggerKeySynthesizer { emitted.add(it) }
        assertTrue(synth.isRightStickSynthesisEnabled)
        synth.setRightStickSynthesisEnabled(false, 50L)
        assertFalse(synth.isRightStickSynthesisEnabled)
        // Releasing an unknown device is a safe no-op.
        synth.releaseDevice(99, 60L)
        assertTrue(emitted.isEmpty())
        synth.setRightStickSynthesisEnabled(true, 70L)
        assertTrue(synth.isRightStickSynthesisEnabled)
    }
}
