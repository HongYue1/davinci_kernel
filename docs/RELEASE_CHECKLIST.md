# Pre-release checklist (draft)

For the next Nebula release. Nothing is tagged or published without the
owner's go.

## 1. Source

- [ ] master is the tested tree: `git diff <tested int branch> master` is
      empty (the land branch carries the same tree with clean merge titles).
- [ ] Commit messages and docs since the last release carry no tracker
      references or internal names (read `git log <last release>..master --format=%B`).
- [ ] `scripts/sources.lock` refs are the ones the test image was built with.
- [ ] docs/IMPROVEMENTS.md and docs/RELEASE_NOTES.md match what landed (move
      items out of "Not in this draft yet" or drop them).

## 2. Build (CI)

- [ ] `test.yml` on master: all four ROM jobs green, artifacts present.
- [ ] Build logs: no new compiler warnings, no "applies with fuzz" warnings,
      config check "0 differ" on every ROM.
- [ ] Zip names and SHA256SUMS.txt look right; zip size close to the last one.

## 3. Device test (LineageOS, Mi 9T)

RAM-boot first (nothing written to the phone): extract the boot image from the
LineageOS zip and `fastboot boot boot.img`.

- [ ] Boots to the lock screen; `uname -a` shows the new build.
- [ ] `getenforce` Enforcing; KernelSU manager sees the kernel; su works; SUSFS
      and NoMount modules load.
- [ ] Wi-Fi (2.4 and 5 GHz), hotspot, mobile data, Bluetooth audio, calls,
      camera (photo + video), speaker and earpiece, fingerprint, NFC, GPS, USB
      MTP and adb, charging.
- [ ] `dmesg` has no BUG, WARNING, Oops or "underrun" after 10 min of use.
- [ ] Spot checks from IMPROVEMENTS "How to verify": bbr3, fq, mq-deadline,
      zram lz4/3 GiB, LSE, 32-bit vDSO.
- [ ] 30 min screen off: deep sleep reached (`/sys/power/system_sleep/stats`),
      no new kernel wakeup source at the top of the wakeup list.
- [ ] Same image twice: launch and scroll numbers not worse than the last
      release (ab kit, same app set).

## 4. Zip install test

- [ ] Flash the LineageOS zip from recovery: ROM check silent on LineageOS,
      boot backup written to `/sdcard/Nebula/`, "Boot partition verified".
- [ ] Reboot: same checks as in 3 (short form).
- [ ] Rollback drill: from recovery
      `dd if=/sdcard/Nebula/boot-backup-<date>.img of=/dev/block/bootdevice/by-name/boot`,
      reboot to the previous kernel, then flash the new zip again.
- [ ] Other ROMs: at least a boot test if a device is available; otherwise
      say "built, not device-tested" in the notes.

## 5. Release

- [ ] Owner's go.
- [ ] `normal.yml` on master (creates the `nebula-<run id>` tag, the release
      with zips and SHA256SUMS, the Telegram post); paste RELEASE_NOTES.md into
      the release text below the generated version lines.
- [ ] Download one zip from the release page and compare its SHA-256.

## 6. Rollback plan

- Users: the zip keeps the last two boot images in `/sdcard/Nebula/`; the
  ROM's own boot image also restores the stock kernel.
- Release: mark the release as pre-release or delete it and its tag; re-run
  `normal.yml` on the previous master commit if a replacement is needed.
- Source: revert the offending merge on master (one merge per change), CI, new
  release.
