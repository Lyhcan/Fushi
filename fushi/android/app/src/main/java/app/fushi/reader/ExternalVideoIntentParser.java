package app.fushi.reader;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.net.URI;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Pure JVM parser and validator for external video intents arriving via
 * {@code .WatchInFushiShareAlias} ({@code ACTION_SEND text/plain}) or
 * {@code .ExternalVideoViewAlias} ({@code ACTION_VIEW video/*, HLS, DASH}),
 * including optional rich extras for Flow Tube integration.
 *
 * <p>Kept free of Android runtime calls so unit tests run directly on the JVM.
 */
public final class ExternalVideoIntentParser {
    public static final int FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY = 0x00100000;
    public static final String ACTION_VIEW = "android.intent.action.VIEW";
    public static final String ACTION_SEND = "android.intent.action.SEND";

    public static final String EXTRA_TEXT = "android.intent.extra.TEXT";
    public static final String EXTRA_TITLE = "android.intent.extra.TITLE";
    public static final String EXTRA_SUBJECT = "android.intent.extra.SUBJECT";

    public static final String ALIAS_WATCH_SHARE = "app.fushi.reader.WatchInFushiShareAlias";
    public static final String ALIAS_EXTERNAL_VIEW = "app.fushi.reader.ExternalVideoViewAlias";
    public static final String ALIAS_WATCH_SHARE_SHORT = ".WatchInFushiShareAlias";
    public static final String ALIAS_EXTERNAL_VIEW_SHORT = ".ExternalVideoViewAlias";

    private static final Pattern YOUTUBE_ID_PATTERN = Pattern.compile("^[A-Za-z0-9_-]{11}$");
    private static final Pattern FIRST_HTTP_URL_PATTERN = Pattern.compile("https?://\\S+", Pattern.CASE_INSENSITIVE);
    private static final int MAX_SESSION_ID_LENGTH = 128;

    private static final String[] VIDEO_MIME_EXACT = new String[]{
            "application/vnd.apple.mpegurl",
            "application/x-mpegurl",
            "application/dash+xml",
    };

    private ExternalVideoIntentParser() {
    }

    public static boolean isWatchShareAlias(@Nullable String componentClassName) {
        if (componentClassName == null || componentClassName.isEmpty()) return false;
        return ALIAS_WATCH_SHARE.equals(componentClassName)
                || componentClassName.endsWith(ALIAS_WATCH_SHARE_SHORT);
    }

    public static boolean isExternalViewAlias(@Nullable String componentClassName) {
        if (componentClassName == null || componentClassName.isEmpty()) return false;
        return ALIAS_EXTERNAL_VIEW.equals(componentClassName)
                || componentClassName.endsWith(ALIAS_EXTERNAL_VIEW_SHORT);
    }

    public static boolean isVideoMimeType(@Nullable String mimeType) {
        if (mimeType == null) return false;
        final String base = mimeBase(mimeType);
        if (base.isEmpty()) return false;
        if (base.startsWith("video/")) return true;
        for (String exact : VIDEO_MIME_EXACT) {
            if (exact.equals(base)) return true;
        }
        return false;
    }

    /**
     * Returns {@code true} only for {@code http://} or {@code https://} URLs with a non-empty host.
     * Rejects {@code file://}, {@code content://}, {@code javascript:}, {@code data:}, etc.
     */
    public static boolean isSafeHttpUrl(@Nullable String raw) {
        if (raw == null) return false;
        final String trimmed = raw.trim();
        if (trimmed.isEmpty()) return false;
        try {
            final URI uri = URI.create(trimmed);
            final String scheme = uri.getScheme();
            if (scheme == null) return false;
            final String lower = scheme.toLowerCase(Locale.ROOT);
            if (!"http".equals(lower) && !"https".equals(lower)) return false;
            final String host = uri.getHost();
            return (host != null && !host.isEmpty())
                    || (uri.getAuthority() != null && !uri.getAuthority().isEmpty());
        } catch (IllegalArgumentException e) {
            return false;
        }
    }

    /**
     * Returns {@code true} for {@code http://}, {@code https://}, or {@code content://} URIs.
     * Rejects {@code file://}, {@code javascript:}, {@code data:}, and malformed strings.
     */
    public static boolean isSafeStreamOrContentUrl(@Nullable String raw) {
        if (raw == null) return false;
        final String trimmed = raw.trim();
        if (trimmed.isEmpty()) return false;
        if (isSafeHttpUrl(trimmed)) return true;
        final int colon = trimmed.indexOf(':');
        if (colon <= 0) return false;
        final String scheme = trimmed.substring(0, colon).toLowerCase(Locale.ROOT);
        if (!"content".equals(scheme)) return false;
        return trimmed.length() > "content://".length()
                && trimmed.regionMatches(true, 0, "content://", 0, "content://".length());
    }

    public static boolean isContentUri(@Nullable String raw) {
        if (raw == null) return false;
        final String trimmed = raw.trim();
        return trimmed.regionMatches(true, 0, "content://", 0, "content://".length());
    }

    /**
     * Parses an incoming intent into a serializable map for Dart, or returns {@code null}
     * if the intent does not belong to the external video player entry points.
     */
    @Nullable
    public static Map<String, Object> parse(
            @Nullable String action,
            @Nullable String componentClassName,
            int flags,
            @Nullable String dataString,
            @Nullable String mimeType,
            @Nullable Map<String, Object> extras,
            @Nullable String referrerHost) {
        if ((flags & FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return null;
        if (action == null) return null;

        final boolean shareAlias = isWatchShareAlias(componentClassName);
        final boolean viewAlias = isExternalViewAlias(componentClassName);

        final boolean claimSend = shareAlias && ACTION_SEND.equals(action);
        final boolean claimView = ACTION_VIEW.equals(action)
                && (viewAlias || (isVideoMimeType(mimeType) && isSafeStreamOrContentUrl(dataString)));

        if (!claimSend && !claimView) return null;

        final Map<String, Object> safeExtras = extras != null
                ? extras
                : new HashMap<String, Object>();

        final Map<String, Object> out = new HashMap<>();
        out.put("action", action);
        out.put("alias", shareAlias ? ALIAS_WATCH_SHARE : (viewAlias ? ALIAS_EXTERNAL_VIEW : componentClassName));
        if (mimeType != null && !mimeType.trim().isEmpty()) {
            out.put("mimeType", mimeType.trim());
        }

        final String rawUrl = claimView ? sanitizeStreamOrContent(dataString) : null;
        if (rawUrl != null) {
            out.put("rawUrl", rawUrl);
        }

        final String sharedText = claimSend ? asNonEmptyString(safeExtras.get(EXTRA_TEXT)) : null;
        if (sharedText != null) {
            out.put("sharedText", sharedText);
        }

        final String title = firstNonEmpty(
                asNonEmptyString(safeExtras.get("title")),
                asNonEmptyString(safeExtras.get(EXTRA_TITLE)),
                asNonEmptyString(safeExtras.get(EXTRA_SUBJECT)));
        if (title != null) {
            out.put("title", title);
        }

        final Long positionMs = parsePositionMs(safeExtras.get("start_ms"), safeExtras.get("position"));
        if (positionMs != null) {
            out.put("positionMs", positionMs);
        }

        final Map<String, String> headers = parseHeaders(safeExtras);
        if (!headers.isEmpty()) {
            out.put("headers", headers);
        }

        final String canonicalUrl = sanitizeHttpUrl(asNonEmptyString(safeExtras.get("canonical_url")));
        if (canonicalUrl != null) {
            out.put("canonicalUrl", canonicalUrl);
        }

        final String videoId = firstNonEmpty(
                sanitizeYoutubeId(asNonEmptyString(safeExtras.get("video_id"))),
                extractYoutubeIdFromUrl(canonicalUrl),
                extractYoutubeIdFromUrl(rawUrl),
                claimSend ? extractYoutubeIdFromUrl(extractFirstHttpUrlFromText(sharedText)) : null);
        if (videoId != null) {
            out.put("youtubeVideoId", videoId);
        }

        final String syncSessionId = sanitizeSessionId(asNonEmptyString(safeExtras.get("session_id")));
        if (syncSessionId != null) {
            out.put("syncSessionId", syncSessionId);
        }

        final String streamUrl = sanitizeStreamOrContent(asNonEmptyString(safeExtras.get("stream_url")));
        if (streamUrl != null) {
            out.put("streamUrl", streamUrl);
        }

        final String audioUrl = sanitizeHttpUrl(asNonEmptyString(safeExtras.get("audio_url")));
        if (audioUrl != null) {
            out.put("audioUrl", audioUrl);
        }

        final String channelName = asNonEmptyString(safeExtras.get("channel"));
        if (channelName != null) {
            out.put("channelName", channelName);
        }

        final String thumbnailUrl = sanitizeHttpUrl(asNonEmptyString(safeExtras.get("thumbnail_url")));
        if (thumbnailUrl != null) {
            out.put("thumbnailUrl", thumbnailUrl);
        }

        final String originApp = firstNonEmpty(
                asNonEmptyString(safeExtras.get("origin_app")),
                asNonEmptyString(referrerHost));
        if (originApp != null) {
            out.put("originApp", originApp);
        }

        final boolean hasCandidateTarget = rawUrl != null
                || streamUrl != null
                || canonicalUrl != null
                || videoId != null
                || sharedText != null;
        if (!hasCandidateTarget) {
            out.put("invalidPayload", Boolean.TRUE);
        } else if (claimSend && streamUrl == null && canonicalUrl == null && videoId == null
                && !containsHttpUrl(sharedText)) {
            out.put("invalidPayload", Boolean.TRUE);
        }

        return out;
    }

    private static boolean containsHttpUrl(@Nullable String text) {
        if (text == null) return false;
        final String lower = text.toLowerCase(Locale.ROOT);
        return lower.contains("http://") || lower.contains("https://");
    }

    @NonNull
    private static String mimeBase(@NonNull String mimeType) {
        final int semi = mimeType.indexOf(';');
        final String part = semi >= 0 ? mimeType.substring(0, semi) : mimeType;
        return part.trim().toLowerCase(Locale.ROOT);
    }

    @Nullable
    private static String sanitizeHttpUrl(@Nullable String raw) {
        return isSafeHttpUrl(raw) ? raw.trim() : null;
    }

    @Nullable
    private static String sanitizeStreamOrContent(@Nullable String raw) {
        return isSafeStreamOrContentUrl(raw) ? raw.trim() : null;
    }

    @Nullable
    public static String sanitizeSessionId(@Nullable String raw) {
        if (raw == null) return null;
        final String trimmed = raw.trim();
        if (trimmed.isEmpty() || trimmed.length() > MAX_SESSION_ID_LENGTH) return null;
        if (containsControlChars(trimmed)) return null;
        return trimmed;
    }

    /**
     * Extracts an 11-character YouTube video ID from a safe {@code http://}/{@code https://}
     * YouTube URL ({@code youtu.be}, {@code watch?v=}, {@code /shorts/}, {@code /live/},
     * {@code /embed/}, {@code /v/}). Returns {@code null} otherwise.
     */
    @Nullable
    public static String extractYoutubeIdFromUrl(@Nullable String raw) {
        if (!isSafeHttpUrl(raw)) return null;
        try {
            final URI uri = URI.create(raw.trim());
            final String host = uri.getHost();
            if (host == null) return null;
            final String lowerHost = host.toLowerCase(Locale.ROOT);
            final String path = uri.getPath() != null ? uri.getPath() : "";

            if ("youtu.be".equals(lowerHost)) {
                return firstPathSegmentAsYoutubeId(path);
            }
            final boolean isYoutubeHost = "youtube.com".equals(lowerHost)
                    || lowerHost.endsWith(".youtube.com")
                    || "youtube-nocookie.com".equals(lowerHost)
                    || lowerHost.endsWith(".youtube-nocookie.com");
            if (!isYoutubeHost) return null;

            final String query = uri.getRawQuery();
            if (query != null && !query.isEmpty()) {
                for (String part : query.split("&")) {
                    final int eq = part.indexOf('=');
                    if (eq <= 0) continue;
                    final String key = part.substring(0, eq);
                    if ("v".equals(key)) {
                        final String candidate = sanitizeYoutubeId(part.substring(eq + 1));
                        if (candidate != null) return candidate;
                    }
                }
            }

            final String[] prefixes = new String[]{"/shorts/", "/live/", "/embed/", "/v/"};
            for (String prefix : prefixes) {
                if (path.startsWith(prefix)) {
                    return firstPathSegmentAsYoutubeId(path.substring(prefix.length()));
                }
            }
            return null;
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    @Nullable
    private static String firstPathSegmentAsYoutubeId(@NonNull String path) {
        int start = 0;
        while (start < path.length() && path.charAt(start) == '/') {
            start++;
        }
        if (start >= path.length()) return null;
        final int slash = path.indexOf('/', start);
        final String segment = slash >= 0 ? path.substring(start, slash) : path.substring(start);
        return sanitizeYoutubeId(segment);
    }

    @Nullable
    private static String extractFirstHttpUrlFromText(@Nullable String text) {
        if (text == null || text.isEmpty()) return null;
        final java.util.regex.Matcher matcher = FIRST_HTTP_URL_PATTERN.matcher(text);
        if (!matcher.find()) return null;
        String match = matcher.group();
        while (!match.isEmpty()) {
            final char last = match.charAt(match.length() - 1);
            if (last == ')' || last == ']' || last == '.' || last == ',' || last == ';' || last == '>' || last == '"') {
                match = match.substring(0, match.length() - 1);
            } else {
                break;
            }
        }
        return isSafeHttpUrl(match) ? match : null;
    }

    @Nullable
    private static String sanitizeYoutubeId(@Nullable String raw) {
        if (raw == null) return null;
        final String trimmed = raw.trim();
        return YOUTUBE_ID_PATTERN.matcher(trimmed).matches() ? trimmed : null;
    }

    @Nullable
    private static Long parsePositionMs(@Nullable Object startMs, @Nullable Object legacyPosition) {
        final Long primary = asNonNegativeLong(startMs);
        if (primary != null) return primary;
        return asNonNegativeLong(legacyPosition);
    }

    @Nullable
    private static Long asNonNegativeLong(@Nullable Object raw) {
        if (raw instanceof Number) {
            final long val = ((Number) raw).longValue();
            return val >= 0 ? val : null;
        }
        if (raw instanceof String) {
            final String s = ((String) raw).trim();
            if (s.isEmpty()) return null;
            try {
                final long val = Long.parseLong(s);
                return val >= 0 ? val : null;
            } catch (NumberFormatException ignored) {
                return null;
            }
        }
        return null;
    }

    @NonNull
    private static Map<String, String> parseHeaders(@NonNull Map<String, Object> extras) {
        final Map<String, String> out = new HashMap<>();
        collectHeaders(extras.get("headers"), out);
        collectHeaders(extras.get("http_headers"), out);
        return out;
    }

    private static void collectHeaders(@Nullable Object raw, @NonNull Map<String, String> out) {
        if (raw == null) return;
        if (raw instanceof String[]) {
            final String[] arr = (String[]) raw;
            for (int i = 0; i + 1 < arr.length; i += 2) {
                putSanitizedHeader(out, arr[i], arr[i + 1]);
            }
        } else if (raw instanceof List) {
            final List<?> list = (List<?>) raw;
            for (int i = 0; i + 1 < list.size(); i += 2) {
                final Object k = list.get(i);
                final Object v = list.get(i + 1);
                if (k instanceof String && v instanceof String) {
                    putSanitizedHeader(out, (String) k, (String) v);
                }
            }
        } else if (raw instanceof Map) {
            final Map<?, ?> map = (Map<?, ?>) raw;
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                if (entry.getKey() instanceof String && entry.getValue() instanceof String) {
                    putSanitizedHeader(out, (String) entry.getKey(), (String) entry.getValue());
                }
            }
        }
    }

    private static void putSanitizedHeader(
            @NonNull Map<String, String> out,
            @Nullable String rawKey,
            @Nullable String rawValue) {
        if (rawKey == null || rawValue == null) return;
        final String key = rawKey.trim();
        final String value = rawValue.trim();
        if (key.isEmpty() || value.isEmpty()) return;
        if (containsControlChars(key) || containsControlChars(value)) return;
        out.put(key, value);
    }

    private static boolean containsControlChars(@NonNull String s) {
        for (int i = 0; i < s.length(); i++) {
            final char c = s.charAt(i);
            if (c == '\r' || c == '\n' || c == '\0') return true;
        }
        return false;
    }

    @Nullable
    private static String asNonEmptyString(@Nullable Object raw) {
        if (raw == null) return null;
        final String s = raw instanceof CharSequence ? raw.toString() : null;
        if (s == null) return null;
        final String trimmed = s.trim();
        return trimmed.isEmpty() ? null : trimmed;
    }

    @Nullable
    private static String firstNonEmpty(@Nullable String... candidates) {
        for (String c : candidates) {
            if (c != null && !c.isEmpty()) return c;
        }
        return null;
    }
}
