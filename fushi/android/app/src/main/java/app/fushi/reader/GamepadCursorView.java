package app.fushi.reader;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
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
    private final Paint haloPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ringPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint centerHaloPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint centerDotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path pointerPath = new Path();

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
        haloPaint.setStrokeCap(Paint.Cap.ROUND);
        haloPaint.setStrokeJoin(Paint.Join.ROUND);
        ringPaint.setStyle(Paint.Style.STROKE);
        ringPaint.setStrokeCap(Paint.Cap.ROUND);
        ringPaint.setStrokeJoin(Paint.Join.ROUND);
        fillPaint.setStyle(Paint.Style.FILL);
        centerHaloPaint.setStyle(Paint.Style.FILL);
        centerDotPaint.setStyle(Paint.Style.FILL);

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
        if (style.clickFeedback) {
            invalidate();
        }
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
        final float scale = density * style.sizeScale;
        final float outlineScale = style.outlineScale;
        final float cx = getWidth() * 0.5f;
        final float cy = getHeight() * 0.5f;
        final boolean pressed = pressedVisual && style.clickFeedback;

        haloPaint.setColor(style.outlineColorArgb);
        ringPaint.setColor(pressed ? style.pressedColorArgb : style.colorArgb);
        fillPaint.setColor(pressed ? style.pressedColorArgb : style.colorArgb);
        centerHaloPaint.setColor(style.centerHaloColorArgb);
        centerDotPaint.setColor(style.centerDotColorArgb);

        switch (style.style) {
            case GamepadCursorStyle.STYLE_DOT:
                drawDot(canvas, cx, cy, scale, outlineScale, pressed);
                break;
            case GamepadCursorStyle.STYLE_POINTER:
                drawPointer(canvas, cx, cy, scale, outlineScale, pressed);
                break;
            case GamepadCursorStyle.STYLE_CROSSHAIR:
                drawCrosshair(canvas, cx, cy, scale, outlineScale, pressed);
                break;
            case GamepadCursorStyle.STYLE_RING_DOT:
            default:
                drawRingDot(canvas, cx, cy, scale, outlineScale, pressed);
                break;
        }
    }

    private void drawRingDot(
            Canvas canvas, float cx, float cy, float scale, float outlineScale, boolean pressed) {
        final float outerRadius = (pressed ? 11.0f : 13.5f) * scale;
        final float innerRadius = (pressed ? 3.5f : 2.8f) * scale;

        haloPaint.setStrokeWidth((pressed ? 3.4f : 3.0f) * outlineScale * scale);
        canvas.drawCircle(cx, cy, outerRadius, haloPaint);

        ringPaint.setStrokeWidth(1.8f * scale);
        canvas.drawCircle(cx, cy, outerRadius, ringPaint);

        if (pressed) {
            fillPaint.setColor(style.pressedFillArgb);
            canvas.drawCircle(cx, cy, Math.max(0.5f, outerRadius - 1.0f * scale), fillPaint);
        }

        canvas.drawCircle(cx, cy, innerRadius + 1.1f * outlineScale * scale, centerHaloPaint);
        canvas.drawCircle(cx, cy, innerRadius, centerDotPaint);
    }

    private void drawDot(
            Canvas canvas, float cx, float cy, float scale, float outlineScale, boolean pressed) {
        final float dotRadius = (pressed ? 7.2f : 6.0f) * scale;
        if (pressed) {
            fillPaint.setColor(style.pressedFillArgb);
            canvas.drawCircle(cx, cy, 10.5f * scale, fillPaint);
        }
        haloPaint.setStrokeWidth(2.6f * outlineScale * scale);
        canvas.drawCircle(cx, cy, dotRadius, haloPaint);

        fillPaint.setColor(pressed ? style.pressedColorArgb : style.colorArgb);
        canvas.drawCircle(cx, cy, dotRadius, fillPaint);

        canvas.drawCircle(cx, cy, 1.5f * scale, centerHaloPaint);
    }

    private void drawPointer(
            Canvas canvas, float cx, float cy, float scale, float outlineScale, boolean pressed) {
        final float pScale = scale * (pressed ? 0.90f : 1.0f);
        if (pressed) {
            fillPaint.setColor(style.pressedFillArgb);
            canvas.drawCircle(cx, cy, 6.5f * scale, fillPaint);
        }
        pointerPath.reset();
        pointerPath.moveTo(cx, cy);
        pointerPath.lineTo(cx, cy + 21.5f * pScale);
        pointerPath.lineTo(cx + 5.2f * pScale, cy + 16.8f * pScale);
        pointerPath.lineTo(cx + 8.6f * pScale, cy + 23.6f * pScale);
        pointerPath.lineTo(cx + 11.8f * pScale, cy + 22.1f * pScale);
        pointerPath.lineTo(cx + 8.4f * pScale, cy + 15.3f * pScale);
        pointerPath.lineTo(cx + 15.2f * pScale, cy + 14.8f * pScale);
        pointerPath.close();

        haloPaint.setStrokeWidth(2.8f * outlineScale * scale);
        canvas.drawPath(pointerPath, haloPaint);

        fillPaint.setColor(pressed ? style.pressedColorArgb : style.colorArgb);
        canvas.drawPath(pointerPath, fillPaint);
    }

    private void drawCrosshair(
            Canvas canvas, float cx, float cy, float scale, float outlineScale, boolean pressed) {
        final float gap = (pressed ? 3.2f : 4.2f) * scale;
        final float end = gap + (pressed ? 8.2f : 9.6f) * scale;
        final float dotRadius = (pressed ? 2.2f : 1.8f) * scale;

        if (pressed) {
            fillPaint.setColor(style.pressedFillArgb);
            canvas.drawCircle(cx, cy, 9.5f * scale, fillPaint);
        }

        haloPaint.setStrokeWidth(3.4f * outlineScale * scale);
        canvas.drawLine(cx, cy - gap, cx, cy - end, haloPaint);
        canvas.drawLine(cx, cy + gap, cx, cy + end, haloPaint);
        canvas.drawLine(cx - gap, cy, cx - end, cy, haloPaint);
        canvas.drawLine(cx + gap, cy, cx + end, cy, haloPaint);

        ringPaint.setStrokeWidth(1.8f * scale);
        canvas.drawLine(cx, cy - gap, cx, cy - end, ringPaint);
        canvas.drawLine(cx, cy + gap, cx, cy + end, ringPaint);
        canvas.drawLine(cx - gap, cy, cx - end, cy, ringPaint);
        canvas.drawLine(cx + gap, cy, cx + end, cy, ringPaint);

        canvas.drawCircle(cx, cy, dotRadius + 1.0f * outlineScale * scale, centerHaloPaint);
        canvas.drawCircle(cx, cy, dotRadius, centerDotPaint);
    }
}
