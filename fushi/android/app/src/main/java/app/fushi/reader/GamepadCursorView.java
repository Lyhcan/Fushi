package app.fushi.reader;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.Build;
import android.view.View;

/**
 * Tiny GPU-cached virtual cursor view rendered exclusively inside
 * {@link GamepadCursorOverlayWindow}'s isolated {@code TYPE_APPLICATION_PANEL}
 * sub-window.
 *
 * <p>Uses {@link View#LAYER_TYPE_HARDWARE} on itself ONLY (~144x144 px on a
 * 3x display vs. a 1440x3120 full-screen Flutter overlay ImageReader) so 120 Hz
 * movement only updates {@code translationX}/{@code translationY} with zero
 * {@link #onDraw(Canvas)} repaints and zero main-window/WebView composition.
 */
public final class GamepadCursorView extends View {
    private static final int OUTER_HALO_COLOR = 0x99000000;
    private static final int CENTER_HALO_COLOR = 0xB3000000;
    private static final int CENTER_DOT_COLOR = 0xFFFFFFFF;

    private final Paint haloPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ringPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint centerHaloPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint centerDotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    private GamepadCursorStyle style = GamepadCursorStyle.DEFAULT;
    private boolean pressedVisual = false;
    private boolean activelyMoving = false;
    private int boxSizePx;

    public GamepadCursorView(Context context) {
        super(context);
        setFocusable(false);
        setFocusableInTouchMode(false);
        setClickable(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            setDefaultFocusHighlightEnabled(false);
        }
        setLayerType(View.LAYER_TYPE_HARDWARE, null);

        haloPaint.setStyle(Paint.Style.STROKE);
        haloPaint.setColor(OUTER_HALO_COLOR);
        ringPaint.setStyle(Paint.Style.STROKE);
        fillPaint.setStyle(Paint.Style.FILL);
        centerHaloPaint.setStyle(Paint.Style.FILL);
        centerHaloPaint.setColor(CENTER_HALO_COLOR);
        centerDotPaint.setStyle(Paint.Style.FILL);
        centerDotPaint.setColor(CENTER_DOT_COLOR);

        boxSizePx = computeBoxSizePx();
        setAlpha(style.opacity);
    }

    public int getBoxSizePx() {
        return boxSizePx;
    }

    public float getHalfBoxSizePx() {
        return boxSizePx * 0.5f;
    }

    public GamepadCursorStyle getStyle() {
        return style;
    }

    public boolean setStyle(GamepadCursorStyle next) {
        final GamepadCursorStyle resolved = next != null ? next : GamepadCursorStyle.DEFAULT;
        if (this.style.equals(resolved)) return false;
        this.style = resolved;
        final int nextBoxPx = computeBoxSizePx();
        final boolean sizeChanged = nextBoxPx != this.boxSizePx;
        this.boxSizePx = nextBoxPx;
        setAlpha(resolved.opacity);
        if (sizeChanged) {
            requestLayout();
        }
        invalidate();
        return true;
    }

    public void setPressedVisual(boolean pressed) {
        if (this.pressedVisual == pressed) return;
        this.pressedVisual = pressed;
        invalidate();
    }

    /**
     * Votes for 120 Hz on LTPO displays (Android 15+ / API 35+) strictly while
     * the cursor is actively moving, releasing the vote the instant it stops or
     * hides so idle battery draw stays unaffected.
     */
    public void setActivelyMoving(boolean moving) {
        if (this.activelyMoving == moving) return;
        this.activelyMoving = moving;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            setRequestedFrameRate(moving
                    ? View.REQUESTED_FRAME_RATE_CATEGORY_HIGH
                    : View.REQUESTED_FRAME_RATE_CATEGORY_NO_PREFERENCE);
        }
    }

    private int computeBoxSizePx() {
        final float density = getResources().getDisplayMetrics().density;
        return Math.max(1, Math.round(style.sizeDp * density));
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        setMeasuredDimension(boxSizePx, boxSizePx);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        final float density = getResources().getDisplayMetrics().density;
        final float scale = density * (style.sizeDp / GamepadCursorStyle.DEFAULT_SIZE_DP);
        final float cx = getWidth() * 0.5f;
        final float cy = getHeight() * 0.5f;
        final boolean pressed = pressedVisual;

        final float outerRadius = (pressed ? 11.0f : 13.5f) * scale;
        final float innerRadius = (pressed ? 3.5f : 2.8f) * scale;

        haloPaint.setStrokeWidth((pressed ? 3.4f : 3.0f) * scale);
        canvas.drawCircle(cx, cy, outerRadius, haloPaint);

        ringPaint.setColor(pressed ? style.pressedColorArgb : style.colorArgb);
        ringPaint.setStrokeWidth(1.8f * scale);
        canvas.drawCircle(cx, cy, outerRadius, ringPaint);

        if (pressed) {
            fillPaint.setColor(style.pressedFillArgb);
            canvas.drawCircle(cx, cy, Math.max(0.5f, outerRadius - 1.0f * scale), fillPaint);
        }

        canvas.drawCircle(cx, cy, innerRadius + 1.1f * scale, centerHaloPaint);
        canvas.drawCircle(cx, cy, innerRadius, centerDotPaint);
    }
}
