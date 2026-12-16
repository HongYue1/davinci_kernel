package io.nebula.torchtile;

import android.content.Context;
import android.content.SharedPreferences;

import java.io.BufferedReader;
import java.io.InputStreamReader;

/**
 * Torch control through the qpnp-flash-v2 sysfs nodes (pm6150l on davinci):
 * led:torch_0/1 and led:flash_0/1 brightness = current in mA (clamped to
 * max_brightness), led:switch_2 (mask 3 = both LEDs; falls back to
 * switch_0/1) turns the selected nodes on. Every write goes through "su -c".
 */
final class Torch {
    /** Tap order; the entry after the last level is "off". */
    static final int[] LEVELS = {50, 150, 300, 500};
    /** Slider range; the kernel clamps to led:torch_0 max_brightness (500 on davinci). */
    static final int MAX_MA = 500;

    /** Emergency boost: flash current per LED, pulses, on/cool-down times. */
    static final int BOOST_MA = 1000;      // DT qcom,current-ma of flash_0/1 (max 1500)
    static final int BOOST_PULSES = 3;
    static final String BOOST_ON_S = "1";  // < PMIC safety timer (qcom,duration-ms 1280)
    static final String BOOST_COOL_S = "2"; // 33 % duty, lets the thermal derate recover

    private static final String PREFS = "torch";
    private static final String KEY_INDEX = "index";
    private static final String KEY_ON = "on";
    private static final String KEY_MA = "ma";

    static volatile boolean busy;

    private static final String LEDS = "L=/sys/class/leds; "
            + "T=\"$L/led:torch_0 $L/led:torch_1\"; F=\"$L/led:flash_0 $L/led:flash_1\"; "
            + "if [ -e $L/led:switch_2 ]; then S=$L/led:switch_2; "
            + "else S=\"$L/led:switch_0 $L/led:switch_1\"; fi; "
            + "w() { x=$1; shift; for n in \"$@\"; do [ -e $n ] && echo $x > $n/brightness; done; }; "
            + "clamp() { m=$(cat $2/max_brightness 2>/dev/null); [ -n \"$m\" ] && [ $1 -gt $m ] && echo $m || echo $1; }; ";

    private Torch() {}

    static SharedPreferences prefs(Context c) {
        return c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    static int index(Context c) {
        int i = prefs(c).getInt(KEY_INDEX, 2);
        return (i >= 0 && i < LEVELS.length) ? i : 2;
    }

    static boolean isOn(Context c) {
        return prefs(c).getBoolean(KEY_ON, false);
    }

    static int appliedMa(Context c) {
        return prefs(c).getInt(KEY_MA, LEVELS[index(c)]);
    }

    /** Torch on at LEVELS[index], clamped by the kernel's max. Returns mA, or -1 (no root). */
    static int on(Context c, int index) {
        int want = LEVELS[index];
        int ma = parse(su(LEDS + torchOn(want) + "echo $v"));
        prefs(c).edit().putInt(KEY_INDEX, index).putBoolean(KEY_ON, ma > 0)
                .putInt(KEY_MA, ma > 0 ? ma : want).apply();
        return ma;
    }

    /** Slider: torch at ma (clamped by the kernel), 0 = off. Returns the applied mA. */
    static int setMa(Context c, int ma) {
        if (ma <= 0) { off(c); return 0; }
        int got = parse(su(LEDS + torchOn(ma) + "echo $v"));
        prefs(c).edit().putBoolean(KEY_ON, got > 0).putInt(KEY_MA, got > 0 ? got : ma).apply();
        return got;
    }

    static void off(Context c) {
        su(LEDS + KILL_BOOST + "w 0 $S; w 0 $T; w 0 $F; echo 0");
        prefs(c).edit().putBoolean(KEY_ON, false).apply();
    }

    /** A running burst script records its pid here, so Off can stop it mid-pulse. */
    private static final String PID = "/data/local/tmp/torchtile_boost.pid";
    private static final String KILL_BOOST =
            "[ -f " + PID + " ] && kill $(cat " + PID + ") 2>/dev/null; rm -f " + PID + "; ";

    /**
     * BOOST_PULSES flash pulses at BOOST_MA, each shorter than the PMIC
     * safety timer and followed by a cool-down; flash and torch nodes are
     * never on together. Afterwards the torch goes back to what it was before
     * the burst (off, or on at the same current). Runs as one shell script so
     * app scheduling can't stretch a pulse; off() can kill it.
     */
    static int boost(Context c) {
        final boolean wasOn = isOn(c);
        final int was = appliedMa(c);
        String restore = wasOn ? torchOn(was) + "echo $v" : "w 0 $S; w 0 $T; echo 0";
        int ma = parse(su(LEDS + KILL_BOOST + "echo $$ > " + PID + "; "
                + "w 0 $S; w 0 $T; "
                + "b=$(clamp " + BOOST_MA + " $L/led:flash_0); "
                + "i=0; while [ $i -lt " + BOOST_PULSES + " ]; do "
                + "w $b $F; w 1 $S; sleep " + BOOST_ON_S + "; w 0 $S; w 0 $F; "
                + "i=$((i+1)); [ $i -lt " + BOOST_PULSES + " ] && sleep " + BOOST_COOL_S + "; done; "
                + "rm -f " + PID + "; " + restore));
        prefs(c).edit().putBoolean(KEY_ON, ma > 0).putInt(KEY_MA, ma > 0 ? ma : was).apply();
        return ma;
    }

    private static String torchOn(int want) {
        // qpnp-flash-v2 applies a new torch current only on a switch off->on edge
        return "w 0 $S; w 0 $F; v=$(clamp " + want + " $L/led:torch_0); w $v $T; w 1 $S; ";
    }

    private static int parse(String s) {
        try {
            return Integer.parseInt(s.trim());
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    private static String su(String script) {
        Process p = null;
        try {
            p = Runtime.getRuntime().exec(new String[] {"su", "-c", script});
            String last = "";
            try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
                String line;
                while ((line = r.readLine()) != null) if (!line.trim().isEmpty()) last = line;
            }
            p.waitFor();
            return last;
        } catch (Exception e) {
            return "";
        } finally {
            if (p != null) p.destroy();
        }
    }
}
