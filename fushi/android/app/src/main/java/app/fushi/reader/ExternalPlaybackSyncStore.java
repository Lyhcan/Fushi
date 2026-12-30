package app.fushi.reader;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Pure JVM LRU session store for one-way external playback progress sync
 * (Contract v1: {@code Fushi -> External Clients}).
 *
 * <p>Keyed strictly by {@code session_id} (never a single global slot) so a fast
 * {@code onNewIntent(Video B)} never overwrites {@code Video A}'s dispatch target
 * before Dart emits {@code "switch"} for {@code Video A}.
 */
public final class ExternalPlaybackSyncStore<T> {
    public static final int DEFAULT_MAX_SESSIONS = 8;

    public static final String EVENT_CHECKPOINT = "checkpoint";
    public static final String EVENT_PAUSE = "pause";
    public static final String EVENT_EXIT = "exit";
    public static final String EVENT_SWITCH = "switch";
    public static final String EVENT_COMPLETED = "completed";
    public static final String EVENT_DISCARD = "discard";

    public static final double COMPLETION_RATIO_THRESHOLD = 0.90d;

    public enum SendOutcome {
        SENT,
        CANCELED,
        FAILED
    }

    public enum EmitResult {
        SENT,
        DISCARDED_SILENTLY,
        NOT_FOUND,
        ALREADY_TERMINATED,
        VIDEO_ID_MISMATCH,
        INVALID_EVENT,
        CANCELED,
        FAILED
    }

    public interface Dispatcher<T> {
        @NonNull
        SendOutcome send(@NonNull T target, @NonNull NormalizedPayload payload);
    }

    public static final class NormalizedPayload {
        @NonNull public final String videoId;
        @NonNull public final String sessionId;
        public final long positionMs;
        public final long durationMs;
        public final double watchedRatio;
        public final boolean completed;
        @NonNull public final String event;
        public final boolean isFinal;
        @NonNull public final String canonicalUrl;
        public final long watchedMs;
        @Nullable public final String title;
        @Nullable public final String channel;
        @Nullable public final String thumbnailUrl;

        public NormalizedPayload(
                @NonNull String videoId,
                @NonNull String sessionId,
                long positionMs,
                long durationMs,
                double watchedRatio,
                boolean completed,
                @NonNull String event,
                boolean isFinal,
                @NonNull String canonicalUrl,
                long watchedMs,
                @Nullable String title,
                @Nullable String channel,
                @Nullable String thumbnailUrl) {
            this.videoId = videoId;
            this.sessionId = sessionId;
            this.positionMs = positionMs;
            this.durationMs = durationMs;
            this.watchedRatio = watchedRatio;
            this.completed = completed;
            this.event = event;
            this.isFinal = isFinal;
            this.canonicalUrl = canonicalUrl;
            this.watchedMs = watchedMs;
            this.title = title;
            this.channel = channel;
            this.thumbnailUrl = thumbnailUrl;
        }
    }

    private static final class Session<T> {
        @NonNull final String sessionId;
        @NonNull final String videoId;
        @NonNull final T target;
        boolean emittedAnyEvent;
        boolean terminated;

        Session(@NonNull String sessionId, @NonNull String videoId, @NonNull T target) {
            this.sessionId = sessionId;
            this.videoId = videoId;
            this.target = target;
        }
    }

    private final int maxSessions;
    private final LinkedHashMap<String, Session<T>> sessions;

    public ExternalPlaybackSyncStore() {
        this(DEFAULT_MAX_SESSIONS);
    }

    public ExternalPlaybackSyncStore(int maxSessions) {
        if (maxSessions <= 0) {
            throw new IllegalArgumentException("maxSessions must be positive");
        }
        this.maxSessions = maxSessions;
        this.sessions = new LinkedHashMap<String, Session<T>>(16, 0.75f, true) {
            @Override
            protected boolean removeEldestEntry(Map.Entry<String, Session<T>> eldest) {
                return size() > ExternalPlaybackSyncStore.this.maxSessions;
            }
        };
    }

    public static boolean isValidEvent(@Nullable String event) {
        if (event == null) return false;
        return EVENT_CHECKPOINT.equals(event)
                || EVENT_PAUSE.equals(event)
                || EVENT_EXIT.equals(event)
                || EVENT_SWITCH.equals(event)
                || EVENT_COMPLETED.equals(event)
                || EVENT_DISCARD.equals(event);
    }

    public static boolean isFinalEvent(@NonNull String event) {
        return EVENT_EXIT.equals(event)
                || EVENT_SWITCH.equals(event)
                || EVENT_COMPLETED.equals(event)
                || EVENT_DISCARD.equals(event);
    }

    public synchronized boolean register(
            @Nullable String sessionId,
            @Nullable String videoId,
            @Nullable T target) {
        final String cleanSessionId = trimToNull(sessionId);
        final String cleanVideoId = trimToNull(videoId);
        if (cleanSessionId == null || cleanVideoId == null || target == null) {
            return false;
        }
        sessions.put(cleanSessionId, new Session<>(cleanSessionId, cleanVideoId, target));
        return true;
    }

    @NonNull
    public synchronized EmitResult emit(
            @Nullable String sessionId,
            @Nullable String videoId,
            long positionMs,
            long durationMs,
            boolean completed,
            @Nullable String event,
            @Nullable String canonicalUrl,
            long watchedMs,
            @Nullable String title,
            @Nullable String channel,
            @Nullable String thumbnailUrl,
            @NonNull Dispatcher<T> dispatcher) {
        final String cleanEvent = trimToNull(event);
        if (!isValidEvent(cleanEvent)) {
            return EmitResult.INVALID_EVENT;
        }
        final String cleanSessionId = trimToNull(sessionId);
        final String cleanVideoId = trimToNull(videoId);
        if (cleanSessionId == null || cleanVideoId == null) {
            return EmitResult.NOT_FOUND;
        }
        final Session<T> session = sessions.get(cleanSessionId);
        if (session == null) {
            return EmitResult.NOT_FOUND;
        }
        if (session.terminated) {
            return EmitResult.ALREADY_TERMINATED;
        }
        // Strict security invariant: never emit progress for a different video_id.
        if (!session.videoId.equals(cleanVideoId)) {
            return EmitResult.VIDEO_ID_MISMATCH;
        }

        final NormalizedPayload payload = normalizePayload(
                cleanVideoId,
                cleanSessionId,
                positionMs,
                durationMs,
                completed,
                cleanEvent,
                canonicalUrl,
                watchedMs,
                title,
                channel,
                thumbnailUrl);

        if (EVENT_DISCARD.equals(cleanEvent)) {
            session.terminated = true;
            sessions.remove(cleanSessionId);
            if (!session.emittedAnyEvent) {
                return EmitResult.DISCARDED_SILENTLY;
            }
            final SendOutcome outcome = dispatcher.send(session.target, payload);
            return mapOutcome(outcome);
        }

        final SendOutcome outcome = dispatcher.send(session.target, payload);
        if (outcome == SendOutcome.CANCELED) {
            session.terminated = true;
            sessions.remove(cleanSessionId);
            return EmitResult.CANCELED;
        }
        if (outcome == SendOutcome.FAILED) {
            return EmitResult.FAILED;
        }

        session.emittedAnyEvent = true;
        if (EVENT_SWITCH.equals(cleanEvent)) {
            session.terminated = true;
            sessions.remove(cleanSessionId);
        }
        // "exit" and "completed" remain in the map per Contract v1 §3.2 in case
        // the player stays loaded and resumes playback until dispose/switch/discard.
        return EmitResult.SENT;
    }

    public synchronized void dispose(@Nullable String sessionId) {
        final String cleanSessionId = trimToNull(sessionId);
        if (cleanSessionId == null) return;
        sessions.remove(cleanSessionId);
    }

    public synchronized boolean contains(@Nullable String sessionId) {
        final String cleanSessionId = trimToNull(sessionId);
        if (cleanSessionId == null) return false;
        return sessions.containsKey(cleanSessionId);
    }

    public synchronized int size() {
        return sessions.size();
    }

    public synchronized void clear() {
        sessions.clear();
    }

    @NonNull
    private static EmitResult mapOutcome(@NonNull SendOutcome outcome) {
        switch (outcome) {
            case SENT:
                return EmitResult.SENT;
            case CANCELED:
                return EmitResult.CANCELED;
            case FAILED:
            default:
                return EmitResult.FAILED;
        }
    }

    @NonNull
    private static NormalizedPayload normalizePayload(
            @NonNull String videoId,
            @NonNull String sessionId,
            long rawPositionMs,
            long rawDurationMs,
            boolean rawCompleted,
            @NonNull String event,
            @Nullable String rawCanonicalUrl,
            long rawWatchedMs,
            @Nullable String rawTitle,
            @Nullable String rawChannel,
            @Nullable String rawThumbnailUrl) {
        final long positionMs = Math.max(0L, rawPositionMs);
        final long durationMs = Math.max(0L, rawDurationMs);
        final long watchedMs = Math.max(0L, rawWatchedMs);
        final double watchedRatio;
        if (durationMs <= 0L) {
            watchedRatio = 0.0d;
        } else {
            watchedRatio = Math.max(0.0d, Math.min(1.0d, ((double) positionMs) / ((double) durationMs)));
        }
        final boolean isFinal = isFinalEvent(event);
        final boolean completed = rawCompleted
                || EVENT_COMPLETED.equals(event)
                || (durationMs > 0L && watchedRatio >= COMPLETION_RATIO_THRESHOLD);
        final String cleanCanonical = trimToNull(rawCanonicalUrl);
        final String canonicalUrl = (cleanCanonical != null && ExternalVideoIntentParser.isSafeHttpUrl(cleanCanonical))
                ? cleanCanonical
                : ("https://www.youtube.com/watch?v=" + videoId);
        final String cleanThumb = trimToNull(rawThumbnailUrl);
        final String thumbnailUrl = (cleanThumb != null && ExternalVideoIntentParser.isSafeHttpUrl(cleanThumb))
                ? cleanThumb
                : null;
        return new NormalizedPayload(
                videoId,
                sessionId,
                positionMs,
                durationMs,
                watchedRatio,
                completed,
                event,
                isFinal,
                canonicalUrl,
                watchedMs,
                trimToNull(rawTitle),
                trimToNull(rawChannel),
                thumbnailUrl);
    }

    @Nullable
    private static String trimToNull(@Nullable String raw) {
        if (raw == null) return null;
        final String trimmed = raw.trim();
        return trimmed.isEmpty() ? null : trimmed;
    }
}
