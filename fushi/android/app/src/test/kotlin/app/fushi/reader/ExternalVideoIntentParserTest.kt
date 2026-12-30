package app.fushi.reader

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ExternalVideoIntentParserTest {

    @Test
    fun `ignores intents launched from history`() {
        val result = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_SEND,
            ExternalVideoIntentParser.ALIAS_WATCH_SHARE,
            ExternalVideoIntentParser.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY,
            null,
            "text/plain",
            mapOf(ExternalVideoIntentParser.EXTRA_TEXT to "https://youtu.be/dQw4w9WgXcQ"),
            null,
        )
        assertNull(result)
    }

    @Test
    fun `ignores main launcher, deep links, and book view intents`() {
        assertNull(
            ExternalVideoIntentParser.parse(
                "android.intent.action.MAIN",
                "app.fushi.reader.MainActivityDefault",
                0,
                null,
                null,
                emptyMap(),
                null,
            ),
        )
        assertNull(
            ExternalVideoIntentParser.parse(
                ExternalVideoIntentParser.ACTION_VIEW,
                "app.fushi.reader.MainActivity",
                0,
                "fushi://lookup?word=cat",
                null,
                emptyMap(),
                null,
            ),
        )
        assertNull(
            ExternalVideoIntentParser.parse(
                ExternalVideoIntentParser.ACTION_VIEW,
                "app.fushi.reader.MainActivity",
                0,
                "content://com.example/book.epub",
                "application/epub+zip",
                emptyMap(),
                null,
            ),
        )
    }

    @Test
    fun `parses WatchInFushiShareAlias SEND with YouTube link`() {
        val result = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_SEND,
            ExternalVideoIntentParser.ALIAS_WATCH_SHARE,
            0,
            null,
            "text/plain",
            mapOf(
                ExternalVideoIntentParser.EXTRA_TEXT to "Check this https://youtu.be/dQw4w9WgXcQ?t=90",
                ExternalVideoIntentParser.EXTRA_SUBJECT to "Cool video",
            ),
            "com.flowtube.app",
        )
        assertNotNull(result)
        assertEquals(ExternalVideoIntentParser.ACTION_SEND, result!!["action"])
        assertEquals(ExternalVideoIntentParser.ALIAS_WATCH_SHARE, result["alias"])
        assertEquals("Check this https://youtu.be/dQw4w9WgXcQ?t=90", result["sharedText"])
        assertEquals("Cool video", result["title"])
        assertEquals("com.flowtube.app", result["originApp"])
        assertNull(result["invalidPayload"])
    }

    @Test
    fun `marks plain text without URL on WatchInFushiShareAlias as invalidPayload`() {
        val result = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_SEND,
            ExternalVideoIntentParser.ALIAS_WATCH_SHARE_SHORT,
            0,
            null,
            "text/plain",
            mapOf(ExternalVideoIntentParser.EXTRA_TEXT to "just a dictionary word"),
            null,
        )
        assertNotNull(result)
        assertEquals(true, result!!["invalidPayload"])
    }

    @Test
    fun `parses Flow Tube rich extras and filters unsafe schemes`() {
        val result = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "https://example.com/master.m3u8",
            "application/vnd.apple.mpegurl",
            mapOf(
                "title" to "Episode 1",
                "start_ms" to 12500L,
                "position" to 999,
                "canonical_url" to "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
                "video_id" to "dQw4w9WgXcQ",
                "stream_url" to "https://cdn.example.com/video.mp4",
                "audio_url" to "file:///data/data/secret/audio.m4a",
                "thumbnail_url" to "javascript:alert(1)",
                "channel" to "Flow Channel",
                "origin_app" to "app.flowtube",
                "headers" to arrayOf("Referer", "https://example.com/", "Bad\r\nKey", "value"),
            ),
            null,
        )
        assertNotNull(result)
        assertEquals("Episode 1", result!!["title"])
        assertEquals(12500L, result["positionMs"])
        assertEquals("https://www.youtube.com/watch?v=dQw4w9WgXcQ", result["canonicalUrl"])
        assertEquals("dQw4w9WgXcQ", result["youtubeVideoId"])
        assertEquals("https://cdn.example.com/video.mp4", result["streamUrl"])
        assertNull("file:// audio_url must be rejected", result["audioUrl"])
        assertNull("javascript: thumbnail_url must be rejected", result["thumbnailUrl"])
        assertEquals("Flow Channel", result["channelName"])
        assertEquals("app.flowtube", result["originApp"])

        @Suppress("UNCHECKED_CAST")
        val headers = result["headers"] as Map<String, String>
        assertEquals("https://example.com/", headers["Referer"])
        assertFalse(headers.containsKey("Bad\r\nKey"))
    }

    @Test
    fun `rejects unsafe schemes on VIEW data and stream_url`() {
        assertFalse(ExternalVideoIntentParser.isSafeHttpUrl("file:///sdcard/a.mp4"))
        assertFalse(ExternalVideoIntentParser.isSafeHttpUrl("content://com.example/1"))
        assertFalse(ExternalVideoIntentParser.isSafeHttpUrl("javascript:alert(1)"))
        assertTrue(ExternalVideoIntentParser.isSafeHttpUrl("https://example.com/v.mp4"))

        assertFalse(ExternalVideoIntentParser.isSafeStreamOrContentUrl("file:///data/user/0/app.fushi.reader/db"))
        assertFalse(ExternalVideoIntentParser.isSafeStreamOrContentUrl("javascript:void(0)"))
        assertTrue(ExternalVideoIntentParser.isSafeStreamOrContentUrl("content://media/external/video/media/42"))
        assertTrue(ExternalVideoIntentParser.isSafeStreamOrContentUrl("http://192.168.1.5:8080/live.m3u8"))

        val withLegacyPosition = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "file:///data/local/tmp/private.mp4",
            "video/mp4",
            mapOf(
                "position" to 4200,
                "stream_url" to "file:///data/secret.mp4",
            ),
            null,
        )
        assertNotNull(withLegacyPosition)
        assertNull(withLegacyPosition!!["rawUrl"])
        assertNull(withLegacyPosition["streamUrl"])
        assertEquals(4200L, withLegacyPosition["positionMs"])
        assertEquals(true, withLegacyPosition["invalidPayload"])
    }

    @Test
    fun `parses valid session_id and rejects blank or control chars`() {
        val valid = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            null,
            mapOf("session_id" to "  550e8400-e29b-41d4-a716-446655440000  "),
            null,
        )
        assertNotNull(valid)
        assertEquals("550e8400-e29b-41d4-a716-446655440000", valid!!["syncSessionId"])

        val invalid = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            null,
            mapOf("session_id" to "bad\nid"),
            null,
        )
        assertNotNull(invalid)
        assertNull(invalid!!["syncSessionId"])
    }

    @Test
    fun `derives youtubeVideoId from canonical_url, data URI, and shared text when video_id is omitted`() {
        val fromCanonical = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "https://cdn.example.com/video.mp4",
            "video/mp4",
            mapOf(
                "canonical_url" to "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12",
                "session_id" to "sess-canonical",
            ),
            null,
        )
        assertEquals("dQw4w9WgXcQ", fromCanonical!!["youtubeVideoId"])

        val fromShortLink = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "https://youtu.be/abcDEF123_-?t=30",
            null,
            mapOf("session_id" to "sess-short"),
            null,
        )
        assertEquals("abcDEF123_-", fromShortLink!!["youtubeVideoId"])

        val fromShorts = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_VIEW,
            ExternalVideoIntentParser.ALIAS_EXTERNAL_VIEW,
            0,
            "https://youtube.com/shorts/1234567890A?feature=share",
            null,
            null,
            null,
        )
        assertEquals("1234567890A", fromShorts!!["youtubeVideoId"])

        val fromShareText = ExternalVideoIntentParser.parse(
            ExternalVideoIntentParser.ACTION_SEND,
            ExternalVideoIntentParser.ALIAS_WATCH_SHARE,
            0,
            null,
            "text/plain",
            mapOf(
                ExternalVideoIntentParser.EXTRA_TEXT to "Watch https://m.youtube.com/live/ZyX98765432).",
                "session_id" to "sess-share",
            ),
            null,
        )
        assertEquals("ZyX98765432", fromShareText!!["youtubeVideoId"])
        assertEquals("sess-share", fromShareText["syncSessionId"])
    }
}
