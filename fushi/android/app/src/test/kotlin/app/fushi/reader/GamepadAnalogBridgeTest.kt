package app.fushi.reader

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class GamepadAnalogBridgeTest {

    private data class DpadEvent(
        val action: Int,
        val keyCode: Int,
        val deviceId: Int,
        val repeatCount: Int,
        val downTime: Long,
        val eventTime: Long,
        val source: Int,
    )

    private data class TouchEventRecord(
        val touchAction: Int,
        val windowX: Float,
        val windowY: Float,
        val downTime: Long,
        val eventTime: Long,
    )

    private class FakeScheduler : GamepadAnalogBridge.Scheduler {
        val pending = mutableListOf<Pair<Runnable, Long>>()

        override fun postDelayed(task: Runnable, delayMs: Long) {
            pending.add(task to delayMs)
        }

        override fun cancel(task: Runnable) {
            pending.removeAll { it.first === task }
        }

        fun runNext(): Boolean {
            if (pending.isEmpty()) return false
            val (task, _) = pending.removeAt(0)
            task.run()
            return true
        }
    }

    private class FakeFramePacer : GamepadAnalogBridge.FramePacer {
        val pending = mutableListOf<Runnable>()

        override fun postFrame(task: Runnable) {
            if (pending.none { it === task }) {
                pending.add(task)
            }
        }

        override fun cancel(task: Runnable) {
            pending.removeAll { it === task }
        }

        fun flush() {
            val copy = pending.toList()
            pending.clear()
            copy.forEach { it.run() }
        }
    }

    private class Harness(val useAsyncPacer: Boolean = false) {
        var now = 100L
        val analogSamples = mutableListOf<FloatArray>()
        var toggleCount = 0
        val primaryButtonEvents = mutableListOf<Boolean>()
        var realTouchCount = 0
        var physicalDpadCount = 0
        var resetCount = 0
        val dpadEvents = mutableListOf<DpadEvent>()
        val touchEvents = mutableListOf<TouchEventRecord>()
        val scheduler = FakeScheduler()
        val framePacer = FakeFramePacer()

        val callbacks = object : GamepadAnalogBridge.BridgeCallbacks {
            override fun onAnalogState(lx: Float, ly: Float, rx: Float, ry: Float) {
                analogSamples.add(floatArrayOf(lx, ly, rx, ry))
            }

            override fun onToggleCursorShortcut() {
                toggleCount++
            }

            override fun onCursorPrimaryButton(down: Boolean) {
                primaryButtonEvents.add(down)
            }

            override fun onRealTouchDetected() {
                realTouchCount++
            }

            override fun onPhysicalDpadUsed() {
                physicalDpadCount++
            }

            override fun onAnalogReset() {
                resetCount++
            }

            override fun dispatchSynthesizedDpad(
                action: Int,
                keyCode: Int,
                deviceId: Int,
                repeatCount: Int,
                downTime: Long,
                eventTime: Long,
                source: Int,
            ) {
                dpadEvents.add(
                    DpadEvent(action, keyCode, deviceId, repeatCount, downTime, eventTime, source),
                )
            }

            override fun injectSyntheticTouch(
                touchAction: Int,
                windowX: Float,
                windowY: Float,
                downTime: Long,
                eventTime: Long,
            ) {
                touchEvents.add(TouchEventRecord(touchAction, windowX, windowY, downTime, eventTime))
            }
        }

        val core = if (useAsyncPacer) {
            GamepadAnalogBridge.BridgeCore(
                callbacks,
                scheduler,
                GamepadAnalogBridge.Clock { now },
                framePacer,
                400L,
                50L,
            )
        } else {
            GamepadAnalogBridge.BridgeCore(
                callbacks,
                scheduler,
                GamepadAnalogBridge.Clock { now },
                400L,
                50L,
            )
        }
    }

    private fun ranges(vararg axes: Pair<Int, Float>): GamepadAnalogBridge.AxisRanges {
        val map = axes.toMap()
        return object : GamepadAnalogBridge.AxisRanges {
            override fun hasAxis(axis: Int): Boolean = map.containsKey(axis)
            override fun minOf(axis: Int): Float = map.getValue(axis)
        }
    }

    @Test
    fun resolvesRightStickCenteredZAndFallsBackToRxRy() {
        val xbox = ranges(
            MotionEvent.AXIS_X to -1f,
            MotionEvent.AXIS_Y to -1f,
            MotionEvent.AXIS_Z to -1f,
            MotionEvent.AXIS_RZ to -1f,
        )
        val xboxAxes = GamepadAnalogBridge.resolveStickAxes(xbox)
        assertEquals(MotionEvent.AXIS_X, xboxAxes.leftX)
        assertEquals(MotionEvent.AXIS_Y, xboxAxes.leftY)
        assertEquals(MotionEvent.AXIS_Z, xboxAxes.rightX)
        assertEquals(MotionEvent.AXIS_RZ, xboxAxes.rightY)

        // Unipolar Z/RZ (0..1) are triggers, not the right stick; fall back to RX/RY.
        val wired = ranges(
            MotionEvent.AXIS_X to -1f,
            MotionEvent.AXIS_Y to -1f,
            MotionEvent.AXIS_Z to 0f,
            MotionEvent.AXIS_RZ to 0f,
            MotionEvent.AXIS_RX to -1f,
            MotionEvent.AXIS_RY to -1f,
        )
        val wiredAxes = GamepadAnalogBridge.resolveStickAxes(wired)
        assertEquals(MotionEvent.AXIS_RX, wiredAxes.rightX)
        assertEquals(MotionEvent.AXIS_RY, wiredAxes.rightY)

        // Unipolar Z/RZ without RX/RY yields -1 (no stick axes).
        val noRight = ranges(
            MotionEvent.AXIS_X to -1f,
            MotionEvent.AXIS_Y to -1f,
            MotionEvent.AXIS_Z to 0f,
            MotionEvent.AXIS_RZ to 0f,
        )
        val noRightAxes = GamepadAnalogBridge.resolveStickAxes(noRight)
        assertEquals(-1, noRightAxes.rightX)
        assertEquals(-1, noRightAxes.rightY)
    }

    @Test
    fun logicalToWindowPxAppliesViewOffsetAndDpr() {
        val px = GamepadAnalogBridge.logicalToWindowPx(100f, 50f, 3.0f, 120, 40)
        assertEquals(420f, px[0])
        assertEquals(190f, px[1])
    }

    @Test
    fun disabledBridgeDoesNotConsumeJoystickOrKeys() {
        val h = Harness()
        h.core.syncConfig(
            false,
            intArrayOf(KeyEvent.KEYCODE_BUTTON_THUMBR),
            false,
            false,
            false,
            false,
            10L,
        )
        assertFalse(h.core.onJoystickMotion(7, 0.8f, 0.2f, 0f, 0f, 1f, 0f, 11L))
        assertTrue(h.analogSamples.isEmpty())
        assertTrue(h.dpadEvents.isEmpty())
        assertFalse(
            h.core.handleKeyEvent(
                Any(),
                7,
                KeyEvent.KEYCODE_BUTTON_THUMBR,
                KeyEvent.ACTION_DOWN,
                0,
                12L,
                12L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertEquals(0, h.toggleCount)
    }

    @Test
    fun hatDpadSynthesizesWithHysteresisRepeatAndAsyncRedispatchImmunity() {
        val h = Harness()
        h.core.syncConfig(true, intArrayOf(), false, false, false, false, 10L)

        // Push hat right -> DOWN + scheduled repeat.
        assertTrue(h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, 1f, 0f, 100L))
        assertEquals(1, h.dpadEvents.size)
        val down = h.dpadEvents[0]
        assertEquals(KeyEvent.ACTION_DOWN, down.action)
        assertEquals(KeyEvent.KEYCODE_DPAD_RIGHT, down.keyCode)
        assertEquals(0, down.repeatCount)

        // Track dispatched synthesized DOWN and replay it asynchronously from Flutter.
        val downToken = Any()
        h.core.hatDpad.recordDispatchedSynthesizedDpad(
            downToken,
            down.deviceId,
            down.keyCode,
            down.action,
            down.downTime,
            down.eventTime,
            0,
            down.source,
        )
        // Must NOT be treated as a real physical DPAD key or disable hat synthesis.
        assertFalse(
            h.core.handleKeyEvent(
                downToken,
                down.deviceId,
                down.keyCode,
                down.action,
                0,
                down.downTime,
                down.eventTime,
                0,
                down.source,
                false,
            ),
        )

        // Repeat fires after delay.
        h.now = 500L
        assertTrue(h.scheduler.runNext())
        assertEquals(2, h.dpadEvents.size)
        assertEquals(1, h.dpadEvents[1].repeatCount)

        // Dip inside hysteresis band (0.4 >= 0.35): stays held.
        h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, 0.4f, 0f, 520L)
        assertEquals(2, h.dpadEvents.size)

        // Return below release threshold: emits UP and cancels repeat.
        h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, 0.1f, 0f, 540L)
        assertEquals(3, h.dpadEvents.size)
        assertEquals(KeyEvent.ACTION_UP, h.dpadEvents[2].action)
        assertTrue(h.scheduler.pending.isEmpty())

        // Orphan physical ACTION_UP must NOT permanently disable hat synthesis.
        assertFalse(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_DPAD_RIGHT,
                KeyEvent.ACTION_UP,
                0,
                600L,
                600L,
                0,
                InputDevice.SOURCE_DPAD,
                false,
            ),
        )
        h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, -1f, 0f, 650L)
        assertEquals(4, h.dpadEvents.size)
        assertEquals(KeyEvent.KEYCODE_DPAD_LEFT, h.dpadEvents[3].keyCode)

        // Real physical ACTION_DOWN on same direction swallows duplicate and transfers ownership.
        assertTrue(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_DPAD_LEFT,
                KeyEvent.ACTION_DOWN,
                0,
                660L,
                660L,
                0,
                InputDevice.SOURCE_DPAD,
                false,
            ),
        )
        // Further hat motion stays silent now that real physical DPAD was observed.
        h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, 0f, 0f, 700L)
        h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, 1f, 0f, 720L)
        assertEquals(4, h.dpadEvents.size)
    }

    @Test
    fun toggleShortcutInterceptionRespectsCaptureAndLookupGuards() {
        val h = Harness()
        val r3 = KeyEvent.KEYCODE_BUTTON_THUMBR
        val sel = KeyEvent.KEYCODE_BUTTON_SELECT
        h.core.syncConfig(true, intArrayOf(r3, sel), false, false, false, false, 10L)

        // Initial press fires once and consumes; repeat & UP consume without firing again.
        assertTrue(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_DOWN, 0, 20L, 20L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_DOWN, 1, 20L, 40L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_UP, 0, 20L, 60L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(1, h.toggleCount)

        // Capture active: let button pass through for recording.
        h.core.setShortcutCaptureActive(true)
        assertFalse(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_DOWN, 0, 70L, 70L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(1, h.toggleCount)
        h.core.setShortcutCaptureActive(false)

        // suspendSelectForLookup blocks ONLY Select, while R3 still toggles!
        h.core.setSuspendToggle(false, true)
        assertFalse(h.core.handleKeyEvent(Any(), 1, sel, KeyEvent.ACTION_DOWN, 0, 80L, 80L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_DOWN, 0, 90L, 90L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(2, h.toggleCount)

        // rawInputClaimed blocks everything.
        h.core.setSuspendToggle(true, false)
        assertFalse(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_DOWN, 0, 100L, 100L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(2, h.toggleCount)
    }

    @Test
    fun primaryButtonSupportsTapLongPressDragAndCancelsOnHideOrReset() {
        val h = Harness()
        val r3 = KeyEvent.KEYCODE_BUTTON_THUMBR
        h.core.syncConfig(true, intArrayOf(r3), false, false, false, true, 10L)

        // Initial ACTION_DOWN signals Dart first (so _syntheticPointerDepth increments BEFORE TOUCH_DOWN).
        assertTrue(h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 100L, 100L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(listOf(true), h.primaryButtonEvents)
        assertTrue(h.touchEvents.isEmpty())

        // Dart replies with exact cursor coordinates for TOUCH_DOWN.
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_DOWN, 200f, 300f, 105L)
        assertEquals(1, h.touchEvents.size)
        assertEquals(GamepadAnalogBridge.TOUCH_DOWN, h.touchEvents[0].touchAction)

        // Repeated ACTION_DOWN (repeatCount > 0) MUST be consumed & ignored so long-press >= 500ms works.
        assertTrue(h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 1, 100L, 500L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 2, 100L, 650L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(1, h.touchEvents.size)

        // Moving cursor while dragging injects TOUCH_MOVE preserving downTime.
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_MOVE, 260f, 310f, 700L)
        assertEquals(2, h.touchEvents.size)
        assertEquals(GamepadAnalogBridge.TOUCH_MOVE, h.touchEvents[1].touchAction)
        assertEquals(105L, h.touchEvents[1].downTime)

        // Release signals Dart, then Dart sends TOUCH_UP preserving downTime.
        assertTrue(h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_UP, 0, 100L, 800L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(listOf(true, false), h.primaryButtonEvents)
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_UP, 260f, 310f, 805L)
        assertEquals(3, h.touchEvents.size)
        assertEquals(GamepadAnalogBridge.TOUCH_UP, h.touchEvents[2].touchAction)
        assertEquals(105L, h.touchEvents[2].downTime)

        // Fast tap (< 15 ms): A DOWN+UP arrive before Dart dispatches TOUCH_DOWN+TOUCH_UP; both still execute cleanly.
        assertTrue(h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 820L, 820L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_UP, 0, 820L, 830L, 0, InputDevice.SOURCE_GAMEPAD, false))
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_DOWN, 10f, 20f, 835L)
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_UP, 10f, 20f, 836L)
        assertEquals(GamepadAnalogBridge.TOUCH_DOWN, h.touchEvents[3].touchAction)
        assertEquals(GamepadAnalogBridge.TOUCH_UP, h.touchEvents[4].touchAction)

        // Holding A when pressing Toggle Shortcut cancels synthetic touch cleanly.
        h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 900L, 900L, 0, InputDevice.SOURCE_GAMEPAD, false)
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_DOWN, 50f, 60f, 905L)
        assertTrue(h.core.isCursorButtonDown)
        assertTrue(h.core.handleKeyEvent(Any(), 1, r3, KeyEvent.ACTION_DOWN, 0, 950L, 950L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertFalse(h.core.isCursorButtonDown)
        assertEquals(GamepadAnalogBridge.TOUCH_CANCEL, h.touchEvents.last().touchAction)
        assertEquals(1, h.toggleCount)

        // Holding A when resetAll fires also cancels synthetic touch cleanly.
        h.core.handleKeyEvent(Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 1000L, 1000L, 0, InputDevice.SOURCE_GAMEPAD, false)
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_DOWN, 50f, 60f, 1005L)
        h.core.resetAll(1050L)
        assertFalse(h.core.isCursorButtonDown)
        assertEquals(GamepadAnalogBridge.TOUCH_CANCEL, h.touchEvents.last().touchAction)
        assertEquals(1, h.resetCount)
    }

    @Test
    fun joystickCoalescesPerVsyncFiltersSubEpsilonAndFlushesZeroImmediately() {
        val h = Harness(useAsyncPacer = true)
        h.core.syncConfig(true, intArrayOf(), false, false, false, true, 10L)

        // Sub-epsilon noise (< 0.003) emits nothing and schedules no frame.
        h.core.onJoystickMotion(1, 0.002f, -0.001f, 0f, 0f, 0f, 0f, 12L)
        assertTrue(h.framePacer.pending.isEmpty())
        assertTrue(h.analogSamples.isEmpty())

        // 5 rapid motions inside 1 VSync emit only 1 sample with the latest values.
        h.core.onJoystickMotion(1, 0.2f, 0f, 0f, 0f, 0f, 0f, 14L)
        h.core.onJoystickMotion(1, 0.3f, 0f, 0f, 0f, 0f, 0f, 15L)
        h.core.onJoystickMotion(1, 0.4f, 0.1f, 0f, 0f, 0f, 0f, 16L)
        h.core.onJoystickMotion(1, 0.5f, 0.2f, 0f, 0f, 0f, 0f, 17L)
        h.core.onJoystickMotion(1, 0.6f, 0.3f, 0f, 0f, 0f, 0f, 18L)
        assertEquals(1, h.framePacer.pending.size)
        assertTrue(h.analogSamples.isEmpty())

        h.framePacer.flush()
        assertEquals(1, h.analogSamples.size)
        assertEquals(0.6f, h.analogSamples[0][0], 0.0001f)
        assertEquals(0.3f, h.analogSamples[0][1], 0.0001f)

        // Tiny drift < 0.003 from last sent sample is suppressed.
        h.core.onJoystickMotion(1, 0.602f, 0.301f, 0f, 0f, 0f, 0f, 20L)
        assertTrue(h.framePacer.pending.isEmpty())

        // Change >= 0.003 schedules frame, then neutral [0,0,0,0] cancels it and fires immediately!
        h.core.onJoystickMotion(1, 0.8f, 0.3f, 0f, 0f, 0f, 0f, 22L)
        assertEquals(1, h.framePacer.pending.size)
        h.core.onJoystickMotion(1, 0f, 0f, 0f, 0f, 0f, 0f, 24L)
        assertTrue(h.framePacer.pending.isEmpty())
        assertEquals(2, h.analogSamples.size)
        assertTrue(h.analogSamples[1].all { it == 0f })
    }

    @Test
    fun realFingerTouchHidesCursorWhileSyntheticDeviceIsIgnored() {
        val h = Harness()
        h.core.syncConfig(true, intArrayOf(), false, false, false, true, 10L)

        // Synthetic touch sentinel & dispatching flag are ignored.
        h.core.onRealTouchDown(MotionEvent.TOOL_TYPE_FINGER, GamepadAnalogBridge.SYNTHETIC_DEVICE_ID, false, 20L)
        h.core.onRealTouchDown(MotionEvent.TOOL_TYPE_FINGER, 5, true, 21L)
        assertTrue(h.core.isCursorVisible)
        assertEquals(0, h.realTouchCount)

        // Real human finger hides cursor immediately.
        h.core.onRealTouchDown(MotionEvent.TOOL_TYPE_FINGER, 5, false, 22L)
        assertFalse(h.core.isCursorVisible)
        assertEquals(1, h.realTouchCount)
    }

    @Test
    fun deviceRemovalResetsAxesReleasesHatAndCancelsTouch() {
        val h = Harness()
        h.core.syncConfig(true, intArrayOf(), false, false, false, true, 10L)
        h.core.onJoystickMotion(42, 0.7f, 0.3f, 0f, 0f, 1f, 0f, 50L)
        h.core.handleKeyEvent(Any(), 42, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 60L, 60L, 0, InputDevice.SOURCE_GAMEPAD, false)
        h.core.dispatchSyntheticTouch(GamepadAnalogBridge.TOUCH_DOWN, 30f, 40f, 62L)
        assertTrue(h.core.isCursorButtonDown)

        h.core.onDeviceRemoved(42, 100L)
        assertFalse(h.core.isCursorButtonDown)
        assertEquals(GamepadAnalogBridge.TOUCH_CANCEL, h.touchEvents.last().touchAction)
        assertTrue(h.dpadEvents.any { it.action == KeyEvent.ACTION_UP && it.deviceId == 42 })
        assertEquals(1, h.resetCount)
    }

    // ---- Native isolated cursor overlay mode tests (Path C) ----

    private class FakeCursorOverlay : GamepadAnalogBridge.CursorOverlaySink {
        var visible = false
        var moving = false
        var pressed = false
        var lastX = 0f
        var lastY = 0f
        var lastDpr = 0f
        var showCount = 0
        var hideCount = 0
        var vpWidth = 400f
        var vpHeight = 800f
        var vpDpr = 3.0f
        var decorOffsetX = 0f
        var decorOffsetY = 0f

        override fun showAt(logicalX: Float, logicalY: Float, dpr: Float) {
            visible = true
            lastX = logicalX
            lastY = logicalY
            lastDpr = dpr
            showCount++
        }

        override fun updatePosition(
            logicalX: Float,
            logicalY: Float,
            dpr: Float,
            activelyMoving: Boolean,
        ) {
            lastX = logicalX
            lastY = logicalY
            lastDpr = dpr
            this.moving = activelyMoving
        }

        override fun setActivelyMoving(moving: Boolean) {
            this.moving = moving
        }

        override fun hide() {
            visible = false
            this.moving = false
            hideCount++
        }

        override fun setPressedVisual(pressed: Boolean) {
            this.pressed = pressed
        }

        override fun getViewportMetrics(fallbackDpr: Float): FloatArray =
            floatArrayOf(vpWidth, vpHeight, vpDpr)

        override fun resolveDecorTouchCoords(
            logicalX: Float,
            logicalY: Float,
            dpr: Float,
            refreshGeometry: Boolean,
        ): FloatArray = floatArrayOf(logicalX * vpDpr + decorOffsetX, logicalY * vpDpr + decorOffsetY)
    }

    private class FakeCursorFramePacer : GamepadAnalogBridge.CursorFramePacer {
        private var pending: GamepadAnalogBridge.CursorFrameCallback? = null
        val isScheduled: Boolean get() = pending != null

        override fun postFrame(callback: GamepadAnalogBridge.CursorFrameCallback) {
            pending = callback
        }

        override fun cancel(callback: GamepadAnalogBridge.CursorFrameCallback) {
            if (pending === callback) pending = null
        }

        fun fire(frameTimeNanos: Long) {
            val cb = pending ?: return
            pending = null
            cb.onFrame(frameTimeNanos)
        }
    }

    private class NativeHarness {
        var now = 1000L
        val events = mutableListOf<String>()
        val analogWithCursor = mutableListOf<FloatArray>()
        val cursorStates = mutableListOf<Triple<Boolean, Float, Float>>()
        val hoverMoves = mutableListOf<Pair<Float, Float>>()
        val dpadPositions = mutableListOf<Pair<Float, Float>>()
        val realTouchPositions = mutableListOf<Pair<Float, Float>>()
        val touchEvents = mutableListOf<TouchEventRecord>()
        var resetCount = 0
        val scheduler = FakeScheduler()
        val framePacer = FakeFramePacer()
        val cursorFramePacer = FakeCursorFramePacer()
        val overlay = FakeCursorOverlay()

        val callbacks = object : GamepadAnalogBridge.BridgeCallbacks {
            override fun onAnalogState(lx: Float, ly: Float, rx: Float, ry: Float) {
                analogWithCursor.add(floatArrayOf(lx, ly, rx, ry, -1f, -1f))
            }

            override fun onAnalogStateWithCursor(
                lx: Float,
                ly: Float,
                rx: Float,
                ry: Float,
                cursorX: Float,
                cursorY: Float,
            ) {
                analogWithCursor.add(floatArrayOf(lx, ly, rx, ry, cursorX, cursorY))
            }

            override fun onToggleCursorShortcut() {
                events.add("toggle")
            }

            override fun onCursorStateChanged(visible: Boolean, cursorX: Float, cursorY: Float) {
                cursorStates.add(Triple(visible, cursorX, cursorY))
                events.add("state:$visible")
            }

            override fun onCursorHoverMove(cursorX: Float, cursorY: Float) {
                hoverMoves.add(cursorX to cursorY)
            }

            override fun onCursorPrimaryButton(down: Boolean) {
                events.add("btn:$down")
            }

            override fun onCursorPrimaryButtonWithPos(down: Boolean, cursorX: Float, cursorY: Float) {
                events.add("btn:$down")
            }

            override fun onRealTouchDetected() {
                events.add("realTouch")
            }

            override fun onRealTouchDetectedWithPos(cursorX: Float, cursorY: Float) {
                realTouchPositions.add(cursorX to cursorY)
                events.add("realTouch")
            }

            override fun onPhysicalDpadUsed() {
                events.add("dpad")
            }

            override fun onPhysicalDpadUsedWithPos(cursorX: Float, cursorY: Float) {
                dpadPositions.add(cursorX to cursorY)
                events.add("dpad")
            }

            override fun onAnalogReset() {
                resetCount++
                events.add("reset")
            }

            override fun dispatchSynthesizedDpad(
                action: Int,
                keyCode: Int,
                deviceId: Int,
                repeatCount: Int,
                downTime: Long,
                eventTime: Long,
                source: Int,
            ) {}

            override fun injectSyntheticTouch(
                touchAction: Int,
                windowX: Float,
                windowY: Float,
                downTime: Long,
                eventTime: Long,
            ) {
                touchEvents.add(TouchEventRecord(touchAction, windowX, windowY, downTime, eventTime))
                events.add("touch:$touchAction")
            }
        }

        val core = GamepadAnalogBridge.BridgeCore(
            callbacks,
            scheduler,
            GamepadAnalogBridge.Clock { now },
            framePacer,
            cursorFramePacer,
            overlay,
            true,
            400L,
            50L,
        )

        fun configure(
            enabled: Boolean = true,
            autoWake: Boolean = true,
            shortcutAutoHide: Boolean = false,
            cursorStickRight: Boolean = true,
            speed: Float = 900f,
            deadzone: Float = 0.24f,
            autoHideSeconds: Int = 3,
            hoverLookup: Boolean = false,
        ) {
            core.syncConfig(
                enabled,
                intArrayOf(KeyEvent.KEYCODE_BUTTON_THUMBR),
                false,
                false,
                false,
                false,
                autoWake,
                shortcutAutoHide,
                cursorStickRight,
                speed,
                deadzone,
                autoHideSeconds,
                hoverLookup,
                now,
            )
        }
    }

    @Test
    fun nativeFreeCursorMovementEmitsZeroAnalogIpcAndDrivesOverlayAt120Hz() {
        val h = NativeHarness()
        h.configure(autoWake = true, hoverLookup = false)

        // Move right stick freely across multiple frames with scroll stick neutral.
        assertTrue(h.core.onJoystickMotion(7, 0f, 0f, 0.9f, 0f, 0f, 0f, 1000L))
        assertTrue(h.core.isCursorVisible)
        assertTrue(h.overlay.visible)
        assertEquals(1, h.cursorStates.size)
        assertEquals(200f, h.core.cursorLogicalX, 0.5f)
        assertEquals(400f, h.core.cursorLogicalY, 0.5f)

        val stepNs = 8_333_333L
        h.cursorFramePacer.fire(1_000_000_000L)
        h.cursorFramePacer.fire(1_000_000_000L + stepNs)
        h.cursorFramePacer.fire(1_000_000_000L + stepNs * 2)

        assertTrue(h.core.cursorLogicalX > 200f)
        assertTrue(h.overlay.moving)
        assertTrue(h.analogWithCursor.isEmpty(), "free movement with scroll neutral must emit 0 IPC")
        assertTrue(h.hoverMoves.isEmpty())

        // Releasing stick stops loop, clears LTPO HIGH vote, and starts auto-hide timer.
        h.core.onJoystickMotion(7, 0f, 0f, 0f, 0f, 0f, 0f, 1050L)
        assertFalse(h.cursorFramePacer.isScheduled)
        assertFalse(h.overlay.moving)
        assertTrue(h.core.isAutoHideScheduled)

        // Auto-hide timer hides overlay and notifies Dart.
        assertTrue(h.scheduler.runNext())
        assertFalse(h.core.isCursorVisible)
        assertFalse(h.overlay.visible)
        assertEquals(false, h.cursorStates.last().first)
    }

    @Test
    fun nativeScrollStickPiggybacksCursorPositionAndZeroesCursorSlots() {
        val h = NativeHarness()
        h.configure(cursorStickRight = true)
        h.core.toggleCursor(1000L)
        assertTrue(h.core.isCursorVisible)

        // Move cursor slightly first, then tilt scroll stick (left).
        h.core.onJoystickMotion(7, 0f, 0.8f, 0.7f, 0f, 0f, 0f, 1010L)
        h.cursorFramePacer.fire(1_000_000_000L)
        h.framePacer.flush()

        assertEquals(1, h.analogWithCursor.size)
        val payload = h.analogWithCursor[0]
        assertEquals(0.8f, payload[1], 0.001f)
        assertEquals(0f, payload[2], 0.001f) // cursor slot zeroed!
        assertEquals(0f, payload[3], 0.001f)
        assertEquals(h.core.cursorLogicalX, payload[4], 0.01f)
        assertEquals(h.core.cursorLogicalY, payload[5], 0.01f)

        // Releasing scroll stick flushes neutral immediately (0 ms stop).
        h.core.onJoystickMotion(7, 0f, 0f, 0f, 0f, 0f, 0f, 1020L)
        assertEquals(2, h.analogWithCursor.size)
        assertEquals(0f, h.analogWithCursor[1][1], 0.001f)
    }

    @Test
    fun nativePrimaryButtonRespectsFifoOrderLongPressDragAndDpadHandoffCoords() {
        val h = NativeHarness()
        h.configure(hoverLookup = true)
        h.core.toggleCursor(1000L)
        h.events.clear()

        // A down -> btn:true MUST precede touch:DOWN (FIFO synthetic pointer guard).
        assertTrue(h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 1010L, 1010L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(listOf("btn:true", "touch:0"), h.events)
        assertTrue(h.overlay.pressed)
        assertFalse(h.core.isAutoHideScheduled)

        // Long-press repeatCount > 0 is ignored and keeps cursor alive.
        assertTrue(h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 2, 1010L, 1500L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.isCursorVisible)

        // Dragging moves synthetic touch directly without Dart round-trip.
        h.core.onJoystickMotion(7, 0f, 0f, 1f, 0f, 0f, 0f, 1510L)
        h.cursorFramePacer.fire(1_500_000_000L)
        assertEquals(GamepadAnalogBridge.TOUCH_MOVE, h.touchEvents.last().touchAction)

        // A up -> touch:UP MUST precede btn:false.
        h.events.clear()
        assertTrue(h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_UP, 0, 1010L, 1600L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertEquals(listOf("touch:2", "btn:false"), h.events)
        assertFalse(h.overlay.pressed)

        // Physical D-pad hides cursor passing exact (x, y) and does NOT consume the press.
        val expectedX = h.core.cursorLogicalX
        val expectedY = h.core.cursorLogicalY
        assertFalse(h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.ACTION_DOWN, 0, 1700L, 1700L, 0, InputDevice.SOURCE_DPAD, false))
        assertFalse(h.core.isCursorVisible)
        assertEquals(expectedX, h.dpadPositions.last().first, 0.01f)
        assertEquals(expectedY, h.dpadPositions.last().second, 0.01f)
    }

    @Test
    fun nativeShortcutToggleAndLifecycleResetAndHideWorkSafely() {
        val h = NativeHarness()
        h.configure(autoWake = false, shortcutAutoHide = false)

        // In shortcutToggle mode, stick bump does NOT wake cursor.
        h.core.onJoystickMotion(7, 0f, 0f, 1f, 0f, 0f, 0f, 1000L)
        assertFalse(h.core.isCursorVisible)

        // R3 toggles ON with no auto-hide timer when shortcutAutoHide == false.
        assertTrue(h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_BUTTON_THUMBR, KeyEvent.ACTION_DOWN, 0, 1010L, 1010L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.isCursorVisible)
        assertFalse(h.core.isAutoHideScheduled)

        // Hold A, then enter PiP -> cancels synthetic touch, hides cursor, resets axes, blocks wake.
        h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0, 1020L, 1020L, 0, InputDevice.SOURCE_GAMEPAD, false)
        h.core.setInPictureInPicture(true, 1030L)
        assertFalse(h.core.isCursorVisible)
        assertFalse(h.core.isCursorButtonDown)
        assertEquals(GamepadAnalogBridge.TOUCH_CANCEL, h.touchEvents.last().touchAction)
        h.core.toggleCursor(1040L)
        assertFalse(h.core.isCursorVisible)
        h.core.setInPictureInPicture(false, 1050L)

        // Device removal resets & hides even if only buttons were pressed.
        assertTrue(h.core.handleKeyEvent(Any(), 7, KeyEvent.KEYCODE_BUTTON_THUMBR, KeyEvent.ACTION_DOWN, 0, 1060L, 1060L, 0, InputDevice.SOURCE_GAMEPAD, false))
        assertTrue(h.core.isCursorVisible)
        h.core.onDeviceRemoved(7, 1070L)
        assertFalse(h.core.isCursorVisible)
        assertTrue(h.resetCount >= 2)
    }

    @Test
    fun overlayLifecycleGuardsTokenPiPAndIdempotentDestroy() {
        var canAttach = false
        var addCalls = 0
        var removeCalls = 0
        var visibleCalls = mutableListOf<Boolean>()
        var movingCalls = mutableListOf<Boolean>()
        var refreshCalls = 0

        val backend = object : GamepadCursorOverlayWindow.WindowBackend {
            override fun canAttach(): Boolean = canAttach
            override fun addWindow(): Boolean {
                addCalls++
                return true
            }
            override fun removeWindowImmediate() {
                removeCalls++
            }
            override fun setWindowVisible(visible: Boolean) {
                visibleCalls.add(visible)
            }
            override fun setActivelyMoving(moving: Boolean) {
                movingCalls.add(moving)
            }
            override fun updateRefreshRateIfAttached() {
                refreshCalls++
            }
        }
        val lc = GamepadCursorOverlayWindow.LifecycleCore(backend)

        // Cannot attach before onAttachedToWindow -> queued as pendingShow.
        lc.show()
        assertEquals(0, addCalls)
        assertTrue(lc.isPendingShow)

        // Token ready + attached -> attaches lazily and shows.
        canAttach = true
        lc.onActivityAttachedToWindow()
        assertEquals(1, addCalls)
        assertTrue(lc.isAttached)
        assertTrue(lc.isVisible)
        assertFalse(lc.isPendingShow)

        lc.setActivelyMoving(true)
        assertTrue(lc.isActivelyMoving)

        lc.onConfigurationChanged()
        assertEquals(1, refreshCalls)

        // Entering PiP hides and drops active movement vote.
        lc.onPictureInPictureModeChanged(true)
        assertFalse(lc.isVisible)
        assertFalse(lc.isActivelyMoving)

        // Destroy is idempotent and calls removeViewImmediate exactly once.
        lc.destroy()
        lc.destroy()
        lc.onActivityDetachedFromWindow()
        assertTrue(lc.isDestroyed)
        assertEquals(1, removeCalls)
    }

    @Test
    fun computeCoordsMaintainsZeroPixelDriftAcrossPortraitCutoutAndSplitScreen() {
        // Portrait edge-to-edge (all origins 0,0).
        val portrait = GamepadCursorOverlayWindow.computeCoords(
            100f, 200f, 3f, 0, 0, 0, 0, 0, 0, 72f,
        )
        assertEquals(228f, portrait.translationX, 0.001f)
        assertEquals(528f, portrait.translationY, 0.001f)
        assertEquals(300f, portrait.decorTouchX, 0.001f)
        assertEquals(600f, portrait.decorTouchY, 0.001f)

        // Landscape with left camera cutout (Flutter inset by 120 px, overlay at 0,0).
        val cutoutLeft = GamepadCursorOverlayWindow.computeCoords(
            100f, 200f, 3f, 120, 0, 0, 0, 0, 0, 72f,
        )
        assertEquals(420f, cutoutLeft.decorTouchX, 0.001f)
        assertEquals(348f, cutoutLeft.translationX, 0.001f)

        // One UI Split Screen bottom pane (window origin shifted to y = 1400 px).
        val split = GamepadCursorOverlayWindow.computeCoords(
            50f, 100f, 3f, 0, 1400, 0, 1400, 0, 1400, 72f,
        )
        assertEquals(78f, split.translationX, 0.001f)
        assertEquals(228f, split.translationY, 0.001f)
        assertEquals(150f, split.decorTouchX, 0.001f)
        assertEquals(300f, split.decorTouchY, 0.001f)
    }

    @Test
    fun computeViewportMetricsAlwaysPrefersLiveDisplayDensityOverFallbackDpr() {
        // Galaxy S25+ FHD+ 1080x2340 at density 3.0f must NEVER be masked by fallbackDpr = 1.0f.
        val s25 = GamepadCursorOverlayWindow.computeViewportMetrics(1080, 2340, 3.0f, 1.0f)
        assertEquals(360f, s25[0], 0.001f)
        assertEquals(780f, s25[1], 0.001f)
        assertEquals(3.0f, s25[2], 0.001f)

        // Falls back to fallbackDpr only when live displayDensity is invalid.
        val zeroDensity = GamepadCursorOverlayWindow.computeViewportMetrics(1080, 2340, 0f, 2.5f)
        assertEquals(432f, zeroDensity[0], 0.001f)
        assertEquals(936f, zeroDensity[1], 0.001f)
        assertEquals(2.5f, zeroDensity[2], 0.001f)

        val nanDensity = GamepadCursorOverlayWindow.computeViewportMetrics(1080, 2340, Float.NaN, 2.0f)
        assertEquals(540f, nanDensity[0], 0.001f)
        assertEquals(1170f, nanDensity[1], 0.001f)
        assertEquals(2.0f, nanDensity[2], 0.001f)

        // Falls back to 1.0f when both displayDensity and fallbackDpr are invalid.
        val bothInvalid = GamepadCursorOverlayWindow.computeViewportMetrics(1080, 2340, -1f, Float.NaN)
        assertEquals(1080f, bothInvalid[0], 0.001f)
        assertEquals(2340f, bothInvalid[1], 0.001f)
        assertEquals(1.0f, bothInvalid[2], 0.001f)
    }

    @Test
    fun firstToggleCentersInLogicalDpWithZeroPxClickDriftAndRestores900DpPerSecSpeed() {
        val h = NativeHarness()
        // Simulate Galaxy S25+ logical viewport derived via computeViewportMetrics(1080, 2340, 3.0f, 1.0f).
        val vp = GamepadCursorOverlayWindow.computeViewportMetrics(1080, 2340, 3.0f, 1.0f)
        h.overlay.vpWidth = vp[0] // 360 dp
        h.overlay.vpHeight = vp[1] // 780 dp
        h.overlay.vpDpr = vp[2] // 3.0f
        h.configure(speed = 900f)

        // First R3 toggle wakes cursor at exact logical center (180, 390) with dpr = 3.0f.
        h.core.toggleCursor(h.now)
        assertTrue(h.core.isCursorVisible)
        assertEquals(180f, h.core.cursorLogicalX, 0.001f)
        assertEquals(390f, h.core.cursorLogicalY, 0.001f)
        assertEquals(3.0f, h.overlay.lastDpr, 0.001f)

        // Pressing A immediately maps to exact physical screen center (540, 1170) with 0 px drift.
        h.core.handleKeyEvent(
            null, 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0,
            h.now, h.now, 0, InputDevice.SOURCE_GAMEPAD, false,
        )
        assertEquals(1, h.touchEvents.size)
        assertEquals(540f, h.touchEvents[0].windowX, 0.001f)
        assertEquals(1170f, h.touchEvents[0].windowY, 0.001f)
        h.core.handleKeyEvent(
            null, 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_UP, 0,
            h.now, h.now + 20, 0, InputDevice.SOURCE_GAMEPAD, false,
        )

        // Full-tilt right moves at 900 dp/s logical (= 2700 physical px/s at dpr = 3.0f).
        h.core.onJoystickMotion(1, 0f, 0f, 1f, 0f, 0f, 0f, h.now)
        var t = 1_000_000_000L
        h.cursorFramePacer.fire(t) // first frame primes timestamp
        val xAfterFirst = h.core.cursorLogicalX
        t += 10_000_000L // 10 ms steady-state frame
        h.cursorFramePacer.fire(t)
        val deltaDp = h.core.cursorLogicalX - xAfterFirst
        assertEquals(9.0f, deltaDp, 0.01f) // 900 dp/s * 0.01 s
        assertEquals(27.0f, deltaDp * h.overlay.vpDpr, 0.03f) // 2700 physical px/s * 0.01 s

        // Continue right for 0.25 s -> clamps cleanly at logical right edge (360 dp).
        repeat(6) {
            t += 40_000_000L
            h.cursorFramePacer.fire(t)
        }
        assertEquals(360f, h.core.cursorLogicalX, 0.001f)

        // Full-tilt left crosses full 360 dp (1080 px) in 0.40 s (within 1 physical px remainder) and clamps at 0 dp.
        h.core.onJoystickMotion(1, 0f, 0f, -1f, 0f, 0f, 0f, h.now + 300)
        repeat(10) {
            t += 40_000_000L
            h.cursorFramePacer.fire(t)
        }
        assertTrue(h.core.cursorLogicalX <= 1f / 3f + 0.001f)
        t += 40_000_000L
        h.cursorFramePacer.fire(t)
        assertEquals(0f, h.core.cursorLogicalX, 0.001f)
    }

    @Test
    fun dynamicClickKeyCodesRemapToXAndLtWhileFreeingA() {
        val h = Harness()
        // Remap click to X and LT (synthesized KEYCODE_BUTTON_L2).
        h.core.syncConfig(
            true,
            intArrayOf(KeyEvent.KEYCODE_BUTTON_THUMBR),
            intArrayOf(KeyEvent.KEYCODE_BUTTON_X, KeyEvent.KEYCODE_BUTTON_L2),
            false,
            false,
            false,
            true,
            true,
            false,
            true,
            900f,
            0.24f,
            3,
            false,
            100L,
        )
        // Pressing A must NOT be intercepted when cursor click was remapped.
        assertFalse(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_A,
                KeyEvent.ACTION_DOWN,
                0,
                110L,
                110L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertTrue(h.primaryButtonEvents.isEmpty())

        // Pressing X clicks; repeat is swallowed; releasing X ends click.
        assertTrue(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_X,
                KeyEvent.ACTION_DOWN,
                0,
                120L,
                120L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertTrue(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_X,
                KeyEvent.ACTION_DOWN,
                1,
                120L,
                150L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertEquals(listOf(true), h.primaryButtonEvents)
        assertTrue(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_X,
                KeyEvent.ACTION_UP,
                0,
                120L,
                180L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertEquals(listOf(true, false), h.primaryButtonEvents)

        // Synthesized LT (KEYCODE_BUTTON_L2) clicks cleanly too.
        assertTrue(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_DOWN,
                0,
                200L,
                200L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertTrue(
            h.core.handleKeyEvent(
                Any(),
                1,
                KeyEvent.KEYCODE_BUTTON_L2,
                KeyEvent.ACTION_UP,
                0,
                200L,
                240L,
                0,
                InputDevice.SOURCE_GAMEPAD,
                false,
            ),
        )
        assertEquals(listOf(true, false, true, false), h.primaryButtonEvents)
    }

    @Test
    fun clickInterceptionHonorsEmptyListCaptureRawInputAndCancelsHeldRemovedKey() {
        val h = Harness()
        // Empty clickKeyCodes disables click even for A.
        h.core.syncConfig(
            true,
            intArrayOf(),
            intArrayOf(),
            false,
            false,
            false,
            true,
            true,
            false,
            true,
            900f,
            0.24f,
            3,
            false,
            10L,
        )
        assertFalse(
            h.core.handleKeyEvent(
                Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0,
                20L, 20L, 0, InputDevice.SOURCE_GAMEPAD, false,
            ),
        )

        // Enable A click, block during rawInputClaimed and shortcutCaptureActive.
        h.core.syncConfig(
            true, intArrayOf(), intArrayOf(KeyEvent.KEYCODE_BUTTON_A),
            false, true, false, true, true, false, true, 900f, 0.24f, 3, false, 30L,
        )
        assertFalse(
            h.core.handleKeyEvent(
                Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0,
                40L, 40L, 0, InputDevice.SOURCE_GAMEPAD, false,
            ),
        )
        h.core.syncConfig(
            true, intArrayOf(), intArrayOf(KeyEvent.KEYCODE_BUTTON_A),
            true, false, false, true, true, false, true, 900f, 0.24f, 3, false, 50L,
        )
        assertFalse(
            h.core.handleKeyEvent(
                Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0,
                60L, 60L, 0, InputDevice.SOURCE_GAMEPAD, false,
            ),
        )

        // Hold A, then remove A from clickKeyCodes -> cancels active synthetic touch cleanly.
        h.core.syncConfig(
            true, intArrayOf(), intArrayOf(KeyEvent.KEYCODE_BUTTON_A),
            false, false, false, true, true, false, true, 900f, 0.24f, 3, false, 70L,
        )
        assertTrue(
            h.core.handleKeyEvent(
                Any(), 1, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.ACTION_DOWN, 0,
                80L, 80L, 0, InputDevice.SOURCE_GAMEPAD, false,
            ),
        )
        assertEquals(listOf(true), h.primaryButtonEvents)
        h.core.syncConfig(
            true, intArrayOf(), intArrayOf(KeyEvent.KEYCODE_BUTTON_X),
            false, false, false, true, true, false, true, 900f, 0.24f, 3, false, 90L,
        )
        assertEquals(listOf(true, false), h.primaryButtonEvents)
    }

    @Test
    fun shouldRouteGamepadKeyDirectlyToFlutterViewAvoidsWebViewBlur() {
        // External WebView + gamepad key -> direct dispatch (no requestFocus / blur).
        assertTrue(
            GamepadAnalogBridge.shouldRouteGamepadKeyDirectlyToFlutterView(
                KeyEvent.KEYCODE_BUTTON_A,
                InputDevice.SOURCE_GAMEPAD,
                true,
                true,
                false,
                true,
                false,
            ),
        )
        // WebView inside FlutterView -> normal dispatch already hits FlutterView first.
        assertFalse(
            GamepadAnalogBridge.shouldRouteGamepadKeyDirectlyToFlutterView(
                KeyEvent.KEYCODE_BUTTON_A,
                InputDevice.SOURCE_GAMEPAD,
                true,
                true,
                true,
                true,
                false,
            ),
        )
        // Keyboard typing in external WebView -> never hijacked.
        assertFalse(
            GamepadAnalogBridge.shouldRouteGamepadKeyDirectlyToFlutterView(
                KeyEvent.KEYCODE_A,
                InputDevice.SOURCE_KEYBOARD,
                true,
                true,
                false,
                true,
                false,
            ),
        )
        // Re-entry guard stops recursion.
        assertFalse(
            GamepadAnalogBridge.shouldRouteGamepadKeyDirectlyToFlutterView(
                KeyEvent.KEYCODE_BUTTON_A,
                InputDevice.SOURCE_GAMEPAD,
                true,
                true,
                false,
                true,
                true,
            ),
        )
    }

    @Test
    fun cursorStyleDefaultsAndPointer200PercentBounds() {
        val d = GamepadCursorStyle.DEFAULT
        assertEquals(GamepadCursorStyle.STYLE_RING_DOT, d.style)
        assertEquals(48.0f, d.sizeDp, 0.001f)
        assertEquals(1.0f, d.sizeScale, 0.001f)
        assertEquals(0xF5FFFFFF.toInt(), d.colorArgb)
        assertEquals(1.0f, d.opacity, 0.001f)
        assertEquals(1.0f, d.outlineScale, 0.001f)
        assertTrue(d.clickFeedback)

        val ptr = GamepadCursorStyle(
            GamepadCursorStyle.STYLE_POINTER,
            48.0f,
            2.0f,
            0xFF38BDF8.toInt(),
            0xFFE0F2FE.toInt(),
            0x4438BDF8,
            0xB3000000.toInt(),
            0xCC000000.toInt(),
            0xFFFFFFFF.toInt(),
            0.95f,
            1.45f,
            false,
        )
        assertEquals(GamepadCursorStyle.STYLE_POINTER, ptr.style)
        assertEquals(128.0f, ptr.sizeDp, 0.001f)
        assertEquals(2.0f, ptr.sizeScale, 0.001f)
        assertEquals(1.45f, ptr.outlineScale, 0.001f)
        assertFalse(ptr.clickFeedback)

        val clamped = GamepadCursorStyle(
            "unknown",
            999.0f,
            9.0f,
            0,
            0,
            0,
            0,
            0,
            0,
            0.05f,
            9.0f,
            true,
        )
        assertEquals(GamepadCursorStyle.STYLE_RING_DOT, clamped.style)
        assertEquals(128.0f, clamped.sizeDp, 0.001f)
        assertEquals(2.0f, clamped.sizeScale, 0.001f)
        assertEquals(0.35f, clamped.opacity, 0.001f)
        assertEquals(2.0f, clamped.outlineScale, 0.001f)
    }
}
