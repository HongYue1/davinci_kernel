# Torch strength QS tile

Quick Settings tile for davinci (pm6150l flash LEDs, qpnp-flash-v2). Root needed.

- Tap: 50 -> 150 -> 300 -> 500 mA -> off. Currents are clamped at runtime to
  `/sys/class/leds/led:torch_0/max_brightness` (500 on davinci).
- With the stock torch already on, a tap just sets the new current.
- Long-press: a small panel with a 0-500 mA slider (applied live while dragging), Off, and the
  emergency burst button (launch needs STATUS_BAR_SERVICE, i.e. SystemUI; burst at most every 30 s).
- During a burst only Off works, and it stops the burst at once; afterwards the torch returns to
  its state before the burst (off stays off). The next burst is allowed after 30 s (shown).
- Every level change switches the LEDs off and on again: qpnp-flash-v2 only applies a new torch
  current on that edge. 3 flash pulses on both LEDs at 1000 mA
  (`led:flash_0/1`, DT default, clamped to max_brightness 1500), 1 s on
  (PMIC safety timer cuts at 1.28 s anyway) and 2 s cool-down (33 % duty), then
  back to the torch at the last level. Flash and torch nodes are never on
  together; the PMIC's own thermal derate and VPH droop protection stay active.
- Writes go through `su -c` (Magisk/KernelSU asks on first use); one shell
  script per action, so app scheduling can't stretch a pulse.

Build (no Gradle, no AndroidX, ~17 KB APK):
`ANDROID_SDK_ROOT=/path/to/sdk ./build.sh` (JDK 17+, platforms;android-34,
build-tools;34.0.0). Signed with `$KEYSTORE` (default `~/.android/debug.keystore`,
created if missing). The key is deliberately not in git: anyone holding it could
sign an update that inherits the root grant. Rebuilds with another key need an
uninstall first.

Install: `adb install -r torch-tile.apk`, then add "Torch" in the QS editor.
