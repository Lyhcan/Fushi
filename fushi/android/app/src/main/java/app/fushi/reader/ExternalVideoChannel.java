package app.fushi.reader;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.UriPermission;
import android.content.pm.PackageManager;
import android.content.pm.PathPermission;
import android.content.pm.PermissionInfo;
import android.content.pm.ProviderInfo;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.provider.OpenableColumns;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.content.IntentCompat;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import app.fushi.reader.constants.ChannelNames;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * Native bridge for external video intents arriving through
 * {@code .WatchInFushiShareAlias} or {@code .ExternalVideoViewAlias}.
 *
 * <p>Mirrors {@link OpenWithChannel}'s single-consumption and security contract:
 * <ul>
 *   <li>Ignores {@link Intent#FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY}.</li>
 *   <li>Every {@code content://} URI (both {@code data} and {@code stream_url}) MUST pass
 *       {@link OpenWithUriPolicy#decide} before any {@link ContentResolver} query or delivery
 *       to Dart (confused-deputy prevention, CWE-441 / BUG-4752).</li>
 *   <li>HTTP/YouTube intents are enqueued synchronously so cold-start polling never races.</li>
 * </ul>
 */
public final class ExternalVideoChannel {
    private static final String METHOD_TAKE = "takeIncomingExternalVideos";
    private static final String METHOD_HAS_PENDING = "hasPendingExternalVideo";
    private static final String METHOD_AVAILABLE = "incomingExternalVideoAvailable";
    private static final String METHOD_EMIT_PROGRESS = "emitPlaybackProgress";
    private static final String METHOD_DISPOSE_SYNC = "disposePlaybackSyncSession";

    private static final String EXTRA_PROGRESS_PENDING_INTENT = "progress_pending_intent";

    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final List<Map<String, Object>> READY = new ArrayList<>();
    private static final ExternalPlaybackSyncStore<PendingIntent> SYNC_STORE =
            new ExternalPlaybackSyncStore<>();
    private static int pendingWorkCount = 0;
    @Nullable private static Context appContext;
    @Nullable private static MethodChannel channel;

    private ExternalVideoChannel() {
    }

    public static void registerWith(@NonNull FlutterEngine engine, @NonNull Context context) {
        appContext = context.getApplicationContext();
        final MethodChannel ch = new MethodChannel(
                engine.getDartExecutor().getBinaryMessenger(), ChannelNames.EXTERNAL_VIDEO);
        ch.setMethodCallHandler((call, result) -> {
            if (METHOD_TAKE.equals(call.method)) {
                final boolean waitForWork;
                synchronized (READY) {
                    waitForWork = pendingWorkCount > 0;
                }
                if (!waitForWork) {
                    result.success(drainReady());
                } else {
                    // Wait for in-flight content:// policy checks so cold start never misses an intent.
                    EXECUTOR.execute(() -> {
                        final List<Map<String, Object>> taken = drainReady();
                        MAIN.post(() -> result.success(taken));
                    });
                }
            } else if (METHOD_HAS_PENDING.equals(call.method)) {
                final boolean pending;
                synchronized (READY) {
                    pending = !READY.isEmpty() || pendingWorkCount > 0;
                }
                result.success(pending);
            } else if (METHOD_EMIT_PROGRESS.equals(call.method)) {
                result.success(handleEmitProgress(call.arguments));
            } else if (METHOD_DISPOSE_SYNC.equals(call.method)) {
                handleDisposeSync(call.arguments);
                result.success(null);
            } else {
                result.notImplemented();
            }
        });
        channel = ch;
    }

    public static void detach() {
        channel = null;
    }

    @NonNull
    private static List<Map<String, Object>> drainReady() {
        synchronized (READY) {
            final List<Map<String, Object>> taken = new ArrayList<>(READY);
            READY.clear();
            return taken;
        }
    }

    /**
     * Claims an external video intent if it targets our share/view aliases or carries
     * a supported video/stream MIME type. Returns {@code true} when claimed.
     */
    public static boolean offer(@NonNull Activity activity, @Nullable Intent intent) {
        if (intent == null) return false;
        if ((intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return false;

        final ComponentName component = intent.getComponent();
        final String componentClass = component != null ? component.getClassName() : null;
        final Uri referrer = activity.getReferrer();
        final String referrerHost = referrer != null ? referrer.getHost() : null;

        final Context app = activity.getApplicationContext();
        appContext = app;
        final PendingIntent progressPendingIntent = readPendingIntentSafely(intent);

        final Map<String, Object> extrasMap = readExtrasSafely(intent);
        final Map<String, Object> parsed = ExternalVideoIntentParser.parse(
                intent.getAction(),
                componentClass,
                intent.getFlags(),
                intent.getDataString(),
                intent.getType(),
                extrasMap,
                referrerHost);
        if (parsed == null) return false;

        final String rawUrl = parsed.get("rawUrl") instanceof String
                ? (String) parsed.get("rawUrl")
                : null;
        final String streamUrl = parsed.get("streamUrl") instanceof String
                ? (String) parsed.get("streamUrl")
                : null;
        final boolean hasContentRaw = ExternalVideoIntentParser.isContentUri(rawUrl);
        final boolean hasContentStream = ExternalVideoIntentParser.isContentUri(streamUrl);

        if (!hasContentRaw && !hasContentStream) {
            registerSyncSessionIfEligible(parsed, progressPendingIntent);
            enqueueAndNotify(parsed);
            return true;
        }

        final int intentFlags = intent.getFlags();
        synchronized (READY) {
            pendingWorkCount++;
        }
        EXECUTOR.execute(() -> {
            try {
                if (hasContentRaw) {
                    final Uri rawUri = Uri.parse(rawUrl);
                    if (!mayReadOnBehalfOfSender(app, rawUri)) {
                        return;
                    }
                    enrichContentMetadata(app, rawUri, intentFlags, parsed);
                }
                if (hasContentStream) {
                    final Uri streamUri = Uri.parse(streamUrl);
                    if (!mayReadOnBehalfOfSender(app, streamUri)) {
                        parsed.remove("streamUrl");
                        if (!parsed.containsKey("rawUrl")
                                && !parsed.containsKey("canonicalUrl")
                                && !parsed.containsKey("youtubeVideoId")) {
                            return;
                        }
                    } else {
                        enrichContentMetadata(app, streamUri, intentFlags, parsed);
                    }
                }
                registerSyncSessionIfEligible(parsed, progressPendingIntent);
                enqueueAndNotify(parsed);
            } finally {
                synchronized (READY) {
                    if (pendingWorkCount > 0) pendingWorkCount--;
                }
            }
        });
        return true;
    }

    private static void registerSyncSessionIfEligible(
            @NonNull Map<String, Object> parsed,
            @Nullable PendingIntent progressPendingIntent) {
        if (progressPendingIntent == null) return;
        if (Boolean.TRUE.equals(parsed.get("invalidPayload"))) return;
        final String sessionId = asNonEmptyString(parsed.get("syncSessionId"));
        final String videoId = asNonEmptyString(parsed.get("youtubeVideoId"));
        if (sessionId == null || videoId == null) return;
        if (SYNC_STORE.register(sessionId, videoId, progressPendingIntent)) {
            parsed.put("hasProgressSync", Boolean.TRUE);
        }
    }

    private static boolean handleEmitProgress(@Nullable Object arguments) {
        if (!(arguments instanceof Map)) return false;
        final Map<?, ?> args = (Map<?, ?>) arguments;
        final String sessionId = asNonEmptyString(args.get("sessionId"));
        final String videoId = asNonEmptyString(args.get("videoId"));
        final String event = asNonEmptyString(args.get("event"));
        final long positionMs = asLong(args.get("positionMs"), 0L);
        final long durationMs = asLong(args.get("durationMs"), 0L);
        final long watchedMs = asLong(args.get("watchedMs"), 0L);
        final boolean completed = Boolean.TRUE.equals(args.get("completed"));
        final String canonicalUrl = asNonEmptyString(args.get("canonicalUrl"));
        final String title = asNonEmptyString(args.get("title"));
        final String channelName = asNonEmptyString(args.get("channel"));
        final String thumbnailUrl = asNonEmptyString(args.get("thumbnailUrl"));

        final ExternalPlaybackSyncStore.EmitResult emitResult = SYNC_STORE.emit(
                sessionId,
                videoId,
                positionMs,
                durationMs,
                completed,
                event,
                canonicalUrl,
                watchedMs,
                title,
                channelName,
                thumbnailUrl,
                ExternalVideoChannel::dispatchFillInIntent);
        return emitResult == ExternalPlaybackSyncStore.EmitResult.SENT;
    }

    @NonNull
    private static ExternalPlaybackSyncStore.SendOutcome dispatchFillInIntent(
            @NonNull PendingIntent pendingIntent,
            @NonNull ExternalPlaybackSyncStore.NormalizedPayload payload) {
        final Context ctx = appContext;
        if (ctx == null) {
            return ExternalPlaybackSyncStore.SendOutcome.FAILED;
        }
        // Completely clean fillInIntent (no component, package, action, or data URI)
        // so the caller's explicit target and data URI remain intact.
        final Intent fillIn = new Intent();
        fillIn.putExtra("video_id", payload.videoId);
        fillIn.putExtra("session_id", payload.sessionId);
        fillIn.putExtra("position_ms", payload.positionMs);
        fillIn.putExtra("duration_ms", payload.durationMs);
        fillIn.putExtra("watched_ratio", payload.watchedRatio);
        fillIn.putExtra("completed", payload.completed);
        fillIn.putExtra("event", payload.event);
        fillIn.putExtra("is_final", payload.isFinal);
        fillIn.putExtra("canonical_url", payload.canonicalUrl);
        fillIn.putExtra("watched_ms", payload.watchedMs);
        if (payload.title != null) {
            fillIn.putExtra("title", payload.title);
        }
        if (payload.channel != null) {
            fillIn.putExtra("channel", payload.channel);
        }
        if (payload.thumbnailUrl != null) {
            fillIn.putExtra("thumbnail_url", payload.thumbnailUrl);
        }
        try {
            pendingIntent.send(ctx, 0, fillIn);
            return ExternalPlaybackSyncStore.SendOutcome.SENT;
        } catch (PendingIntent.CanceledException e) {
            return ExternalPlaybackSyncStore.SendOutcome.CANCELED;
        } catch (SecurityException e) {
            android.util.Log.w("fushi-external-video", "progress sync permission denied: " + e);
            return ExternalPlaybackSyncStore.SendOutcome.FAILED;
        } catch (RuntimeException e) {
            android.util.Log.w("fushi-external-video", "progress sync send failed: " + e);
            return ExternalPlaybackSyncStore.SendOutcome.FAILED;
        }
    }

    private static void handleDisposeSync(@Nullable Object arguments) {
        if (arguments instanceof String) {
            SYNC_STORE.dispose((String) arguments);
        } else if (arguments instanceof Map) {
            final Map<?, ?> args = (Map<?, ?>) arguments;
            SYNC_STORE.dispose(asNonEmptyString(args.get("sessionId")));
        }
    }

    @Nullable
    private static PendingIntent readPendingIntentSafely(@NonNull Intent intent) {
        try {
            return IntentCompat.getParcelableExtra(
                    intent, EXTRA_PROGRESS_PENDING_INTENT, PendingIntent.class);
        } catch (RuntimeException ignored) {
            return null;
        }
    }

    @Nullable
    private static String asNonEmptyString(@Nullable Object raw) {
        if (!(raw instanceof CharSequence)) return null;
        final String trimmed = raw.toString().trim();
        return trimmed.isEmpty() ? null : trimmed;
    }

    private static long asLong(@Nullable Object raw, long fallback) {
        if (raw instanceof Number) {
            return ((Number) raw).longValue();
        }
        if (raw instanceof String) {
            try {
                return Long.parseLong(((String) raw).trim());
            } catch (NumberFormatException ignored) {
                return fallback;
            }
        }
        return fallback;
    }

    private static void enqueueAndNotify(@NonNull Map<String, Object> payload) {
        synchronized (READY) {
            READY.add(payload);
        }
        MAIN.post(() -> {
            final MethodChannel ch = channel;
            if (ch != null) ch.invokeMethod(METHOD_AVAILABLE, null);
        });
    }

    private static void enrichContentMetadata(
            @NonNull Context app,
            @NonNull Uri uri,
            int intentFlags,
            @NonNull Map<String, Object> payload) {
        final ContentResolver resolver = app.getContentResolver();
        boolean persistable = false;
        if ((intentFlags & Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION) != 0) {
            try {
                resolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
                persistable = true;
            } catch (SecurityException ignored) {
                persistable = false;
            }
        }
        if (persistable) {
            payload.put("hasPersistablePermission", Boolean.TRUE);
        }
        if (!payload.containsKey("title")) {
            final String name = queryDisplayName(resolver, uri);
            if (name != null && !name.isEmpty()) {
                payload.put("title", name);
            }
        }
        if (!payload.containsKey("mimeType")) {
            try {
                final String mime = resolver.getType(uri);
                if (mime != null && !mime.isEmpty()) {
                    payload.put("mimeType", mime);
                }
            } catch (RuntimeException ignored) {
                // Provider does not expose MIME type.
            }
        }
    }

    @NonNull
    private static Map<String, Object> readExtrasSafely(@NonNull Intent intent) {
        final Map<String, Object> out = new HashMap<>();
        try {
            final Bundle extras = intent.getExtras();
            if (extras == null) return out;
            for (String key : extras.keySet()) {
                // Keep progress_pending_intent strictly in Java memory; never serialize to Dart.
                if (EXTRA_PROGRESS_PENDING_INTENT.equals(key)) continue;
                try {
                    final Object value = extras.get(key);
                    if (value instanceof Bundle) {
                        out.put(key, bundleToMap((Bundle) value));
                    } else if (value != null) {
                        out.put(key, value);
                    }
                } catch (RuntimeException ignored) {
                    // Skip unreadable/custom parcelable extras safely.
                }
            }
        } catch (RuntimeException ignored) {
            // BadParcelableException from sender.
        }
        return out;
    }

    @NonNull
    private static Map<String, Object> bundleToMap(@NonNull Bundle bundle) {
        final Map<String, Object> map = new HashMap<>();
        for (String key : bundle.keySet()) {
            try {
                final Object value = bundle.get(key);
                if (value instanceof CharSequence) {
                    map.put(key, value.toString());
                } else if (value != null) {
                    map.put(key, value);
                }
            } catch (RuntimeException ignored) {
                // Ignore unreadable nested extra.
            }
        }
        return map;
    }

    /**
     * Checks whether Fushi may read a caller-supplied {@code content://} URI without
     * acting as a confused deputy (CWE-441 / BUG-4752). Always delegates to
     * {@link OpenWithUriPolicy#decide} and fails closed on any error.
     */
    private static boolean mayReadOnBehalfOfSender(@NonNull Context app, @NonNull Uri uri) {
        final OpenWithUriPolicy.Verdict verdict;
        try {
            verdict = OpenWithUriPolicy.decide(
                    app.getPackageName(),
                    OpenWithUriPolicy.bareAuthority(uri.getAuthority()),
                    providerFacts(app, uri),
                    selfHasPersistedGrant(app, uri),
                    permission -> selfHoldsPrivileged(app, permission));
        } catch (RuntimeException e) {
            android.util.Log.w("fushi-external-video",
                    "access check failed, refusing " + uri + ": " + e);
            return false;
        }
        if (verdict == OpenWithUriPolicy.Verdict.ALLOW) return true;
        android.util.Log.w("fushi-external-video", "refused " + uri + ": " + verdict);
        return false;
    }

    @Nullable
    private static OpenWithUriPolicy.ProviderFacts providerFacts(
            @NonNull Context app, @NonNull Uri uri) {
        final String bare = OpenWithUriPolicy.bareAuthority(uri.getAuthority());
        if (bare == null) return null;
        final ProviderInfo info = app.getPackageManager().resolveContentProvider(bare, 0);
        if (info == null) return null;
        final List<String> pathReadPermissions = new ArrayList<>();
        final String path = uri.getPath();
        if (info.pathPermissions != null && path != null) {
            for (PathPermission pp : info.pathPermissions) {
                if (pp != null && pp.getReadPermission() != null && pp.match(path)) {
                    pathReadPermissions.add(pp.getReadPermission());
                }
            }
        }
        return new OpenWithUriPolicy.ProviderFacts(
                info.packageName, info.exported, info.readPermission, pathReadPermissions);
    }

    private static boolean selfHasPersistedGrant(@NonNull Context app, @NonNull Uri uri) {
        final String target = uri.toString();
        for (UriPermission granted : app.getContentResolver().getPersistedUriPermissions()) {
            if (granted.isReadPermission()
                    && OpenWithUriPolicy.grantCovers(granted.getUri().toString(), target)) {
                return true;
            }
        }
        return false;
    }

    @SuppressWarnings("deprecation")
    private static boolean selfHoldsPrivileged(@NonNull Context app, @NonNull String permission) {
        if (app.checkPermission(permission, Process.myPid(), Process.myUid())
                != PackageManager.PERMISSION_GRANTED) {
            return false;
        }
        try {
            final PermissionInfo info = app.getPackageManager().getPermissionInfo(permission, 0);
            return (info.protectionLevel & PermissionInfo.PROTECTION_MASK_BASE)
                    != PermissionInfo.PROTECTION_NORMAL;
        } catch (PackageManager.NameNotFoundException e) {
            return true;
        }
    }

    @Nullable
    private static String queryDisplayName(@NonNull ContentResolver resolver, @NonNull Uri uri) {
        try (Cursor cursor = resolver.query(
                uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                final int idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (idx >= 0) {
                    final String name = cursor.getString(idx);
                    if (name != null && !name.isEmpty()) return name;
                }
            }
        } catch (RuntimeException ignored) {
            // Provider does not expose DISPLAY_NAME.
        }
        return uri.getLastPathSegment();
    }
}
