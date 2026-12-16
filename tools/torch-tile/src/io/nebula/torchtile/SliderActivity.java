package io.nebula.torchtile;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.SystemClock;
import android.service.quicksettings.TileService;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.TextView;

/**
 * Opened by a long-press on the tile (QS_TILE_PREFERENCES): a slider for the
 * torch current (applied while dragging, at most every THROTTLE_MS), Off, and
 * the 3-pulse flash burst. Exported for SystemUI only: the manifest requires
 * STATUS_BAR_SERVICE (signature, held by SystemUI), so other apps can't drive
 * the LEDs with our root grant. Bursts are rate-limited and shown in the UI.
 */
public class SliderActivity extends Activity implements SeekBar.OnSeekBarChangeListener {
    private static final String SYSTEMUI = "com.android.systemui";
    private static final long MIN_BOOST_INTERVAL_MS = 30_000;
    private static final long THROTTLE_MS = 120;
    private static final int STEP_MA = 10;
    private static long lastBoost = -MIN_BOOST_INTERVAL_MS;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private HandlerThread worker;
    private Handler bg;
    private volatile int pendingMa = -1;
    private long lastApply;
    private boolean bursting;
    private TextView label;
    private SeekBar bar;
    private Button off;
    private Button burst;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        if (!fromSystemUi()) { finish(); return; }
        worker = new HandlerThread("torch-slider");
        worker.start();
        bg = new Handler(worker.getLooper());
        Context app = getApplicationContext();

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = (int) (20 * getResources().getDisplayMetrics().density);
        root.setPadding(pad, pad, pad, pad);

        label = new TextView(this);
        label.setTextSize(18);
        label.setGravity(Gravity.CENTER_HORIZONTAL);
        root.addView(label);

        bar = new SeekBar(this);
        bar.setMax(Torch.MAX_MA / STEP_MA);
        int cur = Torch.isOn(app) ? Torch.appliedMa(app) : 0;
        bar.setProgress(cur / STEP_MA);
        show(cur);
        bar.setOnSeekBarChangeListener(this);
        root.addView(bar);

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        off = new Button(this);
        off.setText("Off");
        off.setOnClickListener(v -> {
            bar.setProgress(0);
            show(0);
            if (bursting) {
                // stop the running burst right away (kills its script), on its own thread
                Context a = getApplicationContext();
                new Thread(() -> Torch.off(a), "torch-stop").start();
                return;
            }
            apply(0, true);
        });
        burst = new Button(this);
        burst.setOnClickListener(v -> boost());
        row.addView(off, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        row.addView(burst, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        root.addView(row);
        updateBurstButton();

        setContentView(root);
        setFinishOnTouchOutside(true);
    }

    @Override public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
        if (!fromUser) return;
        int ma = p * STEP_MA;
        show(ma);
        long now = SystemClock.elapsedRealtime();
        if (now - lastApply >= THROTTLE_MS) apply(ma, false);
        else pendingMa = ma;
    }
    @Override public void onStartTrackingTouch(SeekBar s) {}
    @Override public void onStopTrackingTouch(SeekBar s) { apply(s.getProgress() * STEP_MA, true); }

    private void show(int ma) {
        label.setText(ma <= 0 ? "Torch off" : ("Torch " + ma + " mA per LED"));
    }

    /** One worker thread; the newest value wins. */
    private void apply(int ma, boolean last) {
        if (bursting) return;
        lastApply = SystemClock.elapsedRealtime();
        pendingMa = ma;
        bg.removeCallbacksAndMessages(null);
        Context app = getApplicationContext();
        bg.post(() -> {
            int m = pendingMa;
            if (m < 0) return;
            pendingMa = -1;
            Torch.setMa(app, m);
            refresh(app);
        });
    }

    private void boost() {
        long now = SystemClock.elapsedRealtime();
        if (bursting || Torch.busy || now - lastBoost < MIN_BOOST_INTERVAL_MS) { updateBurstButton(); return; }
        lastBoost = now;
        bursting = true;
        Torch.busy = true;
        setControls(false);
        burst.setText("Burst...");
        Context app = getApplicationContext();
        bg.removeCallbacksAndMessages(null);
        bg.post(() -> {
            int ma = Torch.boost(app);
            Torch.busy = false;
            refresh(app);
            ui.post(() -> {
                bursting = false;
                setControls(true);
                int back = ma > 0 ? ma : 0;
                bar.setProgress(back / STEP_MA);
                show(back);
                updateBurstButton();
            });
        });
    }

    /** "1 A burst" when allowed, else a countdown until it is. */
    private void updateBurstButton() {
        if (burst == null || bursting) return;
        long left = MIN_BOOST_INTERVAL_MS - (SystemClock.elapsedRealtime() - lastBoost);
        if (left <= 0) { burst.setEnabled(true); burst.setText("1 A burst"); return; }
        burst.setEnabled(false);
        burst.setText("Burst in " + ((left + 999) / 1000) + " s");
        ui.postDelayed(this::updateBurstButton, 1000);
    }

    /** During a burst only Off stays usable (it stops the burst). */
    private void setControls(boolean on) {
        bar.setEnabled(on);
        burst.setEnabled(on);
    }

    @Override
    protected void onDestroy() {
        ui.removeCallbacksAndMessages(null);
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
