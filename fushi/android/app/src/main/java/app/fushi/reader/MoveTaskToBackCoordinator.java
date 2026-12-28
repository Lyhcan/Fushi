package app.fushi.reader;

/**
 * Coordinates Android's {@code moveTaskToBack(true)} with the actual
 * {@code onStop()} lifecycle boundary so Flutter can keep the paused video
 * frame (or dark launcher surface) intact for the entire {@code TO_BACK}
 * transition and tear down native playback / pop the route only once the
 * window is completely invisible.
 *
 * <p>Guarantees every pending {@link ResultCallback} is completed at most once:
 * <ul>
 *   <li>Immediate {@code false} when {@code moveTaskToBack} returns {@code false}
 *       or the activity is in multi-window mode (split-screen / freeform).</li>
 *   <li>{@code true} on {@link #onStop()} after a successful move request.</li>
 *   <li>{@code false} on {@link #onResume()} if {@link #onPause()} was already
 *       observed (user cancelled/returned before {@code onStop()}).</li>
 *   <li>{@code false} on {@link #onNewIntent()} or {@link #onDestroy()}.</li>
 *   <li>{@code false} for any superseded callback on re-entrant requests.</li>
 * </ul>
 */
public final class MoveTaskToBackCoordinator {
    /** Completes the Dart MethodChannel result with whether {@code onStop()} fired. */
    @FunctionalInterface
    public interface ResultCallback {
        void complete(boolean stopped);
    }

    /** Wraps {@code Activity.moveTaskToBack(true)} for pure JVM unit testing. */
    @FunctionalInterface
    public interface MoveAction {
        boolean moveTaskToBack();
    }

    private ResultCallback pending;
    private boolean sawPauseWhilePending;

    public void request(
            boolean inMultiWindow,
            MoveAction moveAction,
            ResultCallback callback) {
        if (pending != null) {
            completePending(false);
        }
        final boolean moved = moveAction.moveTaskToBack();
        if (!moved || inMultiWindow) {
            callback.complete(false);
            return;
        }
        pending = callback;
        sawPauseWhilePending = false;
    }

    public void onPause() {
        if (pending != null) {
            sawPauseWhilePending = true;
        }
    }

    public void onStop() {
        if (pending != null) {
            completePending(true);
        }
    }

    public void onResume() {
        if (pending != null && sawPauseWhilePending) {
            completePending(false);
        }
    }

    public void onNewIntent() {
        if (pending != null) {
            completePending(false);
        }
    }

    public void onDestroy() {
        if (pending != null) {
            completePending(false);
        }
    }

    public boolean hasPending() {
        return pending != null;
    }

    private void completePending(boolean stopped) {
        final ResultCallback callback = pending;
        pending = null;
        sawPauseWhilePending = false;
        if (callback != null) {
            callback.complete(stopped);
        }
    }
}
