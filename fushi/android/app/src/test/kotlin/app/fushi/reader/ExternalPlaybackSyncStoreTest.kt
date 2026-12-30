package app.fushi.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ExternalPlaybackSyncStoreTest {

    private data class SentEvent(
        val target: String,
        val payload: ExternalPlaybackSyncStore.NormalizedPayload,
    )

    @Test
    fun `concurrent Video A to Video B never overwrites A pending target`() {
        val store = ExternalPlaybackSyncStore<String>()
        val sent = mutableListOf<SentEvent>()
        val dispatcher = ExternalPlaybackSyncStore.Dispatcher<String> { target, payload ->
            sent.add(SentEvent(target, payload))
            ExternalPlaybackSyncStore.SendOutcome.SENT
        }

        assertTrue(store.register("sess-A", "aaaaaaaaaaa", "pi-A"))
        // Simulate onNewIntent(Video B) arriving before Dart closes Video A.
        assertTrue(store.register("sess-B", "bbbbbbbbbbb", "pi-B"))

        val resA = store.emit(
            "sess-A", "aaaaaaaaaaa", 45_000L, 120_000L, false,
            ExternalPlaybackSyncStore.EVENT_SWITCH,
            "https://www.youtube.com/watch?v=aaaaaaaaaaa",
            40_000L, "Video A", "Channel A", "https://i.ytimg.com/vi/aaaaaaaaaaa/hqdefault.jpg",
            dispatcher,
        )
        assertEquals(ExternalPlaybackSyncStore.EmitResult.SENT, resA)
        assertFalse(store.contains("sess-A"))
        assertTrue(store.contains("sess-B"))

        val resB = store.emit(
            "sess-B", "bbbbbbbbbbb", 30_000L, 180_000L, false,
            ExternalPlaybackSyncStore.EVENT_CHECKPOINT,
            null, 30_000L, "Video B", "Channel B", null,
            dispatcher,
        )
        assertEquals(ExternalPlaybackSyncStore.EmitResult.SENT, resB)

        assertEquals(2, sent.size)
        assertEquals("pi-A", sent[0].target)
        assertEquals("switch", sent[0].payload.event)
        assertTrue(sent[0].payload.isFinal)
        assertEquals("aaaaaaaaaaa", sent[0].payload.videoId)

        assertEquals("pi-B", sent[1].target)
        assertEquals("checkpoint", sent[1].payload.event)
        assertFalse(sent[1].payload.isFinal)
        assertEquals("https://www.youtube.com/watch?v=bbbbbbbbbbb", sent[1].payload.canonicalUrl)
    }

    @Test
    fun `blocks emission when video_id does not match registered session`() {
        val store = ExternalPlaybackSyncStore<String>()
        var sends = 0
        val dispatcher = ExternalPlaybackSyncStore.Dispatcher<String> { _, _ ->
            sends++
            ExternalPlaybackSyncStore.SendOutcome.SENT
        }

        assertTrue(store.register("sess-1", "dQw4w9WgXcQ", "pi-1"))
        val res = store.emit(
            "sess-1", "OTHER_ID_11", 10_000L, 60_000L, false,
            ExternalPlaybackSyncStore.EVENT_CHECKPOINT,
            null, 10_000L, null, null, null,
            dispatcher,
        )
        assertEquals(ExternalPlaybackSyncStore.EmitResult.VIDEO_ID_MISMATCH, res)
        assertEquals(0, sends)
        assertTrue(store.contains("sess-1"))
    }

    @Test
    fun `discard before any emitted event removes session silently`() {
        val store = ExternalPlaybackSyncStore<String>()
        var sends = 0
        val dispatcher = ExternalPlaybackSyncStore.Dispatcher<String> { _, _ ->
            sends++
            ExternalPlaybackSyncStore.SendOutcome.SENT
        }

        assertTrue(store.register("sess-silent", "dQw4w9WgXcQ", "pi-silent"))
        val res = store.emit(
            "sess-silent", "dQw4w9WgXcQ", 5_000L, 120_000L, false,
            ExternalPlaybackSyncStore.EVENT_DISCARD,
            null, 5_000L, null, null, null,
            dispatcher,
        )
        assertEquals(ExternalPlaybackSyncStore.EmitResult.DISCARDED_SILENTLY, res)
        assertEquals(0, sends)
        assertFalse(store.contains("sess-silent"))

        val after = store.emit(
            "sess-silent", "dQw4w9WgXcQ", 10_000L, 120_000L, false,
            ExternalPlaybackSyncStore.EVENT_EXIT,
            null, 10_000L, null, null, null,
            dispatcher,
        )
        assertEquals(ExternalPlaybackSyncStore.EmitResult.NOT_FOUND, after)
    }

    @Test
    fun `discard after prior emission sends discard once and removes session`() {
        val store = ExternalPlaybackSyncStore<String>()
        val sent = mutableListOf<SentEvent>()
        val dispatcher = ExternalPlaybackSyncStore.Dispatcher<String> { target, payload ->
            sent.add(SentEvent(target, payload))
            ExternalPlaybackSyncStore.SendOutcome.SENT
        }

        assertTrue(store.register("sess-1", "dQw4w9WgXcQ", "pi-1"))
        assertEquals(
            ExternalPlaybackSyncStore.EmitResult.SENT,
            store.emit(
                "sess-1", "dQw4w9WgXcQ", 30_000L, 120_000L, false,
                ExternalPlaybackSyncStore.EVENT_CHECKPOINT,
                null, 30_000L, null, null, null,
                dispatcher,
            ),
        )
        assertEquals(
            ExternalPlaybackSyncStore.EmitResult.SENT,
            store.emit(
                "sess-1", "dQw4w9WgXcQ", 35_000L, 120_000L, false,
                ExternalPlaybackSyncStore.EVENT_DISCARD,
                null, 35_000L, null, null, null,
                dispatcher,
            ),
        )
        assertEquals(2, sent.size)
        assertEquals("discard", sent[1].payload.event)
        assertTrue(sent[1].payload.isFinal)
        assertFalse(store.contains("sess-1"))

        assertEquals(
            ExternalPlaybackSyncStore.EmitResult.NOT_FOUND,
            store.emit(
                "sess-1", "dQw4w9WgXcQ", 40_000L, 120_000L, false,
                ExternalPlaybackSyncStore.EVENT_DISCARD,
                null, 40_000L, null, null, null,
                dispatcher,
            ),
        )
        assertEquals(2, sent.size)
    }

    @Test
    fun `normalizes bounds, completion, is_final, canonical_url, and thumbnail_url`() {
        val store = ExternalPlaybackSyncStore<String>()
        val sent = mutableListOf<SentEvent>()
        val dispatcher = ExternalPlaybackSyncStore.Dispatcher<String> { target, payload ->
            sent.add(SentEvent(target, payload))
            ExternalPlaybackSyncStore.SendOutcome.SENT
        }

        assertTrue(store.register("s1", "dQw4w9WgXcQ", "pi"))
        // Negative values & unknown duration
        store.emit(
            "s1", "dQw4w9WgXcQ", -500L, 0L, false,
            ExternalPlaybackSyncStore.EVENT_PAUSE,
            "javascript:alert(1)", -10L, "  My Title  ", "  ", "file:///secret.png",
            dispatcher,
        )
        val p0 = sent[0].payload
        assertEquals(0L, p0.positionMs)
        assertEquals(0L, p0.durationMs)
        assertEquals(0.0, p0.watchedRatio, 0.0001)
        assertFalse(p0.completed)
        assertFalse(p0.isFinal)
        assertEquals(0L, p0.watchedMs)
        assertEquals("https://www.youtube.com/watch?v=dQw4w9WgXcQ", p0.canonicalUrl)
        assertEquals("My Title", p0.title)
        assertNull(p0.channel)
        assertNull(p0.thumbnailUrl)

        // Ratio >= 0.90 forces completed=true even when raw completed=false
        store.emit(
            "s1", "dQw4w9WgXcQ", 92_000L, 100_000L, false,
            ExternalPlaybackSyncStore.EVENT_CHECKPOINT,
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            90_000L, "My Title", "My Channel", "https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg",
            dispatcher,
        )
        val p1 = sent[1].payload
        assertEquals(0.92, p1.watchedRatio, 0.0001)
        assertTrue(p1.completed)
        assertFalse(p1.isFinal)
        assertEquals("My Channel", p1.channel)
        assertEquals("https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg", p1.thumbnailUrl)

        // Ratio > 1.0 clamps to 1.0; exit/completed keep session alive
        store.emit(
            "s1", "dQw4w9WgXcQ", 150_000L, 100_000L, false,
            ExternalPlaybackSyncStore.EVENT_EXIT,
            null, 95_000L, null, null, null,
            dispatcher,
        )
        val p2 = sent[2].payload
        assertEquals(1.0, p2.watchedRatio, 0.0001)
        assertTrue(p2.isFinal)
        assertTrue(store.contains("s1"))

        store.dispose("s1")
        assertFalse(store.contains("s1"))
    }

    @Test
    fun `canceled outcome removes session and failed outcome does not crash`() {
        val store = ExternalPlaybackSyncStore<String>()
        assertTrue(store.register("s-cancel", "dQw4w9WgXcQ", "pi"))
        val canceled = store.emit(
            "s-cancel", "dQw4w9WgXcQ", 10_000L, 100_000L, false,
            ExternalPlaybackSyncStore.EVENT_PAUSE,
            null, 10_000L, null, null, null,
        ) { _, _ -> ExternalPlaybackSyncStore.SendOutcome.CANCELED }
        assertEquals(ExternalPlaybackSyncStore.EmitResult.CANCELED, canceled)
        assertFalse(store.contains("s-cancel"))

        assertTrue(store.register("s-fail", "dQw4w9WgXcQ", "pi"))
        val failed = store.emit(
            "s-fail", "dQw4w9WgXcQ", 10_000L, 100_000L, false,
            ExternalPlaybackSyncStore.EVENT_PAUSE,
            null, 10_000L, null, null, null,
        ) { _, _ -> ExternalPlaybackSyncStore.SendOutcome.FAILED }
        assertEquals(ExternalPlaybackSyncStore.EmitResult.FAILED, failed)
        assertTrue(store.contains("s-fail"))
    }

    @Test
    fun `LRU evicts least recently used session beyond capacity 8`() {
        val store = ExternalPlaybackSyncStore<String>()
        for (i in 1..8) {
            assertTrue(store.register("s-$i", "vid0000000$i", "pi-$i"))
        }
        assertEquals(8, store.size())

        // Touch s-1 so s-2 becomes the least recently used entry.
        val touch = store.emit(
            "s-1", "vid00000001", 1000L, 10_000L, false,
            ExternalPlaybackSyncStore.EVENT_PAUSE,
            null, 1000L, null, null, null,
        ) { _, _ -> ExternalPlaybackSyncStore.SendOutcome.SENT }
        assertEquals(ExternalPlaybackSyncStore.EmitResult.SENT, touch)

        assertTrue(store.register("s-9", "vid00000009", "pi-9"))
        assertEquals(8, store.size())
        assertTrue(store.contains("s-1"))
        assertFalse(store.contains("s-2"))
        assertTrue(store.contains("s-9"))
    }
}
