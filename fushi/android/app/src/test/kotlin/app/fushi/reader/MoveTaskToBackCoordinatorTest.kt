package app.fushi.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MoveTaskToBackCoordinatorTest {

    @Test
    fun `completes true on stop after pause and does not complete on pause`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()
        var moveCalls = 0

        coordinator.request(
            false,
            {
                moveCalls++
                true
            },
            { stopped -> results.add(stopped) },
        )

        assertEquals(1, moveCalls)
        assertTrue(coordinator.hasPending())
        assertTrue(results.isEmpty())

        coordinator.onPause()
        assertTrue(coordinator.hasPending())
        assertTrue(results.isEmpty())

        coordinator.onStop()
        assertFalse(coordinator.hasPending())
        assertEquals(listOf(true), results)

        // Subsequent stop is a no-op (no double completion).
        coordinator.onStop()
        assertEquals(listOf(true), results)
    }

    @Test
    fun `multi-window completes false immediately and ignores later stop`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()
        var moveCalls = 0

        coordinator.request(
            true,
            {
                moveCalls++
                true
            },
            { stopped -> results.add(stopped) },
        )

        assertEquals(1, moveCalls)
        assertFalse(coordinator.hasPending())
        assertEquals(listOf(false), results)

        coordinator.onPause()
        coordinator.onStop()
        assertEquals(listOf(false), results)
    }

    @Test
    fun `moveTaskToBack returning false completes false immediately`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()

        coordinator.request(
            false,
            { false },
            { stopped -> results.add(stopped) },
        )

        assertFalse(coordinator.hasPending())
        assertEquals(listOf(false), results)

        coordinator.onStop()
        assertEquals(listOf(false), results)
    }

    @Test
    fun `resume after pause cancels pending with false and ignores subsequent stop`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()

        coordinator.request(
            false,
            { true },
            { stopped -> results.add(stopped) },
        )

        coordinator.onPause()
        coordinator.onResume()

        assertFalse(coordinator.hasPending())
        assertEquals(listOf(false), results)

        coordinator.onStop()
        assertEquals(listOf(false), results)
    }

    @Test
    fun `resume before pause does not prematurely complete pending`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()

        coordinator.request(
            false,
            { true },
            { stopped -> results.add(stopped) },
        )

        coordinator.onResume()
        assertTrue(coordinator.hasPending())
        assertTrue(results.isEmpty())

        coordinator.onPause()
        coordinator.onStop()
        assertFalse(coordinator.hasPending())
        assertEquals(listOf(true), results)
    }

    @Test
    fun `onNewIntent completes pending with false cleanly`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()

        coordinator.request(
            false,
            { true },
            { stopped -> results.add(stopped) },
        )

        coordinator.onNewIntent()
        assertFalse(coordinator.hasPending())
        assertEquals(listOf(false), results)

        coordinator.onStop()
        assertEquals(listOf(false), results)
    }

    @Test
    fun `onDestroy completes pending with false cleanly`() {
        val coordinator = MoveTaskToBackCoordinator()
        val results = mutableListOf<Boolean>()

        coordinator.request(
            false,
            { true },
            { stopped -> results.add(stopped) },
        )

        coordinator.onDestroy()
        assertFalse(coordinator.hasPending())
        assertEquals(listOf(false), results)

        coordinator.onStop()
        assertEquals(listOf(false), results)
    }

    @Test
    fun `reentrant request settles previous callback with false before tracking new one`() {
        val coordinator = MoveTaskToBackCoordinator()
        val firstResults = mutableListOf<Boolean>()
        val secondResults = mutableListOf<Boolean>()

        coordinator.request(
            false,
            { true },
            { stopped -> firstResults.add(stopped) },
        )
        coordinator.request(
            false,
            { true },
            { stopped -> secondResults.add(stopped) },
        )

        assertEquals(listOf(false), firstResults)
        assertTrue(secondResults.isEmpty())
        assertTrue(coordinator.hasPending())

        coordinator.onPause()
        coordinator.onStop()
        assertEquals(listOf(false), firstResults)
        assertEquals(listOf(true), secondResults)
        assertFalse(coordinator.hasPending())
    }
}
