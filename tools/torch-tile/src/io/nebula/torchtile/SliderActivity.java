package io.nebula.torchtile;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.service.quicksettings.TileService;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;

/**
 * Opened by a long-press on the tile (QS_TILE_PREFERENCES): a slider for the
 * torch current (applied live while dragging), Off, and the 3-pulse flash
 * burst. Exported for SystemUI only: the manifest requires STATUS_BAR_SERVICE
 * (signature, held by SystemUI), so other apps can't drive the LEDs with our
 * root grant. Bursts are rate-limited.
 */
public class SliderActivity extends Activity implements SeekBar.OnSeekBarChangeListener {
    private static final String SYSTEMUI = "com.android.systemui";
    private static final long MIN_BOOST_INTERVAL_MS = 30_000;
    private static final int STEP_MA = 10;
    private static long lastBoost = -MIN_BOOST_INTERVAL_MS;

    private HandlerThread worker;
    private Handler bg;
    private volatile int pendingMa = -1;
    private TextView label;
    private SeekBar bar;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        if (!fromSystemUi()) { finish(); return; }
        worker = new HandlerThread("torch-slider");
        worker.start();
        bg = new Handler(worker.getLooper());
        final Context app = getApplicationContext();
        final int max = Torch.MAX_MA;

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        root.setPadding(pad, pad, pad, pad);

        label = new TextView(this);
        label.setTextSize(18);
        label.setGravity(Gravity.CENTER_HORIZONTAL);
        root.addView(label);

        bar = new SeekBar(this);
        bar.setMax(max / STEP_MA);
        int cur = Torch.isOn(app) ? Torch.appliedMa(app) : 0;
        bar.setProgress(cur / STEP_MA);
        show(cur);
        bar.setOnSeekBarChangeListener(this);
        root.addView(bar);

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        Button off = new Button(this);
        off.setText("Off");
        off.setOnClickListener(v -> { bar.setProgress(0); show(0); apply(app, 0); });
        Button burst = new Button(this);
        burst.setText("1 A burst");
        burst.setOnClickListener(v -> boost(app));
        row.addView(off, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        row.addView(burst, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        root.addView(row);

        setContentView(root);
        setFinishOnTouchOutside(true);
    }

    @Override public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
        if (!fromUser) return;
        int ma = p * STEP_MA;
        show(ma);
        apply(getApplicationContext(), ma);
    }
    @Override public void onStartTrackingTouch(SeekBar s) {}
    @Override public void onStopTrackingTouch(SeekBar s) { apply(getApplicationContext(), s.getProgress() * STEP_MA); }

    private void show(int ma) {
        label.setText(ma <= 0 ? "Torch off" : ("Torch " + ma + " mA"));
    }

    /** Coalesces drags: only the newest value is written, on one worker thread. */
    private void apply(Context app, int ma) {
        pendingMa = ma;
        bg.removeCallbacksAndMessages(null);
        bg.post(() -> {
            int m = pendingMa;
            if (m < 0) return;
            pendingMa = -1;
            Torch.setMa(app, m);
            refresh(app);
        });
    }

    private void boost(Context app) {
        long now = SystemClock.elapsedRealtime();
        if (Torch.busy || now - lastBoost < MIN_BOOST_INTERVAL_MS) return;
        lastBoost = now;
        Torch.busy = true;
        bg.post(() -> {
            Torch.boost(app);
            Torch.busy = false;
            refresh(app);
        });
    }

    @Override
    protected void onDestroy() {
        if (worker != null) worker.quitSafely();
        super.onDestroy();
    }

    /** Extra check: the system only reports the launcher if it opted in to share it. */
    private boolean fromSystemUi() {
        if (Build.VERSION.SDK_INT >= 34) {
            String p = getLaunchedFromPackage();
            return p == null || SYSTEMUI.equals(p);
        }
        return true;
    }

    private static void refresh(Context app) {
        TileService.requestListeningState(app, new ComponentName(app, TorchTileService.class));
    }
}
