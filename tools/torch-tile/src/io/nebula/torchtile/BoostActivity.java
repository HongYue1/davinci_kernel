package io.nebula.torchtile;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.service.quicksettings.TileService;

/**
 * Opened by a long-press on the tile (QS_TILE_PREFERENCES): emergency flash
 * boost, no UI. It has to be exported for SystemUI; the manifest requires
 * STATUS_BAR_SERVICE (signature, held by SystemUI) so other apps can't fire
 * the flash with our root grant, and boosts are rate-limited.
 */
public class BoostActivity extends Activity {
    private static final String SYSTEMUI = "com.android.systemui";
    private static final long MIN_INTERVAL_MS = 30_000;
    private static long lastBoost = -MIN_INTERVAL_MS;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        final Context app = getApplicationContext();
        long now = SystemClock.elapsedRealtime();
        if (fromSystemUi() && !Torch.busy && now - lastBoost >= MIN_INTERVAL_MS) {
            lastBoost = now;
            Torch.busy = true;
            refresh(app);
            new Thread(() -> {
                Torch.boost(app);
                Torch.busy = false;
                refresh(app);
            }, "torch-boost").start();
        }
        finish();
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
