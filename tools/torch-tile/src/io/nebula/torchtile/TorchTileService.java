package io.nebula.torchtile;

import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

/** Tap: 50 -> 150 -> 300 -> 500 mA -> off. Long-press (SliderActivity): current slider + flash burst. */
public class TorchTileService extends TileService {
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override
    public void onStartListening() {
        if (Torch.busy) {
            render(Tile.STATE_ACTIVE, "Boost");
        } else {
            boolean on = Torch.isOn(this);
            render(on ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE,
                    on ? Torch.appliedMa(this) + " mA" : "Off");
        }
    }

    @Override
    public void onClick() {
        if (Torch.busy) return;
        final boolean on = Torch.isOn(this);
        final int next = on ? Torch.index(this) + 1 : 0;
        Torch.busy = true;
        if (next >= Torch.LEVELS.length) {
            render(Tile.STATE_INACTIVE, "Off");
            new Thread(() -> {
                Torch.off(this);
                Torch.busy = false;
                main.post(this::onStartListening);
            }, "torch").start();
            return;
        }
        render(Tile.STATE_ACTIVE, Torch.LEVELS[next] + " mA");
        new Thread(() -> {
            Torch.on(this, next);
            Torch.busy = false;
            main.post(this::onStartListening);
        }, "torch").start();
    }

    private void render(int state, String subtitle) {
        Tile t = getQsTile();
        if (t == null) return;
        t.setState(state);
        t.setSubtitle(subtitle);
        t.updateTile();
    }
}
