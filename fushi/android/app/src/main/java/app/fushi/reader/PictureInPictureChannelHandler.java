package app.fushi.reader;

import android.app.Activity;
import android.app.PendingIntent;
import android.app.PictureInPictureParams;
import android.app.RemoteAction;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.graphics.Rect;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.util.Rational;
import android.view.View;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import androidx.core.content.ContextCompat;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import app.fushi.reader.constants.ChannelNames;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * 系统画中画（Picture-in-Picture）的 Android 侧实现。
 *
 * <p>Dart 侧的唯一门面是 {@code lib/src/platform/mobile/android_picture_in_picture.dart}，
 * 方法名与参数名是跨语言契约的一部分，改这里必须同步改那边。
 *
 * <p>状态迁移、动作键裁剪与比例钳制收敛在纯 Java 的 {@link PictureInPictureStateMachine}，
 * 本类只负责 Android Framework 绑定、{@link PendingIntent} 广播收发与通道序列化。
 */
public final class PictureInPictureChannelHandler {
    private static final String METHOD_IS_SUPPORTED = "isSupported";
    private static final String METHOD_ENTER = "enter";
    private static final String METHOD_UPDATE = "update";
    private static final String METHOD_IS_ACTIVE = "isActive";
    private static final String METHOD_EXIT_TO_BACKGROUND_AUDIO = "exitToBackgroundAudio";
    /** Dart 侧接收方向的方法名（原生 → Dart）。 */
    private static final String METHOD_ON_CHANGED = "onChanged";
    /** Dart 侧接收方向：用户点了 PiP 窗口上的动作键，参数是动作的 wire 名。 */
    private static final String METHOD_ON_ACTION = "onAction";

    private static final String ARG_ASPECT_RATIO = "aspectRatio";
    private static final String ARG_PLAYING = "playing";
    private static final String ARG_PLAY_PAUSE_LABEL = "playPauseLabel";
    private static final String ARG_BACKGROUND_AUDIO_LABEL = "backgroundAudioLabel";
    private static final String ARG_HAS_NEXT = "hasNext";
    private static final String ARG_NEXT_LABEL = "nextLabel";
    private static final String ARG_AUTO_ENTER = "autoEnter";
    private static final String ARG_SOURCE_RECT_HINT = "sourceRectHint";

    private static final String KEY_ACTIVE = "active";
    private static final String KEY_DISMISSED = "dismissed";
    private static final String KEY_BACKGROUND_AUDIO = "backgroundAudio";

    /** Dart 侧 {@code PictureInPictureAction} 的枚举名。 */
    private static final String ACTION_WIRE_BACKGROUND_AUDIO = "backgroundAudio";
    private static final String ACTION_WIRE_PLAY_PAUSE = "playPause";
    private static final String ACTION_WIRE_NEXT = "next";

    /**
     * 广播 action 后缀；完整 action 是「包名 + 后缀」，这样并排安装的
     * 调试版 / 正式版（包名不同）不会互相收到对方的按键。
     */
    private static final String BROADCAST_PLAY_PAUSE_SUFFIX = ".action.PIP_PLAY_PAUSE";
    private static final String BROADCAST_BACKGROUND_AUDIO_SUFFIX = ".action.PIP_BACKGROUND_AUDIO";
    private static final String BROADCAST_NEXT_SUFFIX = ".action.PIP_NEXT";

    private static final int REQUEST_PLAY_PAUSE = 1;
    private static final int REQUEST_BACKGROUND_AUDIO = 2;
    private static final int REQUEST_NEXT = 3;

    @NonNull
    private final Activity activity;

    @NonNull
    private final PictureInPictureStateMachine stateMachine = new PictureInPictureStateMachine();

    /** Activity 销毁后置空，后续 invoke 全部退化成 no-op。 */
    @Nullable
    private MethodChannel channel;

    /** PiP 窗口动作键的接收器；非空 = 已注册（{@link #destroy()} 里注销）。 */
    @Nullable
    private BroadcastReceiver actionReceiver;

    // 缓存最近一次参数，供 API 26–30 onUserLeaveHint() 与 disableAutoEnterSync() 复用。
    @Nullable
    private Object lastAspectRatio;
    @Nullable
    private Boolean lastPlaying;
    @Nullable
    private String lastPlayPauseLabel;
    @Nullable
    private String lastBackgroundAudioLabel;
    private boolean lastHasNext;
    @Nullable
    private String lastNextLabel;
    @Nullable
    private PictureInPictureStateMachine.IntRect lastSourceRectHint;

    public PictureInPictureChannelHandler(@NonNull Activity activity) {
        this.activity = activity;
    }

    public void register(@NonNull FlutterEngine engine) {
        final MethodChannel created = new MethodChannel(
                engine.getDartExecutor().getBinaryMessenger(),
                ChannelNames.PICTURE_IN_PICTURE);
        created.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case METHOD_IS_SUPPORTED:
                    result.success(isSupported());
                    return;
                case METHOD_ENTER:
                    result.success(enter(
                            call.argument(ARG_ASPECT_RATIO),
                            call.argument(ARG_PLAYING),
                            call.argument(ARG_PLAY_PAUSE_LABEL),
                            call.argument(ARG_BACKGROUND_AUDIO_LABEL),
                            Boolean.TRUE.equals(call.argument(ARG_HAS_NEXT)),
                            call.argument(ARG_NEXT_LABEL),
                            Boolean.TRUE.equals(call.argument(ARG_AUTO_ENTER)),
                            call.argument(ARG_SOURCE_RECT_HINT)));
                    return;
                case METHOD_UPDATE:
                    update(
                            call.argument(ARG_ASPECT_RATIO),
                            call.argument(ARG_PLAYING),
                            call.argument(ARG_PLAY_PAUSE_LABEL),
                            call.argument(ARG_BACKGROUND_AUDIO_LABEL),
                            Boolean.TRUE.equals(call.argument(ARG_HAS_NEXT)),
                            call.argument(ARG_NEXT_LABEL),
                            Boolean.TRUE.equals(call.argument(ARG_AUTO_ENTER)),
                            call.argument(ARG_SOURCE_RECT_HINT));
                    result.success(null);
                    return;
                case METHOD_IS_ACTIVE:
                    result.success(isActive());
                    return;
                case METHOD_EXIT_TO_BACKGROUND_AUDIO:
                    result.success(exitToBackgroundAudio());
                    return;
                default:
                    result.notImplemented();
            }
        });
        channel = created;
        registerActionReceiver();
    }

    /**
     * 注册 PiP 动作键的接收器（幂等）。
     *
     * <p>{@link ContextCompat#RECEIVER_NOT_EXPORTED}：只收本 app 自己（含系统代本
     * app 触发的 {@link PendingIntent}）发来的广播；Android 14 起动态注册的接收器
     * 不声明导出性会直接抛 SecurityException。
     */
    private void registerActionReceiver() {
        if (actionReceiver != null) {
            return;
        }
        final IntentFilter filter = new IntentFilter();
        filter.addAction(broadcastAction(BROADCAST_PLAY_PAUSE_SUFFIX));
        filter.addAction(broadcastAction(BROADCAST_BACKGROUND_AUDIO_SUFFIX));
        filter.addAction(broadcastAction(BROADCAST_NEXT_SUFFIX));
        final BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                final MethodChannel current = channel;
                if (current == null || intent == null) {
                    return;
                }
                final String action = intent.getAction();
                if (action == null) {
                    return;
                }
                final String wireName;
                if (broadcastAction(BROADCAST_PLAY_PAUSE_SUFFIX).equals(action)) {
                    wireName = ACTION_WIRE_PLAY_PAUSE;
                } else if (broadcastAction(BROADCAST_BACKGROUND_AUDIO_SUFFIX).equals(action)) {
                    wireName = ACTION_WIRE_BACKGROUND_AUDIO;
                } else if (broadcastAction(BROADCAST_NEXT_SUFFIX).equals(action)) {
                    wireName = ACTION_WIRE_NEXT;
                } else {
                    return;
                }
                current.invokeMethod(METHOD_ON_ACTION, wireName);
            }
        };
        ContextCompat.registerReceiver(
                activity,
                receiver,
                filter,
                ContextCompat.RECEIVER_NOT_EXPORTED);
        actionReceiver = receiver;
    }

    @NonNull
    private String broadcastAction(@NonNull String suffix) {
        return activity.getPackageName() + suffix;
    }

    /** MainActivity 的 onDestroy 调用：断开 handler 并置空，防止对死引擎 invoke。 */
    public void destroy() {
        stateMachine.reset();
        if (actionReceiver != null) {
            activity.unregisterReceiver(actionReceiver);
            actionReceiver = null;
        }
        if (channel != null) {
            channel.setMethodCallHandler(null);
            channel = null;
        }
    }

    /**
     * 同步解除 Auto-PiP 武装：在 {@code MoveTaskToBackCoordinator.request()} 或
     * {@code moveTaskToBack(true)} 之前由 {@code MainActivity} 调用，杜绝按返回键
     * 退出外部视频时误触发系统 Auto-PiP。
     */
    public void disableAutoEnterSync() {
        final boolean wasArmed = stateMachine.disableAutoEnter();
        if (!wasArmed || Build.VERSION.SDK_INT < Build.VERSION_CODES.S
                || !isSupported() || isActive()) {
            return;
        }
        try {
            activity.setPictureInPictureParams(buildParams(
                    lastAspectRatio,
                    lastPlaying,
                    lastPlayPauseLabel,
                    lastBackgroundAudioLabel,
                    lastHasNext,
                    lastNextLabel,
                    false,
                    lastSourceRectHint));
        } catch (Throwable error) {
            android.util.Log.w("fushi-pip", "disableAutoEnterSync failed", error);
        }
    }

    /** API 26–30 的 Auto-PiP 回退入口（API 31+ 走 {@code setAutoEnterEnabled}）。 */
    public void onUserLeaveHint(boolean moveTaskToBackPending) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isSupported()) {
            return;
        }
        if (!stateMachine.shouldEnterOnUserLeaveHint(
                Build.VERSION.SDK_INT,
                moveTaskToBackPending,
                isActive(),
                activity.isFinishing(),
                activity.isChangingConfigurations())) {
            return;
        }
        try {
            activity.enterPictureInPictureMode(buildParams(
                    lastAspectRatio,
                    lastPlaying,
                    lastPlayPauseLabel,
                    lastBackgroundAudioLabel,
                    lastHasNext,
                    lastNextLabel,
                    false,
                    lastSourceRectHint));
        } catch (Throwable error) {
            android.util.Log.w("fushi-pip", "onUserLeaveHint enterPiP failed", error);
        }
    }

    public void onStart() {
        stateMachine.onStart();
    }

    /** 必须在 {@code super.onStop()} 之前调用，让 dismissed 事件先于 paused 到达 Dart。 */
    public void onStop() {
        emitEvent(stateMachine.onStop());
    }

    public void onResume() {
        emitEvent(stateMachine.onResume());
    }

    /** 新外部 Intent（如 Flow Tube）到达时清空未决 dismiss 并立刻解除 Auto-PiP。 */
    public void onNewIntent() {
        disableAutoEnterSync();
        emitEvent(stateMachine.onNewIntent());
    }

    /**
     * MainActivity 的 {@code onPictureInPictureModeChanged} 回调经状态机转发到 Dart。
     */
    public void notifyModeChanged(boolean inPictureInPicture) {
        emitEvent(stateMachine.onPictureInPictureModeChanged(inPictureInPicture));
    }

    private void emitEvent(@Nullable PictureInPictureStateMachine.ModeEvent event) {
        final MethodChannel current = channel;
        if (event == null || current == null) {
            return;
        }
        final Map<String, Object> payload = new HashMap<>(3);
        payload.put(KEY_ACTIVE, event.active);
        payload.put(KEY_DISMISSED, event.dismissed);
        payload.put(KEY_BACKGROUND_AUDIO, event.backgroundAudio);
        current.invokeMethod(METHOD_ON_CHANGED, payload);
    }

    private boolean exitToBackgroundAudio() {
        disableAutoEnterSync();
        stateMachine.markExitingToBackgroundAudio();
        final boolean moved = activity.moveTaskToBack(true);
        if (!moved) {
            stateMachine.cancelExitingToBackgroundAudio();
        }
        return moved;
    }

    /** 本机能否进 PiP（API 26 + 系统特性开关）。 */
    private boolean isSupported() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false;
        }
        final PackageManager packageManager = activity.getPackageManager();
        return packageManager != null
                && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE);
    }

    /** 当前是否已在 PiP 中。{@code isInPictureInPictureMode()} 自 API 24 起可用。 */
    private boolean isActive() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            return false;
        }
        try {
            return activity.isInPictureInPictureMode();
        } catch (Throwable error) {
            return false;
        }
    }

    private void cacheParams(
            @Nullable Object rawAspectRatio,
            @Nullable Boolean playing,
            @Nullable String playPauseLabel,
            @Nullable String backgroundAudioLabel,
            boolean hasNext,
            @Nullable String nextLabel,
            boolean autoEnter,
            @Nullable PictureInPictureStateMachine.IntRect sourceRectHint) {
        if (rawAspectRatio != null) {
            lastAspectRatio = rawAspectRatio;
        }
        lastPlaying = playing;
        lastPlayPauseLabel = playPauseLabel;
        lastBackgroundAudioLabel = backgroundAudioLabel;
        lastHasNext = hasNext;
        lastNextLabel = nextLabel;
        lastSourceRectHint = sourceRectHint;
        stateMachine.setAutoEnterArmed(autoEnter);
    }

    private boolean enter(
            @Nullable Object rawAspectRatio,
            @Nullable Boolean playing,
            @Nullable String playPauseLabel,
            @Nullable String backgroundAudioLabel,
            boolean hasNext,
            @Nullable String nextLabel,
            boolean autoEnter,
            @Nullable Object rawSourceRectHint) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isSupported()) {
            return false;
        }
        final PictureInPictureStateMachine.IntRect rect =
                PictureInPictureStateMachine.IntRect.parseRect(rawSourceRectHint);
        cacheParams(
                rawAspectRatio,
                playing,
                playPauseLabel,
                backgroundAudioLabel,
                hasNext,
                nextLabel,
                autoEnter,
                rect);
        try {
            return activity.enterPictureInPictureMode(buildParams(
                    rawAspectRatio,
                    playing,
                    playPauseLabel,
                    backgroundAudioLabel,
                    hasNext,
                    nextLabel,
                    autoEnter,
                    rect));
        } catch (Throwable error) {
            android.util.Log.w("fushi-pip", "enterPictureInPictureMode failed", error);
            return false;
        }
    }

    private void update(
            @Nullable Object rawAspectRatio,
            @Nullable Boolean playing,
            @Nullable String playPauseLabel,
            @Nullable String backgroundAudioLabel,
            boolean hasNext,
            @Nullable String nextLabel,
            boolean autoEnter,
            @Nullable Object rawSourceRectHint) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isSupported()) {
            return;
        }
        final PictureInPictureStateMachine.IntRect rect =
                PictureInPictureStateMachine.IntRect.parseRect(rawSourceRectHint);
        cacheParams(
                rawAspectRatio,
                playing,
                playPauseLabel,
                backgroundAudioLabel,
                hasNext,
                nextLabel,
                autoEnter,
                rect);
        try {
            activity.setPictureInPictureParams(buildParams(
                    rawAspectRatio,
                    playing,
                    playPauseLabel,
                    backgroundAudioLabel,
                    hasNext,
                    nextLabel,
                    autoEnter,
                    rect));
        } catch (Throwable error) {
            android.util.Log.w("fushi-pip", "setPictureInPictureParams failed", error);
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    @NonNull
    private PictureInPictureParams buildParams(
            @Nullable Object rawAspectRatio,
            @Nullable Boolean playing,
            @Nullable String playPauseLabel,
            @Nullable String backgroundAudioLabel,
            boolean hasNext,
            @Nullable String nextLabel,
            boolean autoEnter,
            @Nullable PictureInPictureStateMachine.IntRect sourceRectHint) {
        final PictureInPictureParams.Builder builder = new PictureInPictureParams.Builder();
        if (rawAspectRatio != null) {
            builder.setAspectRatio(toRational(asDouble(rawAspectRatio)));
        }
        final boolean includeBackgroundAudio =
                backgroundAudioLabel != null && !backgroundAudioLabel.isEmpty();
        final List<PictureInPictureStateMachine.ActionKind> selected =
                PictureInPictureStateMachine.selectActions(
                        activity.getMaxNumPictureInPictureActions(),
                        playing != null,
                        includeBackgroundAudio,
                        hasNext);
        if (selected.isEmpty()) {
            builder.setActions(Collections.<RemoteAction>emptyList());
        } else {
            final List<RemoteAction> actions = new ArrayList<>(selected.size());
            for (PictureInPictureStateMachine.ActionKind kind : selected) {
                switch (kind) {
                    case BACKGROUND_AUDIO:
                        actions.add(buildRemoteAction(
                                BROADCAST_BACKGROUND_AUDIO_SUFFIX,
                                REQUEST_BACKGROUND_AUDIO,
                                R.drawable.ic_pip_headphones,
                                backgroundAudioLabel));
                        break;
                    case PLAY_PAUSE:
                        actions.add(buildRemoteAction(
                                BROADCAST_PLAY_PAUSE_SUFFIX,
                                REQUEST_PLAY_PAUSE,
                                Boolean.TRUE.equals(playing)
                                        ? R.drawable.ic_pip_pause
                                        : R.drawable.ic_pip_play,
                                playPauseLabel));
                        break;
                    case NEXT:
                        actions.add(buildRemoteAction(
                                BROADCAST_NEXT_SUFFIX,
                                REQUEST_NEXT,
                                R.drawable.ic_pip_next,
                                nextLabel));
                        break;
                }
            }
            builder.setActions(actions);
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter);
            builder.setSeamlessResizeEnabled(true);
            if (sourceRectHint != null) {
                final Rect hint = new Rect(
                        sourceRectHint.left,
                        sourceRectHint.top,
                        sourceRectHint.right,
                        sourceRectHint.bottom);
                final View contentView = activity.findViewById(android.R.id.content);
                if (contentView != null) {
                    final int[] location = new int[2];
                    contentView.getLocationInWindow(location);
                    if (location[0] != 0 || location[1] != 0) {
                        hint.offset(location[0], location[1]);
                    }
                }
                builder.setSourceRectHint(hint);
            }
        }
        return builder.build();
    }

    @RequiresApi(Build.VERSION_CODES.O)
    @NonNull
    private RemoteAction buildRemoteAction(
            @NonNull String suffix,
            int requestCode,
            int iconResId,
            @Nullable String label) {
        final Intent intent = new Intent(broadcastAction(suffix))
                .setPackage(activity.getPackageName());
        final PendingIntent pendingIntent = PendingIntent.getBroadcast(
                activity,
                requestCode,
                intent,
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        final Icon icon = Icon.createWithResource(activity, iconResId);
        final String title = label == null ? "" : label;
        return new RemoteAction(icon, title, title, pendingIntent);
    }

    private static double asDouble(@Nullable Object raw) {
        if (raw instanceof Number) {
            return ((Number) raw).doubleValue();
        }
        return PictureInPictureStateMachine.DEFAULT_ASPECT_RATIO;
    }

    @NonNull
    static Rational toRational(double aspectRatio) {
        return new Rational(
                PictureInPictureStateMachine.toAspectNumerator(aspectRatio),
                PictureInPictureStateMachine.ASPECT_DENOMINATOR);
    }
}
