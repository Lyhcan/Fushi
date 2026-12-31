package app.fushi.reader;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.Objects;

/**
 * Pure JVM state machine for {@link AiSubtitleKeepAliveService}.
 *
 * <p>Extracted from the Android {@link android.app.Service} subclass so
 * foreground start/stop races, Android 12+ start rejections, lock ordering,
 * notification cancel actions, and Android 15+ {@code onTimeout} transitions
 * are deterministically covered by JUnit tests.</p>
 */
final class AiSubtitleKeepAliveCoordinator {

    static final String DEFAULT_CANCEL_LABEL = "Cancel";

    static final class State {
        @NonNull final String title;
        @NonNull final String text;
        final int progress;
        @NonNull final String cancelLabel;

        State(@NonNull String title, @NonNull String text, int progress,
                @Nullable String cancelLabel) {
            this.title = title;
            this.text = text;
            this.progress = progress;
            this.cancelLabel = (cancelLabel == null || cancelLabel.trim().isEmpty())
                    ? DEFAULT_CANCEL_LABEL
                    : cancelLabel.trim();
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof State)) return false;
            State other = (State) o;
            return progress == other.progress
                    && title.equals(other.title)
                    && text.equals(other.text)
                    && cancelLabel.equals(other.cancelLabel);
        }

        @Override
        public int hashCode() {
            return Objects.hash(title, text, progress, cancelLabel);
        }
    }

    interface Host {
        boolean startForegroundService(@NonNull State state);

        void updateNotification(@NonNull State state);

        boolean enterForeground(@NonNull State state);

        void acquireLocks();

        void releaseLocks();

        void stopForegroundAndSelf();

        void notifyDartCancel();

        void notifyDartTimeout();
    }

    private final Host mHost;
    private boolean mRunning;
    private boolean mStartPending;
    private boolean mStopRequested;
    @Nullable private State mPendingState;

    AiSubtitleKeepAliveCoordinator(@NonNull Host host) {
        mHost = host;
    }

    boolean isRunning() {
        return mRunning;
    }

    boolean isStartPending() {
        return mStartPending;
    }

    boolean isStopRequested() {
        return mStopRequested;
    }

    void onUpdate(@NonNull State state) {
        mStopRequested = false;
        if (mRunning) {
            mHost.updateNotification(state);
            return;
        }
        mPendingState = state;
        if (mStartPending) {
            return;
        }
        if (mHost.startForegroundService(state)) {
            mStartPending = true;
        } else {
            mPendingState = null;
        }
    }

    void onStop() {
        mPendingState = null;
        if (mRunning) {
            stopNow();
            return;
        }
        if (mStartPending) {
            // Must wait for startForeground() in onStartCommand to avoid Android ANR/crash.
            mStopRequested = true;
        }
    }

    /**
     * Handles {@code onStartCommand}.
     *
     * @param isCancelAction true when triggered by the notification Cancel PendingIntent.
     * @param intentState state parsed from the intent (may be null on null intent).
     */
    void onStartCommand(boolean isCancelAction, @Nullable State intentState) {
        mStartPending = false;
        if (isCancelAction) {
            mPendingState = null;
            mStopRequested = false;
            mHost.notifyDartCancel();
            stopNow();
            return;
        }

        State effective = mPendingState != null ? mPendingState : intentState;
        mPendingState = null;
        if (effective == null) {
            effective = new State("", "", -1, DEFAULT_CANCEL_LABEL);
        }

        if (!mHost.enterForeground(effective)) {
            mRunning = false;
            mStopRequested = false;
            mHost.releaseLocks();
            mHost.stopForegroundAndSelf();
            return;
        }

        mRunning = true;
        mHost.acquireLocks();
        if (mStopRequested) {
            mStopRequested = false;
            stopNow();
        }
    }

    void onCancelAction() {
        mPendingState = null;
        mStopRequested = false;
        mHost.notifyDartCancel();
        if (mRunning || mStartPending) {
            stopNow();
        } else {
            mHost.releaseLocks();
            mHost.stopForegroundAndSelf();
        }
    }

    void onTimeout() {
        mPendingState = null;
        mStopRequested = false;
        mHost.notifyDartTimeout();
        stopNow();
    }

    void onDestroy() {
        mRunning = false;
        mStartPending = false;
        mStopRequested = false;
        mPendingState = null;
        mHost.releaseLocks();
    }

    private void stopNow() {
        mRunning = false;
        mHost.releaseLocks();
        mHost.stopForegroundAndSelf();
    }
}
