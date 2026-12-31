package app.fushi.reader

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AiSubtitleKeepAliveTest {
    private class FakeHost : AiSubtitleKeepAliveCoordinator.Host {
        var allowStartService = true
        var allowEnterForeground = true
        var startServiceCalls = 0
        var updateCalls = 0
        var enterForegroundCalls = 0
        var lockAcquires = 0
        var lockReleases = 0
        var stops = 0
        var dartCancels = 0
        var dartTimeouts = 0
        var locksHeld = false
        val events = mutableListOf<String>()

        override fun startForegroundService(state: AiSubtitleKeepAliveCoordinator.State): Boolean {
            startServiceCalls++
            events.add("startService:${state.progress}")
            return allowStartService
        }

        override fun updateNotification(state: AiSubtitleKeepAliveCoordinator.State) {
            updateCalls++
            events.add("update:${state.progress}")
        }

        override fun enterForeground(state: AiSubtitleKeepAliveCoordinator.State): Boolean {
            enterForegroundCalls++
            events.add("enterForeground:${state.progress}")
            return allowEnterForeground
        }

        override fun acquireLocks() {
            lockAcquires++
            locksHeld = true
            events.add("acquireLocks")
        }

        override fun releaseLocks() {
            if (locksHeld) {
                lockReleases++
                locksHeld = false
            }
            events.add("releaseLocks")
        }

        override fun stopForegroundAndSelf() {
            stops++
            events.add("stopSelf")
        }

        override fun notifyDartCancel() {
            dartCancels++
            events.add("notifyCancel")
        }

        override fun notifyDartTimeout() {
            dartTimeouts++
            events.add("notifyTimeout")
        }
    }

    private fun state(progress: Int = 10) = AiSubtitleKeepAliveCoordinator.State(
        "AI subtitles",
        "Chunk $progress",
        progress,
        "Cancel",
    )

    @Test
    fun normalLifecycleAcquiresAfterForegroundAndReleasesOnce() {
        val host = FakeHost()
        val coord = AiSubtitleKeepAliveCoordinator(host)

        coord.onUpdate(state(10))
        assertTrue(coord.isStartPending)
        assertFalse(coord.isRunning)

        coord.onStartCommand(false, state(10))
        assertTrue(coord.isRunning)
        assertTrue(host.locksHeld)
        assertTrue(host.events.indexOf("enterForeground:10") < host.events.indexOf("acquireLocks"))

        coord.onUpdate(state(50))
        assertEquals(1, host.updateCalls)
        assertEquals(1, host.startServiceCalls)

        coord.onStop()
        coord.onDestroy()
        assertFalse(coord.isRunning)
        assertFalse(host.locksHeld)
        assertEquals(1, host.lockReleases)
    }

    @Test
    fun stopWhileStartPendingWaitsForForegroundThenStopsCleanly() {
        val host = FakeHost()
        val coord = AiSubtitleKeepAliveCoordinator(host)

        coord.onUpdate(state(0))
        coord.onStop()
        assertTrue(coord.isStopRequested)
        assertEquals(0, host.stops)

        coord.onStartCommand(false, state(0))
        assertFalse(coord.isRunning)
        assertFalse(host.locksHeld)
        assertEquals(1, host.enterForegroundCalls)
        assertEquals(1, host.stops)
    }

    @Test
    fun android12BackgroundStartRejectionNeverAcquiresLocks() {
        val host = FakeHost().apply { allowStartService = false }
        val coord = AiSubtitleKeepAliveCoordinator(host)

        coord.onUpdate(state(5))
        assertFalse(coord.isStartPending)
        assertFalse(coord.isRunning)
        assertEquals(0, host.lockAcquires)

        host.allowStartService = true
        host.allowEnterForeground = false
        coord.onUpdate(state(6))
        coord.onStartCommand(false, state(6))
        assertFalse(coord.isRunning)
        assertEquals(0, host.lockAcquires)
        assertEquals(1, host.stops)
    }

    @Test
    fun api35OnTimeoutNotifiesDartReleasesLocksAndStops() {
        val host = FakeHost()
        val coord = AiSubtitleKeepAliveCoordinator(host)

        coord.onUpdate(state(20))
        coord.onStartCommand(false, state(20))
        coord.onTimeout()

        assertEquals(1, host.dartTimeouts)
        assertFalse(coord.isRunning)
        assertFalse(host.locksHeld)
        assertEquals(1, host.stops)
    }

    @Test
    fun cancelActionNotifiesDartAndStopsEvenWhenLate() {
        val host = FakeHost()
        val coord = AiSubtitleKeepAliveCoordinator(host)

        coord.onUpdate(state(30))
        coord.onStartCommand(false, state(30))
        coord.onStartCommand(true, null)

        assertEquals(1, host.dartCancels)
        assertFalse(coord.isRunning)
        assertFalse(host.locksHeld)
        assertEquals(1, host.stops)

        // Late cancel after service already stopped still forwards cancel cleanly.
        coord.onCancelAction()
        assertEquals(2, host.dartCancels)
    }
}
