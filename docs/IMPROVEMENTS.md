# Nebula kernel for the Mi 9T: what is improved

Nebula is a Linux 4.14 kernel (OpenELA 4.14 LTS base with the Qualcomm vendor
code) for the Xiaomi Mi 9T / Redmi K20 (davinci, Snapdragon 730). It is built
for LineageOS, PixelOS, DerpFest and crDroid, with KernelSU and SUSFS. The aim
is more speed without paying for it in battery life.

Numbers below were measured on a Mi 9T running LineageOS unless noted.
"Opt-in" means the default build does not change behaviour; you turn it on.

## Stock kernel vs Nebula release vs this build

One Mi 9T, LineageOS 23.2, USB power, same fixed screen brightness, every
kernel booted twice in the order stock, release, this build, this build,
release, stock. Each cell is the median of the two boot medians.
"Stock" is the kernel inside the LineageOS 23.2 build (2026-12-13), "release"
is the Nebula build of 2026-12-13.

| Test | Stock | Nebula release | This build | vs stock |
|---|---|---|---|---|
| Settings cold launch while another app writes | 1025 ms | 1050 ms | 640 ms | -38% |
| Camera cold launch while another app writes | 838 ms | 888 ms | 462 ms | -45% |
| Contacts cold launch while another app writes | 56.5 ms | 56.5 ms | 41 ms | -27% |
| Settings cold launch, idle phone | 495 ms | 484 ms | 470 ms | -5% |
| Camera cold launch, idle phone | 416 ms | 392 ms | 386 ms | -7% |
| Contacts cold launch, idle phone | 53 ms | 47 ms | 45.5 ms | -14% |
| Anonymous page fault, little core | 3528 ns | 3522 ns | 2745 ns* | -22% |
| Anonymous page fault, big core | 1762 ns | 1766 ns | 1620 ns* | -8% |
| Page faults, 8 processes at once (per fault) | 1100 ns | 1077 ns | 940 ns* | -15% |
| Little cores in deep idle (home screen) | 98.3% | 98.2% | 98.9% | +0.6 points |

\* The page-fault rows are from one boot of the shipped build (3 rounds,
spread under 2%): the table run had found that one tested change made
parallel page faults slower (1270 ns), so that change was dropped before
release and the shipped build re-measured. The launch rows did not change
with it (Settings under writes 623 ms on the re-run).
Frame pacing (scrolling jank) is equal on all three: p90 frame time 19 ms.

## Highlights

The biggest measured differences, each measured as this kernel with and
without that one change (where the "without" side is how the ROM's own
kernel behaves, e.g. cfq, UFS power-QoS on):

| Area | What changed | Measured |
|---|---|---|
| Storage | UFS on blk-mq with mq-deadline | Cold app launch while another app writes: Documents 1076 -> 865 ms, Settings 992 -> 842 ms; worst read stall 104 -> 41 ms |
| Storage | Writeback throttling (wbt) on top | Same test, wbt off vs on: Documents 845 -> 490 ms, Settings 734 -> 576 ms, Camera 620 -> 460 ms |
| Battery | UFS power-QoS vote off | Big cores in deep idle during heavy writes: 24% -> 88% |
| Battery | Display and GPU latency votes relaxed | Little cluster deep idle +39%; CPU0-1 0% -> 57-65% under light redraw |
| GPU/display | Sultan Alsawaf's hot paths | GPU and display driver CPU time per frame about -37% |
| Memory | No per-cgroup kernel memory accounting | Idle kernel CPU samples -36%; unreclaimable slab 259 -> 202 MB |
| Memory | Page faults skip the empty CMA list | Anonymous page fault 3630 -> 3031 ns on the little cores (-16.5%), -27% with 8 processes faulting at once |
| Code size | Intended ThinLTO inlining limit | About 14% less kernel code (fits the A55 instruction caches) |

Each line is its own A/B on the same phone and ROM; details are in the
sections below. Small changes are listed too, with their (small) numbers.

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
- **32-bit vDSO** on LineageOS, DerpFest and crDroid (PixelOS had it): 32-bit
  apps and media services read the clock in user space instead of making a
  system call each time; 64-bit processes also get CLOCK_BOOTTIME there.
- **Less overhead on every wakeup and idle entry**: a run-queue lock taken
  only for WALT (which is off) and a debug-only idle event log are skipped.
- **iowait boost cap that actually caps.** The 1.5 GHz cap on the I/O-wait
  boost was also used as the boost's scale, so the boost still reached the top
  frequency; it now stops at about 1.5 GHz.
- **Less work on every task switch and idle entry**: per-CPU run-queue
  statistics that only WALT and core_ctl read (both off) are no longer
  collected on every enqueue/dequeue; memory statistics are folded only when
  the tick really stops (upstream; PixelOS had it); a 1 us delay CAF added to
  mutex spinning is gone (Sultan Alsawaf removed it too); the MSM event
  timer, which has no user on this phone, no longer takes a global lock on
  every idle entry; GPIO and GPIO-interrupt register accesses (touch, NFC,
  I2C power-up) drop barriers they do not need (Sultan Alsawaf).
- **Faster PM QoS updates** (the GPU driver makes two per ioctl): Sultan
  Alsawaf's fast path instead of a full recompute under a global lock, and
  idle CPUs are woken with a cheap IPI when their latency limit changes.
- **Little cores known as Cortex-A55** (Kryo 4xx Silver, mainline lists):
  the A55 dirty-bit erratum 1024718 workaround is applied, and the six little
  cores no longer make a Spectre-v2 firmware call on every process switch
  (the A55 is not affected).
- **Memory-latency governor reads its CPU counters in parallel** instead of
  one blocking cross-CPU call per counter; that path was about 1.7% of kernel
  CPU time while scrolling.
- **Faster `/proc/<pid>/maps`** (Sultan Alsawaf): the line headers are built
  with table lookups instead of formatted printing; some games (Unity's
  garbage collector) read these files, 10,000+ lines long, several times a
  second.
- **New frequency limits applied at once**: when the power HAL changes the CPU
  frequency limits (touch and launch boosts), schedutil's forced update looked
  like a slowdown and waited for the down rate limit; it now goes through
  immediately.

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
- **Less display work per frame**: the SDE display and rotator event logs
  (no one can read them without debugfs) are off; the vsync event timer is
  armed only when autorefresh is on instead of on every frame; the per-vblank
  sysfs notification on `vsync_event` (no process watches it) is gone; atomic
  commit state is recycled instead of reallocated (Sultan Alsawaf).
- **Rotator no longer blocks little-core idle**: an open rotator session
  (landscape video and games) held a latency vote on CPU0-3; removed, as in
  crDroid, PixelOS and Sultan's kernels.
- **GPU memory freed off the real-time GPU thread** (Pixel 4a change, ported):
  freeing a killed app's GPU memory no longer competes with frame work.
- **GPU dispatcher at the display threads' priority** (real-time 16 instead
  of 2, as in PixelOS and Sultan's kernels): finished GPU work should be
  retired and its fences signalled sooner when the CPUs are busy (not
  measured separately).
- **Display plane QoS registers written only when they change** (Pixel 4a
  change; PixelOS had it), instead of on every plane update.

## Memory and zram

- **No per-cgroup kernel memory accounting** by default (as Qualcomm's own
  sm8150 kernels boot with `cgroup.memory=nokmem,nosocket`): Android creates
  hundreds of memory cgroups, and each one got its own copies of the slab
  caches, which reclaim then walked one by one. Idle kernel CPU samples -36%,
  unreclaimable slab 259 -> 202 MB, launches equal or slightly faster.
  `cgroup.memory=kmem,socket` turns it back on.
- **Cheaper page faults.** CAF's allocator tried to refill its CMA page list
  under the zone lock on every anonymous page fault, also in the zone that has
  no CMA memory at all. That is skipped now: 3630 -> 3031 ns per fault on the
  little cores (-16.5%), 1785 -> 1681 ns on the big cores (-5.8%), and -27%
  with eight processes faulting at once (less lock contention).
- **More free RAM**: about 10 MB of Wi-Fi packet-log buffer and 1.3 MB of
  receive buffers for its (unused) channel are no longer allocated; built-in
  drivers for hardware this phone does not have (PCIe host, external modem,
  PMIC simulator and others) are gone (about 700 KB); DVB and TV tuner drivers
  are dropped (about 270 KB); SUSFS hash tables shrink from 768 KB to about
  12 KB; every TCP socket is 64 bytes smaller (BBR3 needs less private space
  than the old BBR2 size); camera code is 131 KB smaller with its debug
  prints compiled out.
- **More free RAM, part 2**: the GPU crash-dump buffers (a 2 MB block taken
  at boot plus about 450 KB of GPU memory, for a dump only root could read)
  are gone on LineageOS and DerpFest, as on crDroid and PixelOS; the Wi-Fi
  driver's netlink logging service and its 532 KB log pool are off (the same
  lines still reach dmesg).
- **More free RAM, part 3**: the external audio codec and smart-amp drivers
  (WCD934x, WSA881x and helpers) are no longer built; davinci has none of that
  hardware. About 364 KB smaller kernel.
- **64-byte cache lines** on LineageOS, DerpFest and PixelOS (the Kryo 4xx
  cores have 64-byte lines; crDroid already used 64): the 8-96 byte kmalloc
  caches exist again instead of everything small taking 128 bytes, and
  cache-line padding halves. Unreclaimable slab was about 20 MB lower in our
  check (the test build carried other changes as well).
- **Page allocator lock held for shorter stretches** (Sultan Alsawaf; PixelOS
  had it): refilling a per-CPU page list lets go of the zone lock between
  pages when another CPU waits for it.
- **zram swap-in fix** (CVE-2024-26759): two threads faulting the same
  swapped page could map a stale copy.
- **zram keeps its fast swap-in path when a writeback device is set** (the
  ROMs set one at boot, which turned the fast path off for the whole uptime).
- **kswapd stops escalating once nothing waits for memory** (Sultan
  Alsawaf's change; PixelOS had it): gentler background reclaim.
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
- **UFS on blk-mq with mq-deadline** instead of the legacy cfq queue, plus
  writeback throttling: reads no longer queue behind a big background write.
  Cold app launch while another app writes: Documents 1076 -> 865 ms,
  Settings 992 -> 842 ms, Camera 790 -> 729 ms (cfq vs mq-deadline); with
  writeback throttling on top (default 2 ms target) Documents 845 -> 490 ms,
  Settings 734 -> 576 ms, Camera 620 -> 460 ms. Launches with no background
  writer are unchanged; the background writer gets 133 instead of 152 MB/s.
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
- **UFS fixes**: the power-QoS request count can no longer go negative when
  the vote is switched back on during I/O (which left the vote on forever),
  and the queuecommand error paths release exactly what they took.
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
- **BBR3 and fq fixes**: BBR3 takes the send phase of a rate sample from the
  right timestamp (it overestimated bandwidth under ACK aggregation); fq marks
  sockets as paced by fq, so TCP stops running its own pacing timers on top
  (upstream fix).
- **CAKE** brought up to linux-6.1.y (bounds and host-count fixes); its
  per-tin data is no longer one 837 KB contiguous allocation.
- **Less per-packet work**: the radio idle timer that netd attaches to every
  packet moves its timer at most once per jiffy instead of per packet; the
  Wi-Fi driver's debug packet trace (a global lock on every packet) is off;
  an unused CAF socket-event notifier no longer runs on every socket call.
- **Wi-Fi fixes**: a WoW wake for roam pre-authentication now takes its
  wakelock; a SAP association confirm no longer uses an uninitialised
  session id; with the hotspot on, scans and suspend now wait while a client
  is still connecting (the driver skipped the last interface in its check);
  the max transmit power lookup reads the right table entry; the Wi-Fi
  power driver (icnss) updates its stay-awake count and wakeup source
  together and no longer turns off a regulator that failed to turn on.
  Mobile data (rmnet): safe link changes and IPv6 header parsing.

## Battery and power

- **Wakelock blocker ships empty.** Its default list blocked Wi-Fi scan
  wakelocks (which delayed reconnects with the screen off) and two of its names
  matched nothing. It still works if you set your own list.
- **Less logging work**: Qualcomm IPC logging and SELinux AVC statistics are
  off; the charger no longer dumps a stack trace each time an app pauses
  charging.
- **Charger and fuel gauge logs quiet**: they wrote about 1000 of 2237 kernel
  log lines per 10 minutes while plugged in. KernelSU and Baseband-guard no
  longer log every su call (617 su calls had written about 3200 lines).
- **Suspend freezer fixes** (Sultan Alsawaf): wakeups during suspend entry
  are no longer lost, and the freeze timeout is 1 s instead of 20 s.
- **Cold battery SoC fix**: below 15 C the displayed charge now catches up
  with a falling real charge as intended (a misplaced parenthesis).
- **No spurious wakeups on cgroup moves**: every move of a thread between
  cgroups (Android does this on every app state change) woke the thread;
  now it stays asleep (upstream fix).
- **GPU temperature zone polled once a second while cool**: the virtual GPU
  sensor cannot raise interrupts, so it was polled every 100 ms whenever the
  phone was awake (about ten wakeups a second). Within 15 C of a trip the
  normal rate comes back. With that zone not polled at all, an idle home
  screen had 38% fewer timer interrupts and 41% fewer rescheduling IPIs (the
  1 s poll itself was not measured separately).
- **Wi-Fi, storage and rotator suspend and resume in parallel** (as on the
  Pixel 4a and crDroid) instead of one after another on every system suspend.
- **Deep-sleep counters readable** (`/sys/power/system_sleep/stats`), for
  battery measurements.

## Security

- **SELinux stays enforcing**: runtime `setenforce 0` is off unless the build
  is made with the `selinux_develop` option (opt-in).
- **Fixed**: two Qualcomm DSP (adsprpc) use-after-free bugs on all ROMs; 25
  vendor security fixes PixelOS was missing (including CVE-2024-43047, Wi-Fi
  frame parsing, audio DSP, camera); four 2025 USB/HID fixes; a heap overflow
  in an unused Goodix touch debug tool, which is now off.
- **More fixes**: use-after-free in bus-vote registration, double free in
  PCM controls, NULL dereference in taskstats that could hang generic
  netlink, two Pixel 4a USB (dwc3) crash fixes, a stale touch frame after a
  failed read, PSI poll use-after-free, camera ioctls that ignored failed user
  copies, wrong batch check in RPMh, the PixelOS I2C error check, a lock for
  the Baseband-guard allow-list, strace under the cgroup v2 freezer.
- **GPU driver hardening**: a GPU buffer can be mapped only by the process
  that opened the GPU, a race in buffer mapping on a freed entry is closed,
  and the GPU-fault dump parser checks its bounds and depth.
- **Audio amplifier device bounds checks** (tfa98xx: a stack overflow
  reachable through the amplifier device nodes, i.e. the audio HAL), and the Droidspaces container option no longer builds
  a bare nf_tables core nothing can use.
- **Wi-Fi frame parsing from access points**: the channel-switch element walk
  could read past its buffer, a rejected reassociation freed its response
  twice, and the protected-disconnect and FILS authentication parsers trusted
  frame lengths (Qualcomm fixes missing on all four ROMs); two send-path fixes
  in the common Wi-Fi layer (a packet unmapped and then sent again, an
  unchecked buffer slot index).
- **Audio DSP replies size-checked** before they are read (a Qualcomm fix the
  ROMs had lost), and the ultrasound proximity driver no longer copies user
  data with interrupts off.
- **ChaCha20 NEON** for ChaCha20-Poly1305 IPsec/IKEv2 VPNs.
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
- The config check also requires f2fs compression and LZ4 (PixelOS mounts
  /data with compression), so they cannot drop out of a build unnoticed.

## Tools

- **Torch strength tile** (`tools/torch-tile`, root): a Quick Settings tile
  that steps the flashlight through 50/150/300/500 mA; long-press opens a
  0-500 mA slider with a short 1 A flash burst button.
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
- ADIOS I/O scheduler (ported to 4.14): cold app launches with a background
  writer were not faster than mq-deadline with writeback throttling
  (mq-deadline vs ADIOS: Settings 614 vs 634 ms, Camera 458 vs 456 ms,
  Contacts 45 vs 44 ms).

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
