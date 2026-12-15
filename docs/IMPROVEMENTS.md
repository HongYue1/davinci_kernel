# Nebula kernel for the Mi 9T: what is improved

Nebula is a Linux 4.14 kernel (OpenELA 4.14 LTS base with the Qualcomm vendor
code) for the Xiaomi Mi 9T / Redmi K20 (davinci, Snapdragon 730). It is built
for LineageOS, PixelOS, DerpFest and crDroid, with KernelSU and SUSFS. The aim
is more speed without paying for it in battery life.

Numbers below were measured on a Mi 9T running LineageOS unless noted.
"Opt-in" means the default build does not change behaviour; you turn it on.

The newest set (dm-verity priority, the shared-memory, fence, filesystem and
sysfs speedups, the f2fs discard and casefold fixes, the scheduler and idle
overhead cuts, the memory-latency governor change and the ThinLTO limit) was
measured together against the previous build, in a single short run: app
launch medians Settings -3.2%, Contacts -4.0%, Camera -1.4%, Documents
unchanged; janky frames 0.4% -> 0.1% (p90 frame time 19 ms in both); deep
idle time unchanged.

## CPU and scheduler

- **BORE scheduler fix.** BORE kept adding "burst time" to whole app groups
  (top-app, foreground, background), not only to tasks, so the longer the phone
  was up, the less CPU time apps got compared to system tasks. Now only tasks
  are scored.
- **BORE 5.1.0 as an alternative** (opt-in, build option `bore_variant=510`):
  the official BORE 5.1.0 behaviour next to the default port.
- **Faster frequency ramp.** The CPU load signal now reacts in 16 ms instead of
  32 ms (there is no WALT on these ROMs), so the CPU speeds up sooner when you
  touch the screen.
- **Tuned for the little cores.** The kernel is compiled for the Cortex-A55
  cores that run most kernel work instead of the two A76 cores. Small gains
  in a single measurement: app launch medians Settings 340 -> 333.5 ms,
  Contacts 52.5 -> 42 ms, Camera 280 -> 279 ms, Documents 353 -> 357.5 ms;
  scrolling jank unchanged.
- **Smaller, tighter code.** The link-time optimizer now uses the intended
  cross-file inlining limit: about 14% less kernel code, which fits the small
  A55 instruction caches better.
- **ARMv8.1 atomics (LSE)** for locks and counters on all eight cores.
- **Less overhead on every wakeup and idle entry**: a run-queue lock taken
  only for WALT (which is off) and a debug-only idle event log are skipped.
- **Memory-latency governor reads its CPU counters in parallel** instead of
  one blocking cross-CPU call per counter; that path was about 1.7% of kernel
  CPU time while scrolling.

## GPU and display

- **Display no longer keeps two cores awake.** The display driver held a
  latency vote on CPU0-1 while the screen was drawing, which kept both out of
  deep idle. With it gone, CPU0-1 reach deep idle 57-65% of the time under light
  redraw (was 0%), with no change in jank.
- **GPU latency vote relaxed** (1000 us instead of 67 us): CPU2-3 now reach
  deep idle too (CPU3 0% -> 65%). Together with the display change the little
  cluster spends 39% more time in deep idle, and Settings scrolling jank is
  unchanged (p90 19 ms).
- **GPU work queue at high priority**; a dead "pin the GPU interrupt to CPU3"
  hack is gone (the phone spreads that interrupt anyway).
- **GPU and display hot paths** from Sultan Alsawaf's kernels (crDroid and
  PixelOS already ship most of them): cheaper GPU command submission and
  display commits, and the GPU wakes when an app submits work instead of on
  every touch. GPU and display driver CPU time per frame is about 37% lower
  while scrolling.

## Memory and zram

- **Multi-generational LRU** (MGLRU) on LineageOS and crDroid (PixelOS and
  DerpFest ship their own).
- **zram**: LZ4 1.10 by default, 3 GiB, swap-in reads one page at a time
  (page-cluster 0) on every ROM. zstd is available if you want more
  compression (opt-in: `echo zstd > /sys/block/zram0/comp_algorithm` before
  zram is set up). Invalid zram size writes are rejected again.
- **LZ4 stack fix**: one LZ4 function put a 16 KB buffer on the 16 KB kernel
  stack; it now uses the caller's work memory.
- **Faster shared memory and fences** on LineageOS and DerpFest (PixelOS and
  crDroid already had these): ashmem drops its single global lock (it is the
  shared-memory path on these ROMs, about 600 regions open at once), and fence
  queries stop copying debug names (SurfaceFlinger does that every frame).

## Storage and filesystems

- **System reads verified at high priority.** dm-verity checks every block read
  from system, vendor and product; that work now runs on a high-priority
  queue, as in current Android kernels, which helps cold app launches.
- **Fewer f2fs checkpoints**: creating a directory no longer forces a full
  checkpoint on the next fsync (upstream fix; crDroid had it).
- **f2fs discard thread stops waking every 50 ms** once /data is more than 80%
  full with nothing to discard (upstream fix; PixelOS had it).
- **UFS storage wakes up faster**: the clock-ungate work after an idle gap runs
  at high priority on LineageOS and DerpFest, and the UFS power-QoS settings
  can now be tuned at runtime.
- **UFS power-QoS vote off by default** (LineageOS and DerpFest): each storage
  request used to keep all CPUs of the submitting cluster in shallow idle during
  the I/O and for 10 ms after it. With it off, read latency is unchanged and
  the big cores reach deep idle 88% of the time during heavy writes instead of
  24%.
  `echo 1 > /sys/devices/platform/soc/1d84000.ufshc/pm_qos_enable` restores
  it. PixelOS and crDroid replaced it with a lighter vote on one CPU.
- **Hardware CRC32** (ARMv8 instructions) for f2fs and ext4 metadata checksums.
- **Faster name lookups** on case-insensitive folders (exact match tried first,
  as in mainline) and cheaper ext4 extended-attribute caching.
- **SUSFS directory listing** no longer looks up every entry's inode for system
  processes, which it then ignores anyway.
- **Small sysfs and cgroup writes** (the power HAL makes many) no longer
  allocate memory.

## Networking

- **BBR3** is the default TCP congestion control, with **fq** as the default
  queue so BBR3 gets proper pacing (on Wi-Fi and mobile data). fq_codel and
  CAKE are built for anyone who wants them. The unused BBR2 is gone; plain
  cubic still works as a fallback.

## Battery and power

- **Wakelock blocker ships empty.** Its default list blocked Wi-Fi scan
  wakelocks (which delayed reconnects with the screen off) and two of its names
  matched nothing. It still works if you set your own list.
- **Less logging work**: Qualcomm IPC logging and SELinux AVC statistics are
  off; the charger no longer dumps a stack trace each time an app pauses
  charging.
- **Deep-sleep counters readable** (`/sys/power/system_sleep/stats`), for
  battery measurements.

## Security

- **SELinux stays enforcing**: runtime `setenforce 0` is off unless the build
  is made with the `selinux_develop` option (opt-in).
- **Fixed**: two Qualcomm DSP (adsprpc) use-after-free bugs on all ROMs; 25
  vendor security fixes PixelOS was missing (including CVE-2024-43047, Wi-Fi
  frame parsing, audio DSP, camera); four 2025 USB/HID fixes; a heap overflow
  in an unused Goodix touch debug tool, which is now off.
- The GPU driver's "process owns this handle" check is kept and described
  correctly (hardening; the real CVE-2021-1905 fix was already there).

## Build

- Every external input (KernelSU, SUSFS, toolchain, AnyKernel3 and others) is
  pinned to an exact version and bumped by a weekly job; the build fails on any
  error or on a requested option that did not make it into the config.
- The kernel's own patches apply exactly (no fuzzy matching) on all four ROMs.
- Builds are about a third faster (no debug info, ThinLTO and ccache caches);
  release zips come with SHA-256 checksums.
- The flashable zip warns about the wrong ROM, backs up your boot image to
  internal storage and verifies what it wrote.

## Tools

- **Torch strength tile** (`tools/torch-tile`, root): a Quick Settings tile
  that steps the flashlight through 50/150/300/500 mA; long-press gives a short
  1 A flash burst.
- **USB drive mode** (`tools/usb-drive`, root): share a disk or ISO image as
  a USB drive with adb still working; see [USB-DRIVE.md](USB-DRIVE.md).

## Considered and not included

- NEON LZ4 decompressor: measured 8% slower on the little cores.
- Kernel touch boost: the ROM's power HAL already boosts on touch and launch.
- Polly, `-fno-plt`: no effect on kernel code.
- AutoFDO profile-guided build: no CoreSight tracing on this phone; the
  sampling fallback needs a profiling build per ROM update.
- 1000 Hz timer: costs tick power on a phone; 300 Hz kept.
- Turning off RCU expedited grace periods: no fewer interrupts, screen on or off.
- Higher CPU minimum frequency: the ROM already sets efficient floors.
- GPU idle-timer change: no measurable effect.
- CAKE as default queue: fq is what BBR3 needs.
- A rewritten ION memory allocator (as in PixelOS): ported and builds, but not
  included until measurements show ION costs real CPU time.
- Silencing binder debug messages: about one line every few minutes.
- Panel refresh overclock: not wanted.

## How to verify on your phone

    uname -a                                             # Nebula version
    cat /proc/sys/net/ipv4/tcp_congestion_control        # bbr3
    tc qdisc show dev wlan0                              # fq
    grep -A2 'crc32c-arm64-ce' /proc/crypto              # hardware CRC32
    getenforce                                           # Enforcing
    cat /sys/block/zram0/comp_algorithm                  # [lz4] ... zstd
    cat /proc/sys/vm/page-cluster                        # 0
    su -c 'dmesg | grep -i "LSE atomic"'                 # LSE on all CPUs
    ls /dev/gtp_tools                                    # No such file
    cat /proc/sys/kernel/sched_bore                      # 1
