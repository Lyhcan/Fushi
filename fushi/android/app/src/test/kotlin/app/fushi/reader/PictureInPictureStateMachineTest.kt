package app.fushi.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PictureInPictureStateMachineTest {

    @Test
    fun `dismiss order A - onStop then pipChanged false emits dismissed true`() {
        val sm = PictureInPictureStateMachine()
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(true, false, false),
            sm.onPictureInPictureModeChanged(true),
        )
        assertNull(sm.onStop())
        assertEquals(PictureInPictureStateMachine.Mode.STOPPED_IN_PIP, sm.mode)
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, true, false),
            sm.onPictureInPictureModeChanged(false),
        )
        assertEquals(PictureInPictureStateMachine.Mode.IDLE, sm.mode)
    }

    @Test
    fun `dismiss order B - pipChanged false then onStop emits dismissed true`() {
        val sm = PictureInPictureStateMachine()
        sm.onPictureInPictureModeChanged(true)
        assertNull(sm.onPictureInPictureModeChanged(false))
        assertEquals(PictureInPictureStateMachine.Mode.PENDING_EXIT, sm.mode)
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, true, false),
            sm.onStop(),
        )
        assertEquals(PictureInPictureStateMachine.Mode.IDLE, sm.mode)
    }

    @Test
    fun `expand order A - pipChanged false then onResume emits dismissed false`() {
        val sm = PictureInPictureStateMachine()
        sm.onPictureInPictureModeChanged(true)
        assertNull(sm.onPictureInPictureModeChanged(false))
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, false, false),
            sm.onResume(),
        )
        assertEquals(PictureInPictureStateMachine.Mode.IDLE, sm.mode)
    }

    @Test
    fun `expand order B - onResume then pipChanged false emits dismissed false`() {
        val sm = PictureInPictureStateMachine()
        sm.onPictureInPictureModeChanged(true)
        assertNull(sm.onResume())
        assertEquals(PictureInPictureStateMachine.Mode.RESUMED_IN_PIP, sm.mode)
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, false, false),
            sm.onPictureInPictureModeChanged(false),
        )
        assertEquals(PictureInPictureStateMachine.Mode.IDLE, sm.mode)
    }

    @Test
    fun `screen off in PiP then unlock then expand is not treated as dismiss`() {
        val sm = PictureInPictureStateMachine()
        sm.onPictureInPictureModeChanged(true)
        assertNull(sm.onStop())
        sm.onStart()
        assertEquals(PictureInPictureStateMachine.Mode.IN_PIP, sm.mode)
        assertNull(sm.onPictureInPictureModeChanged(false))
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, false, false),
            sm.onResume(),
        )
        assertEquals(PictureInPictureStateMachine.Mode.IDLE, sm.mode)
    }

    @Test
    fun `backgroundAudio exit emits dismissed false and backgroundAudio true in both orders`() {
        val smA = PictureInPictureStateMachine()
        smA.isAutoEnterArmed = true
        smA.onPictureInPictureModeChanged(true)
        smA.markExitingToBackgroundAudio()
        assertFalse(smA.isAutoEnterArmed)
        assertNull(smA.onStop())
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, false, true),
            smA.onPictureInPictureModeChanged(false),
        )

        val smB = PictureInPictureStateMachine()
        smB.onPictureInPictureModeChanged(true)
        smB.markExitingToBackgroundAudio()
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, false, true),
            smB.onPictureInPictureModeChanged(false),
        )
        assertNull(smB.onStop())

        val smC = PictureInPictureStateMachine()
        smC.onPictureInPictureModeChanged(true)
        smC.markExitingToBackgroundAudio()
        smC.cancelExitingToBackgroundAudio()
        assertNull(smC.onStop())
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, true, false),
            smC.onPictureInPictureModeChanged(false),
        )
    }

    @Test
    fun `onNewIntent disarms autoEnter and clears pending dismiss state`() {
        val sm = PictureInPictureStateMachine()
        sm.isAutoEnterArmed = true
        sm.onPictureInPictureModeChanged(true)
        sm.onStop()
        assertEquals(PictureInPictureStateMachine.Mode.STOPPED_IN_PIP, sm.mode)

        assertNull(sm.onNewIntent())
        assertFalse(sm.isAutoEnterArmed)
        assertEquals(PictureInPictureStateMachine.Mode.IN_PIP, sm.mode)

        val smPending = PictureInPictureStateMachine()
        smPending.isAutoEnterArmed = true
        smPending.onPictureInPictureModeChanged(true)
        smPending.onPictureInPictureModeChanged(false)
        assertEquals(
            PictureInPictureStateMachine.ModeEvent(false, false, false),
            smPending.onNewIntent(),
        )
        assertFalse(smPending.isAutoEnterArmed)
        assertEquals(PictureInPictureStateMachine.Mode.IDLE, smPending.mode)
    }

    @Test
    fun `shouldEnterOnUserLeaveHint gates API 26-30, armed, and not exiting`() {
        val sm = PictureInPictureStateMachine()
        sm.isAutoEnterArmed = true

        assertTrue(sm.shouldEnterOnUserLeaveHint(26, false, false, false, false))
        assertTrue(sm.shouldEnterOnUserLeaveHint(30, false, false, false, false))
        assertFalse(sm.shouldEnterOnUserLeaveHint(25, false, false, false, false))
        assertFalse(sm.shouldEnterOnUserLeaveHint(31, false, false, false, false))
        assertFalse(sm.shouldEnterOnUserLeaveHint(29, true, false, false, false))
        assertFalse(sm.shouldEnterOnUserLeaveHint(29, false, true, false, false))
        assertFalse(sm.shouldEnterOnUserLeaveHint(29, false, false, true, false))
        assertFalse(sm.shouldEnterOnUserLeaveHint(29, false, false, false, true))

        assertTrue(sm.disableAutoEnter())
        assertFalse(sm.disableAutoEnter())
        assertFalse(sm.shouldEnterOnUserLeaveHint(29, false, false, false, false))
    }

    @Test
    fun `selectActions respects maxActions and omits next when hasNext is false`() {
        val bg = PictureInPictureStateMachine.ActionKind.BACKGROUND_AUDIO
        val pp = PictureInPictureStateMachine.ActionKind.PLAY_PAUSE
        val next = PictureInPictureStateMachine.ActionKind.NEXT

        assertEquals(emptyList<PictureInPictureStateMachine.ActionKind>(), PictureInPictureStateMachine.selectActions(3, false, true, true))
        assertEquals(emptyList<PictureInPictureStateMachine.ActionKind>(), PictureInPictureStateMachine.selectActions(0, true, true, true))
        assertEquals(listOf(pp), PictureInPictureStateMachine.selectActions(1, true, true, true))
        assertEquals(listOf(bg, pp), PictureInPictureStateMachine.selectActions(2, true, true, true))
        assertEquals(listOf(pp, next), PictureInPictureStateMachine.selectActions(2, true, false, true))
        assertEquals(listOf(bg, pp, next), PictureInPictureStateMachine.selectActions(3, true, true, true))
        assertEquals(listOf(bg, pp), PictureInPictureStateMachine.selectActions(3, true, true, false))
        assertEquals(listOf(pp, next), PictureInPictureStateMachine.selectActions(3, true, false, true))
        assertEquals(listOf(pp), PictureInPictureStateMachine.selectActions(3, true, false, false))
    }

    @Test
    fun `parseRect validates bounds and types`() {
        val valid = PictureInPictureStateMachine.IntRect.parseRect(
            mapOf("left" to 10, "top" to 20.4, "right" to 1080, "bottom" to 620.9),
        )
        assertNotNull(valid)
        assertEquals(PictureInPictureStateMachine.IntRect(10, 20, 1080, 621), valid)

        assertNull(PictureInPictureStateMachine.IntRect.parseRect(null))
        assertNull(PictureInPictureStateMachine.IntRect.parseRect(mapOf("left" to 10, "top" to 20, "right" to 10, "bottom" to 100)))
        assertNull(PictureInPictureStateMachine.IntRect.parseRect(mapOf("left" to 0, "top" to 0, "right" to 100, "bottom" to Double.NaN)))
        assertNull(PictureInPictureStateMachine.IntRect.parseRect(mapOf("left" to "0", "top" to 0, "right" to 100, "bottom" to 100)))
    }

    @Test
    fun `toAspectNumerator clamps strictly inside Android PiP bounds`() {
        val defaultNum = Math.round(16.0 / 9.0 * PictureInPictureStateMachine.ASPECT_DENOMINATOR).toInt()
        assertEquals(defaultNum, PictureInPictureStateMachine.toAspectNumerator(0.0))
        assertEquals(defaultNum, PictureInPictureStateMachine.toAspectNumerator(-2.0))
        assertEquals(defaultNum, PictureInPictureStateMachine.toAspectNumerator(Double.NaN))
        assertEquals(defaultNum, PictureInPictureStateMachine.toAspectNumerator(Double.POSITIVE_INFINITY))
        assertEquals(PictureInPictureStateMachine.MIN_ASPECT_NUMERATOR, PictureInPictureStateMachine.toAspectNumerator(0.1))
        assertEquals(PictureInPictureStateMachine.MIN_ASPECT_NUMERATOR, PictureInPictureStateMachine.toAspectNumerator(1.0 / 2.39))
        assertEquals(PictureInPictureStateMachine.MAX_ASPECT_NUMERATOR, PictureInPictureStateMachine.toAspectNumerator(2.39))
        assertEquals(PictureInPictureStateMachine.MAX_ASPECT_NUMERATOR, PictureInPictureStateMachine.toAspectNumerator(5.0))
        assertEquals(10000, PictureInPictureStateMachine.toAspectNumerator(1.0))
    }
}
