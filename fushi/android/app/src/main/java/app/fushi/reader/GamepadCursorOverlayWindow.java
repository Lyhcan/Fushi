package app.fushi.reader;

import android.app.Activity;
import android.graphics.PixelFormat;
import android.os.Build;
import android.os.IBinder;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;

/**
 * Isolated zero-permission {@link WindowManager.LayoutParams#TYPE_APPLICATION_PANEL}
 * sub-window that renders {@link GamepadCursorView} completely outside Flutter's
 * {@code ImageReader} overlay surface and Hybrid Composition WebViews.
 *
 * <p>Pure-Java {@link LifecycleCore} and {@link #computeCoords} are isolated from
 * Android view classes so token safety, PiP, Multi-Window, coordinate alignment,
 * and idempotent teardown are directly unit-testable on the JVM.
 */
public final class GamepadCursorOverlayWindow {
    private static final String TAG = "fushi-gamepad-cursor";

    /** Computed screen-space aligned cursor translation and DecorView touch point. */
    static final class ScreenCoords {
        final float screenX;
        final float screenY;
        final float translationX;
        final float translationY;
        final float decorTouchX;
        final float decorTouchY;

        ScreenCoords(
                float screenX,
                float screenY,
                float translationX,
                float translationY,
                float decorTouchX,
                float decorTouchY) {
            this.screenX = screenX;
            this.screenY = screenY;
            this.translationX = translationX;
            this.translationY = translationY;
            this.decorTouchX = decorTouchX;
            this.decorTouchY = decorTouchY;
        }
    }

    /**
     * Converts Flutter logical coordinates to both the overlay sub-window
     * translation and the Activity {@code DecorView} touch coordinates using
     * {@code getLocationOnScreen} origins so portrait, landscape (left/right
     * camera cutout), edge-to-edge, and One UI Split Screen maintain 0 px drift.
     */
    static ScreenCoords computeCoords(
            float logicalX,
            float logicalY,
            float dpr,
            int flutterScreenX,
            int flutterScreenY,
            int decorScreenX,
            int decorScreenY,
            int overlayScreenX,
            int overlayScreenY,
            float halfCursorPx) {
        final float safeDpr = (dpr > 0f && Float.isFinite(dpr)) ? dpr : 1f;
        final float screenX = flutterScreenX + logicalX * safeDpr;
        final float screenY = flutterScreenY + logicalY * safeDpr;
        final float translationX = (screenX - overlayScreenX) - halfCursorPx;
        final float translationY = (screenY - overlayScreenY) - halfCursorPx;
        final float decorTouchX = screenX - decorScreenX;
        final float decorTouchY = screenY - decorScreenY;
        return new ScreenCoords(
                screenX, screenY, translationX, translationY, decorTouchX, decorTouchY);
    }

    /** Abstraction over Android WindowManager calls for JVM unit testing. */
    interface WindowBackend {
        boolean canAttach();
        boolean addWindow();
        void removeWindowImmediate();
        void setWindowVisible(boolean visible);
        void setActivelyMoving(boolean moving);
        void updateRefreshRateIfAttached();
    }

    /**
     * Pure-Java state machine guarding token attachment, PiP suppression,
     * configuration/detach teardown, and idempotent {@code removeViewImmediate}.
     */
    static final class LifecycleCore {
        private final WindowBackend backend;
        private boolean attached = false;
        private boolean visible = false;
        private boolean pendingShow = false;
        private boolean inPictureInPicture = false;
        private boolean destroyed = false;
        private boolean activelyMoving = false;

        LifecycleCore(WindowBackend backend) {
            this.backend = backend;
        }

        boolean isAttached() {
            return attached;
        }

        boolean isVisible() {
            return visible;
        }

        boolean isPendingShow() {
            return pendingShow;
        }

        boolean isInPictureInPicture() {
            return inPictureInPicture;
        }

        boolean isDestroyed() {
            return destroyed;
        }

        boolean isActivelyMoving() {
            return activelyMoving;
        }

        void show() {
            if (destroyed || inPictureInPicture) {
                pendingShow = false;
                return;
            }
            if (!attached) {
                if (!backend.canAttach()) {
                    pendingShow = true;
                    return;
                }
                if (!backend.addWindow()) {
                    pendingShow = false;
                    return;
                }
                attached = true;
            }
            pendingShow = false;
            if (!visible) {
                visible = true;
                backend.setWindowVisible(true);
            }
        }

        void hide() {
            pendingShow = false;
            setActivelyMoving(false);
            if (!visible) return;
            visible = false;
            if (attached) {
                backend.setWindowVisible(false);
            }
        }

        void setActivelyMoving(boolean moving) {
            final boolean effective = moving && visible && attached && !destroyed && !inPictureInPicture;
            if (this.activelyMoving == effective) return;
            this.activelyMoving = effective;
            backend.setActivelyMoving(effective);
        }

        void onActivityAttachedToWindow() {
            if (destroyed || inPictureInPicture) return;
            if (pendingShow && !attached && backend.canAttach()) {
                if (backend.addWindow()) {
                    attached = true;
                    pendingShow = false;
                    visible = true;
                    backend.setWindowVisible(true);
                }
            }
        }

        void onConfigurationChanged() {
            if (destroyed || !attached) return;
            backend.updateRefreshRateIfAttached();
        }

        void onPictureInPictureModeChanged(boolean inPiP) {
            this.inPictureInPicture = inPiP;
            if (inPiP) {
                hide();
            }
        }

        void onActivityDetachedFromWindow() {
            destroy();
        }

        void destroy() {
            if (destroyed) return;
            destroyed = true;
            pendingShow = false;
            if (activelyMoving) {
                activelyMoving = false;
                backend.setActivelyMoving(false);
            }
            visible = false;
            if (attached) {
                attached = false;
                backend.removeWindowImmediate();
            }
        }
    }

    private final Activity activity;
    private final WindowManager windowManager;
    private final FrameLayout rootContainer;
    private final GamepadCursorView cursorView;
    private final LifecycleCore lifecycle;

    private final int[] flutterLoc = new int[2];
    private final int[] decorLoc = new int[2];
    private final int[] overlayLoc = new int[2];
    private boolean geometryDirty = true;

    private float lastLogicalX = 0f;
    private float lastLogicalY = 0f;
    private float lastDpr = 0f;
    private boolean hasLastPosition = false;

    private View observedDecorView;
    private View observedFlutterView;
    private WindowManager.LayoutParams layoutParams;

    private final View.OnLayoutChangeListener layoutChangeListener =
            (v, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom) -> {
                geometryDirty = true;
                if (lifecycleIsVisibleAndHasPosition()) {
                    applyTranslation(lastLogicalX, lastLogicalY, lastDpr, /* refreshGeometry= */ true);
                }
            };

    public GamepadCursorOverlayWindow(Activity activity) {
        this.activity = activity;
        this.windowManager = activity != null ? activity.getWindowManager() : null;
        this.rootContainer = activity != null ? new FrameLayout(activity) : null;
        this.cursorView = activity != null ? new GamepadCursorView(activity) : null;
        if (this.rootContainer != null && this.cursorView != null) {
            rootContainer.setClipChildren(false);
            rootContainer.setClipToPadding(false);
            rootContainer.setFocusable(false);
            rootContainer.setFocusableInTouchMode(false);
            rootContainer.setClickable(false);
            rootContainer.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            rootContainer.setVisibility(View.GONE);
            final int size = cursorView.getBoxSizePx();
            rootContainer.addView(cursorView, new FrameLayout.LayoutParams(size, size));
            rootContainer.addOnLayoutChangeListener(layoutChangeListener);
        }
        this.lifecycle = new LifecycleCore(new WindowBackend() {
            @Override
            public boolean canAttach() {
                return GamepadCursorOverlayWindow.this.canAttach();
            }

            @Override
            public boolean addWindow() {
                return GamepadCursorOverlayWindow.this.addWindowInternal();
            }

            @Override
            public void removeWindowImmediate() {
                GamepadCursorOverlayWindow.this.removeWindowImmediateInternal();
            }

            @Override
            public void setWindowVisible(boolean visible) {
                if (rootContainer == null) return;
                rootContainer.setVisibility(visible ? View.VISIBLE : View.GONE);
                if (visible) {
                    geometryDirty = true;
                    if (hasLastPosition) {
                        applyTranslation(
                                lastLogicalX, lastLogicalY, lastDpr, /* refreshGeometry= */ true);
                    }
                }
            }

            @Override
            public void setActivelyMoving(boolean moving) {
                if (cursorView != null) {
                    cursorView.setActivelyMoving(moving);
                }
            }

            @Override
            public void updateRefreshRateIfAttached() {
                if (windowManager == null || rootContainer == null || layoutParams == null) return;
                try {
                    HighRefreshRate.applyToLayoutParams(layoutParams, windowManager);
                    windowManager.updateViewLayout(rootContainer, layoutParams);
                } catch (Exception e) {
                    Log.w(TAG, "updateViewLayout failed on config change", e);
                }
            }
        });
    }

    private boolean lifecycleIsVisibleAndHasPosition() {
        return lifecycle.isVisible() && hasLastPosition;
    }

    private View getDecorView() {
        return (activity != null && activity.getWindow() != null)
                ? activity.getWindow().getDecorView()
                : null;
    }

    private View getFlutterView() {
        return activity != null ? activity.findViewById(MainActivity.FLUTTER_VIEW_ID) : null;
    }

    private boolean canAttach() {
        if (activity == null || windowManager == null || rootContainer == null) return false;
        if (activity.isFinishing() || activity.isDestroyed()) return false;
        final View decor = getDecorView();
        if (decor == null || !decor.isAttachedToWindow()) return false;
        final IBinder token = decor.getWindowToken();
        return token != null;
    }

    private boolean addWindowInternal() {
        final View decor = getDecorView();
        if (decor == null || windowManager == null || rootContainer == null) return false;
        final IBinder token = decor.getWindowToken();
        if (token == null || !decor.isAttachedToWindow()) return false;

        final WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_PANEL,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                        | WindowManager.LayoutParams.FLAG_LAYOUT_INSET_DECOR
                        | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                PixelFormat.TRANSLUCENT);
        lp.gravity = Gravity.TOP | Gravity.START;
        lp.x = 0;
        lp.y = 0;
        lp.token = token;
        lp.setTitle("FushiGamepadCursor");
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            lp.layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
            lp.setFitInsetsTypes(0);
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lp.layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        }
        HighRefreshRate.applyToLayoutParams(lp, windowManager);

        try {
            windowManager.addView(rootContainer, lp);
            this.layoutParams = lp;
            attachLayoutListeners();
            geometryDirty = true;
            return true;
        } catch (WindowManager.BadTokenException | IllegalStateException | IllegalArgumentException e) {
            Log.w(TAG, "addView skipped due to invalid window token/state", e);
            return false;
        }
    }

    private void removeWindowImmediateInternal() {
        detachLayoutListeners();
        if (windowManager == null || rootContainer == null) return;
        try {
            windowManager.removeViewImmediate(rootContainer);
        } catch (Exception e) {
            Log.w(TAG, "removeViewImmediate ignored during teardown", e);
        }
        layoutParams = null;
    }

    private void attachLayoutListeners() {
        final View decor = getDecorView();
        if (observedDecorView != decor) {
            if (observedDecorView != null) {
                observedDecorView.removeOnLayoutChangeListener(layoutChangeListener);
            }
            observedDecorView = decor;
            if (decor != null) {
                decor.addOnLayoutChangeListener(layoutChangeListener);
            }
        }
        final View flutter = getFlutterView();
        if (observedFlutterView != flutter) {
            if (observedFlutterView != null) {
                observedFlutterView.removeOnLayoutChangeListener(layoutChangeListener);
            }
            observedFlutterView = flutter;
            if (flutter != null) {
                flutter.addOnLayoutChangeListener(layoutChangeListener);
            }
        }
    }

    private void detachLayoutListeners() {
        if (rootContainer != null) {
            rootContainer.removeOnLayoutChangeListener(layoutChangeListener);
        }
        if (observedDecorView != null) {
            observedDecorView.removeOnLayoutChangeListener(layoutChangeListener);
            observedDecorView = null;
        }
        if (observedFlutterView != null) {
            observedFlutterView.removeOnLayoutChangeListener(layoutChangeListener);
            observedFlutterView = null;
        }
    }

    private void refreshGeometryIfNeeded(boolean force) {
        if (!force && !geometryDirty) return;
        final View decor = getDecorView();
        final View flutter = getFlutterView();
        if (flutter != null) {
            flutter.getLocationOnScreen(flutterLoc);
        } else if (decor != null) {
            decor.getLocationOnScreen(flutterLoc);
        } else {
            flutterLoc[0] = 0;
            flutterLoc[1] = 0;
        }
        if (decor != null) {
            decor.getLocationOnScreen(decorLoc);
        } else {
            decorLoc[0] = 0;
            decorLoc[1] = 0;
        }
        if (rootContainer != null && lifecycle.isAttached()) {
            rootContainer.getLocationOnScreen(overlayLoc);
        } else {
            overlayLoc[0] = decorLoc[0];
            overlayLoc[1] = decorLoc[1];
        }
        geometryDirty = false;
    }

    private float resolveDisplayDensity() {
        final View flutter = getFlutterView();
        final View target = (flutter != null && flutter.getWidth() > 0 && flutter.getHeight() > 0)
                ? flutter
                : getDecorView();
        if (target != null && target.getResources() != null
                && target.getResources().getDisplayMetrics() != null) {
            return target.getResources().getDisplayMetrics().density;
        }
        if (activity != null && activity.getResources() != null
                && activity.getResources().getDisplayMetrics() != null) {
            return activity.getResources().getDisplayMetrics().density;
        }
        return 0f;
    }

    private float resolveEffectiveDpr(float dpr) {
        if (dpr > 0f && Float.isFinite(dpr)) {
            return dpr;
        }
        if (lastDpr > 0f && Float.isFinite(lastDpr)) {
            return lastDpr;
        }
        final float live = resolveDisplayDensity();
        return (live > 0f && Float.isFinite(live)) ? live : 1f;
    }

    public void showAt(float logicalX, float logicalY, float dpr) {
        lastLogicalX = logicalX;
        lastLogicalY = logicalY;
        lastDpr = resolveEffectiveDpr(dpr);
        hasLastPosition = true;
        lifecycle.show();
        if (lifecycle.isAttached() && lifecycle.isVisible()) {
            applyTranslation(logicalX, logicalY, lastDpr, /* refreshGeometry= */ geometryDirty);
        }
    }

    public void updatePosition(float logicalX, float logicalY, float dpr, boolean activelyMoving) {
        lastLogicalX = logicalX;
        lastLogicalY = logicalY;
        lastDpr = resolveEffectiveDpr(dpr);
        hasLastPosition = true;
        lifecycle.setActivelyMoving(activelyMoving);
        if (lifecycle.isAttached() && lifecycle.isVisible()) {
            applyTranslation(logicalX, logicalY, lastDpr, /* refreshGeometry= */ false);
        }
    }

    public void setActivelyMoving(boolean moving) {
        lifecycle.setActivelyMoving(moving);
    }

    public void hide() {
        lifecycle.hide();
    }

    public void setPressedVisual(boolean pressed) {
        if (cursorView != null) {
            cursorView.setPressedVisual(pressed);
        }
    }

    public void setStyle(GamepadCursorStyle style) {
        if (cursorView == null) return;
        if (cursorView.setStyle(style)) {
            final int size = cursorView.getBoxSizePx();
            final ViewGroup.LayoutParams lp = cursorView.getLayoutParams();
            if (lp != null && (lp.width != size || lp.height != size)) {
                lp.width = size;
                lp.height = size;
                cursorView.setLayoutParams(lp);
            }
            if (lifecycle.isAttached() && lifecycle.isVisible() && hasLastPosition) {
                applyTranslation(lastLogicalX, lastLogicalY, lastDpr, /* refreshGeometry= */ false);
            }
        }
    }

    private void applyTranslation(
            float logicalX, float logicalY, float dpr, boolean refreshGeometry) {
        if (cursorView == null) return;
        refreshGeometryIfNeeded(refreshGeometry);
        final ScreenCoords coords = computeCoords(
                logicalX,
                logicalY,
                dpr,
                flutterLoc[0],
                flutterLoc[1],
                decorLoc[0],
                decorLoc[1],
                overlayLoc[0],
                overlayLoc[1],
                cursorView.getHalfBoxSizePx());
        cursorView.setTranslationX(coords.translationX);
        cursorView.setTranslationY(coords.translationY);
    }

    /**
     * Resolves exact {@code DecorView}-relative touch coordinates from Flutter
     * logical coordinates using {@code getLocationOnScreen}.
     */
    public float[] resolveDecorTouchCoords(
            float logicalX, float logicalY, float dpr, boolean refreshGeometry) {
        refreshGeometryIfNeeded(refreshGeometry);
        final float half = cursorView != null ? cursorView.getHalfBoxSizePx() : 0f;
        final ScreenCoords coords = computeCoords(
                logicalX,
                logicalY,
                dpr,
                flutterLoc[0],
                flutterLoc[1],
                decorLoc[0],
                decorLoc[1],
                overlayLoc[0],
                overlayLoc[1],
                half);
        return new float[] { coords.decorTouchX, coords.decorTouchY };
    }

    static float[] computeViewportMetrics(
            int widthPx, int heightPx, float displayDensity, float fallbackDpr) {
        float dpr = (displayDensity > 0f && Float.isFinite(displayDensity))
                ? displayDensity
                : fallbackDpr;
        if (dpr <= 0f || !Float.isFinite(dpr)) {
            dpr = 1f;
        }
        if (widthPx <= 0 || heightPx <= 0) {
            return new float[] { 0f, 0f, dpr };
        }
        return new float[] { widthPx / dpr, heightPx / dpr, dpr };
    }

    /** Returns {@code [logicalWidth, logicalHeight, dpr]} for the active FlutterView/DecorView. */
    public float[] getViewportMetrics(float fallbackDpr) {
        final View flutter = getFlutterView();
        final View target = (flutter != null && flutter.getWidth() > 0 && flutter.getHeight() > 0)
                ? flutter
                : getDecorView();
        final float displayDensity = resolveDisplayDensity();
        final int widthPx = target != null ? target.getWidth() : 0;
        final int heightPx = target != null ? target.getHeight() : 0;
        return computeViewportMetrics(widthPx, heightPx, displayDensity, fallbackDpr);
    }

    public void onActivityAttachedToWindow() {
        lifecycle.onActivityAttachedToWindow();
        if (lifecycle.isAttached() && lifecycle.isVisible() && hasLastPosition) {
            applyTranslation(lastLogicalX, lastLogicalY, lastDpr, /* refreshGeometry= */ true);
        }
    }

    public void onConfigurationChanged() {
        geometryDirty = true;
        lifecycle.onConfigurationChanged();
        if (lifecycle.isAttached() && lifecycle.isVisible() && hasLastPosition) {
            applyTranslation(lastLogicalX, lastLogicalY, lastDpr, /* refreshGeometry= */ true);
        }
    }

    public void onPictureInPictureModeChanged(boolean inPiP) {
        geometryDirty = true;
        lifecycle.onPictureInPictureModeChanged(inPiP);
    }

    public void onActivityDetachedFromWindow() {
        lifecycle.onActivityDetachedFromWindow();
    }

    public void destroy() {
        lifecycle.destroy();
    }
}
