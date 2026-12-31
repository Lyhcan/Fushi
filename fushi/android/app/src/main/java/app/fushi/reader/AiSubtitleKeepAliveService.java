package app.fushi.reader;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;
import androidx.core.content.ContextCompat;

import app.fushi.reader.constants.ChannelNames;
import app.fushi.reader.constants.NotificationIds;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * Dedicated foreground service ({@code foregroundServiceType = dataSync}) that
 * keeps AI subtitle extraction/transcription alive while backgrounded or with
 * the screen off.
 *
 * <p>Uses a dedicated notification channel ({@link NotificationIds#CHANNEL_AI_SUBTITLES}),
 * ID ({@link NotificationIds#AI_SUBTITLES}), and plain progress notification
 * (no {@code MediaSession}/{@code MediaStyle}), so it coexists cleanly with
 * {@code AudioService} ({@code mediaPlayback}), {@code DownloadKeepAliveService},
 * and Android PiP.</p>
 *
 * <p>Dart counterpart: {@code AiSubtitleKeepAliveBridge} over
 * {@link ChannelNames#AI_SUBTITLES_KEEP_ALIVE}.</p>
 */
public final class AiSubtitleKeepAliveService extends Service {
    private static final String TAG = "FushiAiSubKeepAlive";

    private static final String ACTION_UPDATE =
            "app.fushi.reader.action.AI_SUBTITLE_KEEP_ALIVE_UPDATE";
    private static final String ACTION_CANCEL =
            "app.fushi.reader.action.AI_SUBTITLE_KEEP_ALIVE_CANCEL";

    private static final String EXTRA_TITLE = "title";
    private static final String EXTRA_TEXT = "text";
    private static final String EXTRA_PROGRESS = "progress";
    private static final String EXTRA_CANCEL_LABEL = "cancelLabel";

    private static final String METHOD_UPDATE = "update";
    private static final String METHOD_STOP = "stop";
    private static final String CALLBACK_CANCEL_REQUESTED = "onCancelRequested";
    private static final String CALLBACK_TIMEOUT = "onTimeout";

    private static final int REQUEST_CODE_OPEN = 0;
    private static final int REQUEST_CODE_CANCEL = 1;

    private static final Handler MAIN_HANDLER = new Handler(Looper.getMainLooper());

    @Nullable
    private static AiSubtitleKeepAliveService sInstance;

    @Nullable
    private static MethodChannel sChannel;

    @Nullable
    private static Context sAppContext;

    private static final AiSubtitleKeepAliveCoordinator sCoordinator =
            new AiSubtitleKeepAliveCoordinator(new AiSubtitleKeepAliveCoordinator.Host() {
                @Override
                public boolean startForegroundService(
                        @NonNull AiSubtitleKeepAliveCoordinator.State state) {
                    Context ctx = sAppContext;
                    if (ctx == null) return false;
                    Intent intent = new Intent(ctx, AiSubtitleKeepAliveService.class)
                            .setAction(ACTION_UPDATE)
                            .putExtra(EXTRA_TITLE, state.title)
                            .putExtra(EXTRA_TEXT, state.text)
                            .putExtra(EXTRA_PROGRESS, state.progress)
                            .putExtra(EXTRA_CANCEL_LABEL, state.cancelLabel);
                    try {
                        ContextCompat.startForegroundService(ctx, intent);
                        return true;
                    } catch (RuntimeException e) {
                        // Android 12+ ForegroundServiceStartNotAllowedException or background limits.
                        Log.w(TAG, "startForegroundService rejected: " + e);
                        return false;
                    }
                }

                @Override
                public void updateNotification(
                        @NonNull AiSubtitleKeepAliveCoordinator.State state) {
                    AiSubtitleKeepAliveService service = sInstance;
                    if (service != null) {
                        service.showState(state);
                    }
                }

                @Override
                public boolean enterForeground(
                        @NonNull AiSubtitleKeepAliveCoordinator.State state) {
                    AiSubtitleKeepAliveService service = sInstance;
                    return service != null && service.startForegroundInternal(state);
                }

                @Override
                public void acquireLocks() {
                    AiSubtitleKeepAliveService service = sInstance;
                    if (service != null) {
                        service.acquireLocksInternal();
                    }
                }

                @Override
                public void releaseLocks() {
                    AiSubtitleKeepAliveService service = sInstance;
                    if (service != null) {
                        service.releaseLocksInternal();
                    }
                }

                @Override
                public void stopForegroundAndSelf() {
                    AiSubtitleKeepAliveService service = sInstance;
                    if (service != null) {
                        service.stopNowInternal();
                    }
                }

                @Override
                public void notifyDartCancel() {
                    invokeDartCallback(CALLBACK_CANCEL_REQUESTED);
                }

                @Override
                public void notifyDartTimeout() {
                    invokeDartCallback(CALLBACK_TIMEOUT);
                }
            });

    @Nullable
    private DownloadKeepAliveLocks mLocks;

    // ── MethodChannel registration ──────────────────────────────────────────

    public static void registerWith(@NonNull FlutterEngine engine, @NonNull Context context) {
        sAppContext = context.getApplicationContext();
        MethodChannel channel = new MethodChannel(
                engine.getDartExecutor().getBinaryMessenger(),
                ChannelNames.AI_SUBTITLES_KEEP_ALIVE);
        sChannel = channel;
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case METHOD_UPDATE: {
                    String title = call.argument(EXTRA_TITLE);
                    String text = call.argument(EXTRA_TEXT);
                    Integer progress = call.argument(EXTRA_PROGRESS);
                    String cancelLabel = call.argument(EXTRA_CANCEL_LABEL);
                    sCoordinator.onUpdate(new AiSubtitleKeepAliveCoordinator.State(
                            title != null ? title : "",
                            text != null ? text : "",
                            progress != null ? progress : -1,
                            cancelLabel));
                    result.success(null);
                    return;
                }
                case METHOD_STOP:
                    sCoordinator.onStop();
                    result.success(null);
                    return;
                default:
                    result.notImplemented();
            }
        });
    }

    private static void invokeDartCallback(@NonNull String method) {
        MAIN_HANDLER.post(() -> {
            MethodChannel channel = sChannel;
            if (channel == null) return;
            try {
                channel.invokeMethod(method, null);
            } catch (RuntimeException e) {
                Log.w(TAG, "Failed to invoke Dart callback " + method + ": " + e);
            }
        });
    }

    // ── Service lifecycle ───────────────────────────────────────────────────

    @Override
    public int onStartCommand(@Nullable Intent intent, int flags, int startId) {
        sInstance = this;
        sAppContext = getApplicationContext();
        boolean isCancel = intent != null && ACTION_CANCEL.equals(intent.getAction());
        AiSubtitleKeepAliveCoordinator.State intentState = null;
        if (!isCancel && intent != null) {
            String title = intent.getStringExtra(EXTRA_TITLE);
            String text = intent.getStringExtra(EXTRA_TEXT);
            int progress = intent.getIntExtra(EXTRA_PROGRESS, -1);
            String cancelLabel = intent.getStringExtra(EXTRA_CANCEL_LABEL);
            intentState = new AiSubtitleKeepAliveCoordinator.State(
                    title != null ? title : "",
                    text != null ? text : "",
                    progress,
                    cancelLabel);
        }
        sCoordinator.onStartCommand(isCancel, intentState);
        return START_NOT_STICKY;
    }

    @Nullable
    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onDestroy() {
        releaseLocksInternal();
        if (sInstance == this) {
            sCoordinator.onDestroy();
            sInstance = null;
        }
        super.onDestroy();
    }

    /**
     * Android 15+ (API 35+, compileSdk 36): dataSync foreground service hit its
     * 6-hour time limit. Notify Dart to cancel and preserve partial cache, then
     * stop immediately to avoid ANR.
     */
    @Override
    public void onTimeout(int startId, int fgsType) {
        Log.w(TAG, "dataSync foreground time limit reached, notifying Dart and stopping");
        sCoordinator.onTimeout();
    }

    private boolean startForegroundInternal(
            @NonNull AiSubtitleKeepAliveCoordinator.State state) {
        createNotificationChannel();
        Notification notification = buildNotification(state);
        try {
            ServiceCompat.startForeground(
                    this,
                    NotificationIds.AI_SUBTITLES,
                    notification,
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                            ? ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                            : 0);
            return true;
        } catch (RuntimeException e) {
            // Android 12+ background start denial or Android 15 dataSync quota exhaustion.
            Log.w(TAG, "startForeground rejected: " + e);
            return false;
        }
    }

    private void acquireLocksInternal() {
        if (mLocks == null) {
            mLocks = DownloadKeepAliveLocks.create(this);
        }
        mLocks.acquire();
    }

    private void releaseLocksInternal() {
        if (mLocks != null) {
            mLocks.release();
        }
    }

    private void stopNowInternal() {
        releaseLocksInternal();
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    private void showState(@NonNull AiSubtitleKeepAliveCoordinator.State state) {
        NotificationManager manager = getSystemService(NotificationManager.class);
        if (manager == null) return;
        manager.notify(NotificationIds.AI_SUBTITLES, buildNotification(state));
    }

    // ── Notification ────────────────────────────────────────────────────────

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationManager manager = getSystemService(NotificationManager.class);
        if (manager == null) return;
        NotificationChannel channel = new NotificationChannel(
                NotificationIds.CHANNEL_AI_SUBTITLES,
                NotificationChannelNames.nameFor(
                        this, NotificationIds.CHANNEL_AI_SUBTITLES, "AI subtitles"),
                NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);
        channel.setSound(null, null);
        channel.enableVibration(false);
        manager.createNotificationChannel(channel);
    }

    @NonNull
    private Notification buildNotification(
            @NonNull AiSubtitleKeepAliveCoordinator.State state) {
        Intent open = new Intent(this, MainActivity.class)
                .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent contentIntent = PendingIntent.getActivity(
                this,
                REQUEST_CODE_OPEN,
                open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent cancel = new Intent(this, AiSubtitleKeepAliveService.class)
                .setAction(ACTION_CANCEL);
        PendingIntent cancelIntent = PendingIntent.getService(
                this,
                REQUEST_CODE_CANCEL,
                cancel,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        boolean determinate = state.progress >= 0 && state.progress <= 100;
        return new NotificationCompat.Builder(this, NotificationIds.CHANNEL_AI_SUBTITLES)
                .setSmallIcon(R.drawable.ic_stat_fushi)
                .setContentTitle(state.title)
                .setContentText(state.text)
                .setContentIntent(contentIntent)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setShowWhen(false)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setProgress(100, determinate ? state.progress : 0, !determinate)
                .addAction(0, state.cancelLabel, cancelIntent)
                .build();
    }
}
