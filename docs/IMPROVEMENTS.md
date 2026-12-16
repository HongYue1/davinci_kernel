# Nebula kernel for the Mi 9T: what is improved

Nebula is a Linux 4.14 kernel (OpenELA 4.14 LTS base with the Qualcomm vendor
code) for the Xiaomi Mi 9T / Redmi K20 (davinci, Snapdragon 730). It is built
for LineageOS, PixelOS, DerpFest and crDroid, with KernelSU and SUSFS. The aim
is more speed without paying for it in battery life.

Numbers below were measured on a Mi 9T running LineageOS unless noted.
Each change links the commit(s) that implement it, for cherry-picking (most
are patch files applied by `scripts/patches.sh`, so take the patch file and
its `patches.sh` block together).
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

- **BORE scheduler fix.** ([`f99bf73`](https://github.com/HongYue1/davinci_kernel/commit/f99bf73)) BORE kept adding "burst time" to whole app groups
  (top-app, foreground, background), not only to tasks, so the longer the phone
  was up, the less CPU time apps got compared to system tasks. Now only tasks
  are scored.
- **BORE 5.1.0 as an alternative** ([`fa68493`](https://github.com/HongYue1/davinci_kernel/commit/fa68493), [`5bf410f`](https://github.com/HongYue1/davinci_kernel/commit/5bf410f)) (opt-in, build option `bore_variant=510`):
  the official BORE 5.1.0 behaviour next to the default port.
- **Faster frequency ramp.** ([`efb9af6`](https://github.com/HongYue1/davinci_kernel/commit/efb9af6)) The CPU load signal now reacts in 16 ms instead of
  32 ms (there is no WALT on these ROMs), so the CPU speeds up sooner when you
  touch the screen.
- **Tuned for the little cores.** ([`545dfd9`](https://github.com/HongYue1/davinci_kernel/commit/545dfd9), [`a195de0`](https://github.com/HongYue1/davinci_kernel/commit/a195de0)) The kernel is compiled for the Cortex-A55
  cores that run most kernel work instead of the two A76 cores. Small gains
  in a single measurement: app launch medians Settings 340 -> 333.5 ms,
  Contacts 52.5 -> 42 ms, Camera 280 -> 279 ms, Documents 353 -> 357.5 ms;
  scrolling jank unchanged.
- **Smaller, tighter code.** ([`8f89d0b`](https://github.com/HongYue1/davinci_kernel/commit/8f89d0b)) The link-time optimizer now uses the intended
  cross-file inlining limit: about 14% less kernel code, which fits the small
  A55 instruction caches better.
- **ARMv8.1 atomics (LSE)** ([`10c443c`](https://github.com/HongYue1/davinci_kernel/commit/10c443c)) for locks and counters on all eight cores.
- **32-bit vDSO** ([`cadfd3e`](https://github.com/HongYue1/davinci_kernel/commit/cadfd3e)) on LineageOS, DerpFest and crDroid (PixelOS had it): 32-bit
  apps and media services read the clock in user space instead of making a
  system call each time; 64-bit processes also get CLOCK_BOOTTIME there.
- **Less overhead on every wakeup and idle entry** ([`a078ba2`](https://github.com/HongYue1/davinci_kernel/commit/a078ba2)): a run-queue lock taken
  only for WALT (which is off) and a debug-only idle event log are skipped.
- **iowait boost cap that actually caps.** ([`4eba403`](https://github.com/HongYue1/davinci_kernel/commit/4eba403), [`af6cb6e`](https://github.com/HongYue1/davinci_kernel/commit/af6cb6e)) The 1.5 GHz cap on the I/O-wait
  boost was also used as the boost's scale, so the boost still reached the top
  frequency; it now stops at about 1.5 GHz.
- **Less work on every task switch and idle entry** ([`fbc1e44`](https://github.com/HongYue1/davinci_kernel/commit/fbc1e44), [`47d95d3`](https://github.com/HongYue1/davinci_kernel/commit/47d95d3), [`3c255c2`](https://github.com/HongYue1/davinci_kernel/commit/3c255c2), [`60f5385`](https://github.com/HongYue1/davinci_kernel/commit/60f5385), [`501e50d`](https://github.com/HongYue1/davinci_kernel/commit/501e50d)): per-CPU run-queue
  statistics that only WALT and core_ctl read (both off) are no longer
  collected on every enqueue/dequeue; memory statistics are folded only when
  the tick really stops (upstream; PixelOS had it); a 1 us delay CAF added to
  mutex spinning is gone (Sultan Alsawaf removed it too); the MSM event
  timer, which has no user on this phone, no longer takes a global lock on
  every idle entry; GPIO and GPIO-interrupt register accesses (touch, NFC,
  I2C power-up) drop barriers they do not need (Sultan Alsawaf).
- **Faster PM QoS updates** ([`6dee703`](https://github.com/HongYue1/davinci_kernel/commit/6dee703)) (the GPU driver makes two per ioctl): Sultan
  Alsawaf's fast path instead of a full recompute under a global lock, and
  idle CPUs are woken with a cheap IPI when their latency limit changes.
- **Little cores known as Cortex-A55** ([`dd8e87f`](https://github.com/HongYue1/davinci_kernel/commit/dd8e87f), [`d79e57c`](https://github.com/HongYue1/davinci_kernel/commit/d79e57c)) (Kryo 4xx Silver, mainline lists):
  the A55 dirty-bit erratum 1024718 workaround is applied, and the six little
  cores no longer make a Spectre-v2 firmware call on every process switch
  (the A55 is not affected).
- **Memory-latency governor reads its CPU counters in parallel** ([`074a707`](https://github.com/HongYue1/davinci_kernel/commit/074a707)) instead of
  one blocking cross-CPU call per counter; that path was about 1.7% of kernel
  CPU time while scrolling.
- **Faster `/proc/<pid>/maps`** ([`09276e8`](https://github.com/HongYue1/davinci_kernel/commit/09276e8)) (Sultan Alsawaf): the line headers are built
  with table lookups instead of formatted printing; some games (Unity's
  garbage collector) read these files, 10,000+ lines long, several times a
  second.
- **New frequency limits applied at once** ([`cc20049`](https://github.com/HongYue1/davinci_kernel/commit/cc20049)): when the power HAL changes the CPU
  frequency limits (touch and launch boosts), schedutil's forced update looked
  like a slowdown and waited for the down rate limit; it now goes through
  immediately.

- **Smaller scheduler and locking fixes**: RT time counted once in the
  frequency request, no fast switch above the policy maximum, short RCU
  sections and no-owner handling in rwsem spinning, rwlock writers with
  acquire ordering, irq_work claim ordering, no task delay accounting
  ([`fb6fff0`](https://github.com/HongYue1/davinci_kernel/commit/fb6fff0), [`bbcf20a`](https://github.com/HongYue1/davinci_kernel/commit/bbcf20a), [`a348b8b`](https://github.com/HongYue1/davinci_kernel/commit/a348b8b), [`b34363f`](https://github.com/HongYue1/davinci_kernel/commit/b34363f), [`ec45fd6`](https://github.com/HongYue1/davinci_kernel/commit/ec45fd6), [`b31feb4`](https://github.com/HongYue1/davinci_kernel/commit/b31feb4), [`84b9b35`](https://github.com/HongYue1/davinci_kernel/commit/84b9b35), [`772a3fc`](https://github.com/HongYue1/davinci_kernel/commit/772a3fc)).

## GPU and display

- **Display no longer keeps two cores awake.** ([`f5a67c6`](https://github.com/HongYue1/davinci_kernel/commit/f5a67c6)) The display driver held a
  latency vote on CPU0-1 while the screen was drawing, which kept both out of
  deep idle. With it gone, CPU0-1 reach deep idle 57-65% of the time under light
  redraw (was 0%), with no change in jank.
- **GPU latency vote relaxed** ([`78e9163`](https://github.com/HongYue1/davinci_kernel/commit/78e9163)) (1000 us instead of 67 us): CPU2-3 now reach
  deep idle too (CPU3 0% -> 65%). Together with the display change the little
  cluster spends 39% more time in deep idle, and Settings scrolling jank is
  unchanged (p90 19 ms).
- **GPU work queue at high priority** ([`aaf4717`](https://github.com/HongYue1/davinci_kernel/commit/aaf4717)); a dead "pin the GPU interrupt to CPU3"
  hack is gone (the phone spreads that interrupt anyway).
- **GPU and display hot paths** ([`50d5d05`](https://github.com/HongYue1/davinci_kernel/commit/50d5d05), [`43db0c9`](https://github.com/HongYue1/davinci_kernel/commit/43db0c9), [`7268f59`](https://github.com/HongYue1/davinci_kernel/commit/7268f59)) from Sultan Alsawaf's kernels (crDroid and
  PixelOS already ship most of them): cheaper GPU command submission and
  display commits, and the GPU wakes when an app submits work instead of on
  every touch. GPU and display driver CPU time per frame is about 37% lower
  while scrolling.
- **Less display work per frame** ([`42d3f3a`](https://github.com/HongYue1/davinci_kernel/commit/42d3f3a), [`0883c37`](https://github.com/HongYue1/davinci_kernel/commit/0883c37), [`a7c85ac`](https://github.com/HongYue1/davinci_kernel/commit/a7c85ac), [`ef40a75`](https://github.com/HongYue1/davinci_kernel/commit/ef40a75)): the SDE display and rotator event logs
  (no one can read them without debugfs) are off; the vsync event timer is
  armed only when autorefresh is on instead of on every frame; the per-vblank
  sysfs notification on `vsync_event` (no process watches it) is gone; atomic
  commit state is recycled instead of reallocated (Sultan Alsawaf).
- **Rotator no longer blocks little-core idle** ([`a9c04a4`](https://github.com/HongYue1/davinci_kernel/commit/a9c04a4)): an open rotator session
  (landscape video and games) held a latency vote on CPU0-3; removed, as in
  crDroid, PixelOS and Sultan's kernels.
- **GPU memory freed off the real-time GPU thread** ([`665df9c`](https://github.com/HongYue1/davinci_kernel/commit/665df9c)) (Pixel 4a change, ported):
  freeing a killed app's GPU memory no longer competes with frame work.
- **GPU dispatcher at the display threads' priority** ([`51e9e7b`](https://github.com/HongYue1/davinci_kernel/commit/51e9e7b)) (real-time 16 instead
  of 2, as in PixelOS and Sultan's kernels): finished GPU work should be
  retired and its fences signalled sooner when the CPUs are busy (not
  measured separately).
- **Display plane QoS registers written only when they change** ([`b1a32a3`](https://github.com/HongYue1/davinci_kernel/commit/b1a32a3)) (Pixel 4a
  change; PixelOS had it), instead of on every plane update.

## Memory and zram

- **No per-cgroup kernel memory accounting** ([`5287794`](https://github.com/HongYue1/davinci_kernel/commit/5287794)) by default (as Qualcomm's own
  sm8150 kernels boot with `cgroup.memory=nokmem,nosocket`): Android creates
  hundreds of memory cgroups, and each one got its own copies of the slab
  caches, which reclaim then walked one by one. Idle kernel CPU samples -36%,
  unreclaimable slab 259 -> 202 MB, launches equal or slightly faster.
  `cgroup.memory=kmem,socket` turns it back on.
- **Cheaper page faults.** ([`f7048bd`](https://github.com/HongYue1/davinci_kernel/commit/f7048bd)) CAF's allocator tried to refill its CMA page list
  under the zone lock on every anonymous page fault, also in the zone that has
  no CMA memory at all. That is skipped now: 3630 -> 3031 ns per fault on the
  little cores (-16.5%), 1785 -> 1681 ns on the big cores (-5.8%), and -27%
  with eight processes faulting at once (less lock contention).
- **More free RAM**: ([`962dc90`](https://github.com/HongYue1/davinci_kernel/commit/962dc90), [`f314c05`](https://github.com/HongYue1/davinci_kernel/commit/f314c05), [`2948966`](https://github.com/HongYue1/davinci_kernel/commit/2948966), [`c02b2ea`](https://github.com/HongYue1/davinci_kernel/commit/c02b2ea), [`8d1481f`](https://github.com/HongYue1/davinci_kernel/commit/8d1481f), [`ca19bf4`](https://github.com/HongYue1/davinci_kernel/commit/ca19bf4), [`3d9e6dd`](https://github.com/HongYue1/davinci_kernel/commit/3d9e6dd), [`bc0e1e0`](https://github.com/HongYue1/davinci_kernel/commit/bc0e1e0)) about 10 MB of Wi-Fi packet-log buffer and 1.3 MB of
  receive buffers for its (unused) channel are no longer allocated; built-in
  drivers for hardware this phone does not have (PCIe host, external modem,
  PMIC simulator and others) are gone (about 700 KB); DVB and TV tuner drivers
  are dropped (about 270 KB); SUSFS hash tables shrink from 768 KB to about
  12 KB; every TCP socket is 64 bytes smaller (BBR3 needs less private space
  than the old BBR2 size); camera code is 131 KB smaller with its debug
  prints compiled out.
- **More free RAM, part 2** ([`4d63946`](https://github.com/HongYue1/davinci_kernel/commit/4d63946), [`1230a23`](https://github.com/HongYue1/davinci_kernel/commit/1230a23), [`6223d3b`](https://github.com/HongYue1/davinci_kernel/commit/6223d3b)): the GPU crash-dump buffers (a 2 MB block taken
  at boot plus about 450 KB of GPU memory, for a dump only root could read)
  are gone on LineageOS and DerpFest, as on crDroid and PixelOS; the Wi-Fi
  driver's netlink logging service and its 532 KB log pool are off (the same
  lines still reach dmesg).
- **More free RAM, part 3** ([`25141fd`](https://github.com/HongYue1/davinci_kernel/commit/25141fd)): the external audio codec and smart-amp drivers
  (WCD934x, WSA881x and helpers) are no longer built; davinci has none of that
  hardware. About 364 KB smaller kernel.
- **64-byte cache lines** ([`ab37647`](https://github.com/HongYue1/davinci_kernel/commit/ab37647)) on LineageOS, DerpFest and PixelOS (the Kryo 4xx
  cores have 64-byte lines; crDroid already used 64): the 8-96 byte kmalloc
  caches exist again instead of everything small taking 128 bytes, and
  cache-line padding halves. Unreclaimable slab was about 20 MB lower in our
  check (the test build carried other changes as well).
- **Smaller memory fixes**: order-3 pageblocks without hugetlb, full
  scatterlist chunks from kmalloc, ION CMA error path, a cheaper small-free
  path in the Wi-Fi allocator, and DerpFest without init_on_alloc by default
  ([`7fce098`](https://github.com/HongYue1/davinci_kernel/commit/7fce098), [`b5480ca`](https://github.com/HongYue1/davinci_kernel/commit/b5480ca), [`7051166`](https://github.com/HongYue1/davinci_kernel/commit/7051166), [`f65deca`](https://github.com/HongYue1/davinci_kernel/commit/f65deca), [`e02a5ea`](https://github.com/HongYue1/davinci_kernel/commit/e02a5ea)).
- **zram swap-in fix** ([`127a21c`](https://github.com/HongYue1/davinci_kernel/commit/127a21c)) (CVE-2024-26759): two threads faulting the same
  swapped page could map a stale copy.
- **zram keeps its fast swap-in path when a writeback device is set** ([`afe7312`](https://github.com/HongYue1/davinci_kernel/commit/afe7312)) (the
  ROMs set one at boot, which turned the fast path off for the whole uptime).
- **kswapd stops escalating once nothing waits for memory** ([`b091ea6`](https://github.com/HongYue1/davinci_kernel/commit/b091ea6)) (Sultan
  Alsawaf's change; PixelOS had it): gentler background reclaim.
- **Multi-generational LRU** (MGLRU) on LineageOS and crDroid (PixelOS and
  DerpFest ship their own).
- **zram**: LZ4 1.10 ([`ca56262`](https://github.com/HongYue1/davinci_kernel/commit/ca56262), [`52545a5`](https://github.com/HongYue1/davinci_kernel/commit/52545a5), [`7a7609d`](https://github.com/HongYue1/davinci_kernel/commit/7a7609d)) by default, 3 GiB, swap-in reads one page at a time
  (page-cluster 0) on every ROM. zstd is available if you want more
  compression (opt-in: `echo zstd > /sys/block/zram0/comp_algorithm` before
  zram is set up). Invalid zram size writes are rejected again.
- **LZ4 stack fix** ([`63b7a23`](https://github.com/HongYue1/davinci_kernel/commit/63b7a23)): one LZ4 function put a 16 KB buffer on the 16 KB kernel
  stack; it now uses the caller's work memory.
- **Faster shared memory and fences** ([`2431709`](https://github.com/HongYue1/davinci_kernel/commit/2431709)) on LineageOS and DerpFest (PixelOS and
  crDroid already had these): ashmem drops its single global lock (it is the
  shared-memory path on these ROMs, about 600 regions open at once), and fence
  queries stop copying debug names (SurfaceFlinger does that every frame).

## Storage and filesystems

- **System reads verified at high priority.** ([`056fd37`](https://github.com/HongYue1/davinci_kernel/commit/056fd37)) dm-verity checks every block read
  from system, vendor and product; that work now runs on a high-priority
  queue, as in current Android kernels, which helps cold app launches.
- **Fewer f2fs checkpoints** ([`d64ba2c`](https://github.com/HongYue1/davinci_kernel/commit/d64ba2c)): creating a directory no longer forces a full
  checkpoint on the next fsync (upstream fix; crDroid had it).
- **f2fs discard thread stops waking every 50 ms** ([`6c466c7`](https://github.com/HongYue1/davinci_kernel/commit/6c466c7)) once /data is more than 80%
  full with nothing to discard (upstream fix; PixelOS had it).
- **UFS on blk-mq with mq-deadline** ([`2901227`](https://github.com/HongYue1/davinci_kernel/commit/2901227)) instead of the legacy cfq queue, plus
  writeback throttling: reads no longer queue behind a big background write.
  Cold app launch while another app writes: Documents 1076 -> 865 ms,
  Settings 992 -> 842 ms, Camera 790 -> 729 ms (cfq vs mq-deadline); with
  writeback throttling on top (default 2 ms target) Documents 845 -> 490 ms,
  Settings 734 -> 576 ms, Camera 620 -> 460 ms. Launches with no background
  writer are unchanged; the background writer gets 133 instead of 152 MB/s.
- **UFS storage wakes up faster** ([`38baaa9`](https://github.com/HongYue1/davinci_kernel/commit/38baaa9), [`0ba4a19`](https://github.com/HongYue1/davinci_kernel/commit/0ba4a19)): the clock-ungate work after an idle gap runs
  at high priority on LineageOS and DerpFest, and the UFS power-QoS settings
  can now be tuned at runtime.
- **UFS power-QoS vote off by default** ([`1f6a83d`](https://github.com/HongYue1/davinci_kernel/commit/1f6a83d)) (LineageOS and DerpFest): each storage
  request used to keep all CPUs of the submitting cluster in shallow idle during
  the I/O and for 10 ms after it. With it off, read latency is unchanged and
  the big cores reach deep idle 88% of the time during heavy writes instead of
  24%.
  `echo 1 > /sys/devices/platform/soc/1d84000.ufshc/pm_qos_enable` restores
  it. PixelOS and crDroid replaced it with a lighter vote on one CPU.
- **UFS fixes** ([`c8626e0`](https://github.com/HongYue1/davinci_kernel/commit/c8626e0), [`0794ee2`](https://github.com/HongYue1/davinci_kernel/commit/0794ee2), [`af82c03`](https://github.com/HongYue1/davinci_kernel/commit/af82c03)): the power-QoS request count can no longer go negative when
  the vote is switched back on during I/O (which left the vote on forever),
  and the queuecommand error paths release exactly what they took.
- **Newer f2fs on LineageOS, DerpFest and crDroid** ([`bfde0d1`](https://github.com/HongYue1/davinci_kernel/commit/bfde0d1)): the f2fs code from
  PixelOS (the f2fs-stable 4.14 line plus Android inline encryption) replaces
  the May 2020 version these trees had, bringing about 420 upstream f2fs fixes;
  the existing /data mounts unchanged (no new on-disk features).
- **Hardware CRC32** ([`1c286cb`](https://github.com/HongYue1/davinci_kernel/commit/1c286cb)) (ARMv8 instructions) for f2fs and ext4 metadata checksums.
- **Faster name lookups** ([`ab942b5`](https://github.com/HongYue1/davinci_kernel/commit/ab942b5), [`2431709`](https://github.com/HongYue1/davinci_kernel/commit/2431709)) on case-insensitive folders (exact match tried first,
  as in mainline) and cheaper ext4 extended-attribute caching.
- **SUSFS directory listing** ([`79efe9c`](https://github.com/HongYue1/davinci_kernel/commit/79efe9c)) no longer looks up every entry's inode for system
  processes, which it then ignores anyway.
- **Small sysfs and cgroup writes** ([`2431709`](https://github.com/HongYue1/davinci_kernel/commit/2431709)) (the power HAL makes many) no longer
  allocate memory.

## Networking

- **BBR3** is the default ([`a3f53b9`](https://github.com/HongYue1/davinci_kernel/commit/a3f53b9), [`70663c7`](https://github.com/HongYue1/davinci_kernel/commit/70663c7), [`97e2b54`](https://github.com/HongYue1/davinci_kernel/commit/97e2b54)) TCP congestion control, with **fq** as the default
  queue so BBR3 gets proper pacing (on Wi-Fi and mobile data). fq_codel and
  CAKE are built for anyone who wants them. The unused BBR2 is gone; plain
  cubic still works as a fallback.
- **BBR3 and fq fixes** ([`ccea301`](https://github.com/HongYue1/davinci_kernel/commit/ccea301), [`5e97f2f`](https://github.com/HongYue1/davinci_kernel/commit/5e97f2f), [`8bf6b2a`](https://github.com/HongYue1/davinci_kernel/commit/8bf6b2a)): BBR3 takes the send phase of a rate sample from the
  right timestamp (it overestimated bandwidth under ACK aggregation); fq marks
  sockets as paced by fq, so TCP stops running its own pacing timers on top
  (upstream fix).
- **CAKE** brought up ([`0b6ce6e`](https://github.com/HongYue1/davinci_kernel/commit/0b6ce6e), [`7867996`](https://github.com/HongYue1/davinci_kernel/commit/7867996)) to linux-6.1.y (bounds and host-count fixes); its
  per-tin data is no longer one 837 KB contiguous allocation.
- **Less per-packet work** ([`6260280`](https://github.com/HongYue1/davinci_kernel/commit/6260280), [`bcc0e27`](https://github.com/HongYue1/davinci_kernel/commit/bcc0e27), [`2517b45`](https://github.com/HongYue1/davinci_kernel/commit/2517b45), [`42c7d29`](https://github.com/HongYue1/davinci_kernel/commit/42c7d29)): the radio idle timer that netd attaches to every
  packet moves its timer at most once per jiffy instead of per packet; the
  Wi-Fi driver's debug packet trace (a global lock on every packet) is off;
  an unused CAF socket-event notifier no longer runs on every socket call.
- **Upstream network fixes**: IPv6 route code (memory leaked on every network
  change, races, CVE-2024-26852), the xfrm interface driver (VPN), UDP GSO/GRO
  and connected-UDP reuseport groups, and a QRTR lock left held on an
  allocation failure ([`755de42`](https://github.com/HongYue1/davinci_kernel/commit/755de42), [`48e25cb`](https://github.com/HongYue1/davinci_kernel/commit/48e25cb), [`8e2543d`](https://github.com/HongYue1/davinci_kernel/commit/8e2543d), [`e4bc976`](https://github.com/HongYue1/davinci_kernel/commit/e4bc976), [`aa8d2a4`](https://github.com/HongYue1/davinci_kernel/commit/aa8d2a4)).
- **Wi-Fi fixes** ([`566a600`](https://github.com/HongYue1/davinci_kernel/commit/566a600), [`b3e8e07`](https://github.com/HongYue1/davinci_kernel/commit/b3e8e07), [`07408cf`](https://github.com/HongYue1/davinci_kernel/commit/07408cf), [`9ba598b`](https://github.com/HongYue1/davinci_kernel/commit/9ba598b), [`e2b5a27`](https://github.com/HongYue1/davinci_kernel/commit/e2b5a27), [`b6cf909`](https://github.com/HongYue1/davinci_kernel/commit/b6cf909), [`0f4394d`](https://github.com/HongYue1/davinci_kernel/commit/0f4394d), [`f1d0020`](https://github.com/HongYue1/davinci_kernel/commit/f1d0020)): a WoW wake for roam pre-authentication now takes its
  wakelock; a SAP association confirm no longer uses an uninitialised
  session id; with the hotspot on, scans and suspend now wait while a client
  is still connecting (the driver skipped the last interface in its check);
  the max transmit power lookup reads the right table entry; the Wi-Fi
  power driver (icnss) updates its stay-awake count and wakeup source
  together and no longer turns off a regulator that failed to turn on.
  Mobile data (rmnet): safe link changes and IPv6 header parsing.

## Battery and power

- **Wakelock blocker ships empty.** ([`d6ca999`](https://github.com/HongYue1/davinci_kernel/commit/d6ca999)) Its default list blocked Wi-Fi scan
  wakelocks (which delayed reconnects with the screen off) and two of its names
  matched nothing. It still works if you set your own list.
- **Less logging work** ([`727f486`](https://github.com/HongYue1/davinci_kernel/commit/727f486), [`b82fad5`](https://github.com/HongYue1/davinci_kernel/commit/b82fad5)): Qualcomm IPC logging and SELinux AVC statistics are
  off; the charger no longer dumps a stack trace each time an app pauses
  charging.
- **Charger and fuel gauge logs quiet** ([`6bf6d58`](https://github.com/HongYue1/davinci_kernel/commit/6bf6d58), [`2db9061`](https://github.com/HongYue1/davinci_kernel/commit/2db9061)): they wrote about 1000 of 2237 kernel
  log lines per 10 minutes while plugged in. KernelSU and Baseband-guard no
  longer log every su call (617 su calls had written about 3200 lines).
- **Suspend freezer fixes** ([`12e05c9`](https://github.com/HongYue1/davinci_kernel/commit/12e05c9)) (Sultan Alsawaf): wakeups during suspend entry
  are no longer lost, and the freeze timeout is 1 s instead of 20 s.
- **Cold battery SoC fix** ([`3545b2e`](https://github.com/HongYue1/davinci_kernel/commit/3545b2e)): below 15 C the displayed charge now catches up
  with a falling real charge as intended (a misplaced parenthesis).
- **No spurious wakeups on cgroup moves** ([`b4c626b`](https://github.com/HongYue1/davinci_kernel/commit/b4c626b), [`7f4ed22`](https://github.com/HongYue1/davinci_kernel/commit/7f4ed22)): every move of a thread between
  cgroups (Android does this on every app state change) woke the thread;
  now it stays asleep (upstream fix).
- **GPU temperature zone polled once a second while cool** ([`b1ed42b`](https://github.com/HongYue1/davinci_kernel/commit/b1ed42b), [`85bd345`](https://github.com/HongYue1/davinci_kernel/commit/85bd345), [`ca6cb02`](https://github.com/HongYue1/davinci_kernel/commit/ca6cb02)): the virtual GPU
  sensor cannot raise interrupts, so it was polled every 100 ms whenever the
  phone was awake (about ten wakeups a second). Within 15 C of a trip the
  normal rate comes back. With that zone not polled at all, an idle home
  screen had 38% fewer timer interrupts and 41% fewer rescheduling IPIs (the
  1 s poll itself was not measured separately).
- **Wi-Fi, storage and rotator suspend and resume in parallel** ([`915a885`](https://github.com/HongYue1/davinci_kernel/commit/915a885)) (as on the
  Pixel 4a and crDroid) instead of one after another on every system suspend.
- **Deep-sleep counters readable** ([`d3ca2cf`](https://github.com/HongYue1/davinci_kernel/commit/d3ca2cf), [`e5be86b`](https://github.com/HongYue1/davinci_kernel/commit/e5be86b)) (`/sys/power/system_sleep/stats`), for
  battery measurements.

## Security

- **KernelSU SELinux hide hardened** (Lineage Hide): apps cannot probe
  privileged SELinux contexts through /sys/fs/selinux to detect root ([`29508fd`](https://github.com/HongYue1/davinci_kernel/commit/29508fd), [`8e1a782`](https://github.com/HongYue1/davinci_kernel/commit/8e1a782)).
- **SELinux stays enforcing** ([`f990022`](https://github.com/HongYue1/davinci_kernel/commit/f990022)): runtime `setenforce 0` is off unless the build
  is made with the `selinux_develop` option (opt-in).
- **Fixed**: two Qualcomm DSP ([`ade6a05`](https://github.com/HongYue1/davinci_kernel/commit/ade6a05), [`62fd76b`](https://github.com/HongYue1/davinci_kernel/commit/62fd76b), [`28dc077`](https://github.com/HongYue1/davinci_kernel/commit/28dc077), [`a28a60e`](https://github.com/HongYue1/davinci_kernel/commit/a28a60e), [`1643075`](https://github.com/HongYue1/davinci_kernel/commit/1643075)) (adsprpc) use-after-free bugs on all ROMs; 25
  vendor security fixes PixelOS was missing (including CVE-2024-43047, Wi-Fi
  frame parsing, audio DSP, camera); four 2025 USB/HID fixes; a heap overflow
  in an unused Goodix touch debug tool, which is now off.
- **More fixes**: use-after-free ([`d356577`](https://github.com/HongYue1/davinci_kernel/commit/d356577), [`508bbf1`](https://github.com/HongYue1/davinci_kernel/commit/508bbf1), [`7fb8b55`](https://github.com/HongYue1/davinci_kernel/commit/7fb8b55), [`fc2f8cb`](https://github.com/HongYue1/davinci_kernel/commit/fc2f8cb), [`0b8aaa4`](https://github.com/HongYue1/davinci_kernel/commit/0b8aaa4), [`0b45cd7`](https://github.com/HongYue1/davinci_kernel/commit/0b45cd7), [`f1c2988`](https://github.com/HongYue1/davinci_kernel/commit/f1c2988), [`2c4b2db`](https://github.com/HongYue1/davinci_kernel/commit/2c4b2db), [`16b4472`](https://github.com/HongYue1/davinci_kernel/commit/16b4472), [`7d3ed90`](https://github.com/HongYue1/davinci_kernel/commit/7d3ed90), [`7f4ed22`](https://github.com/HongYue1/davinci_kernel/commit/7f4ed22)) in bus-vote registration, double free in
  PCM controls, NULL dereference in taskstats that could hang generic
  netlink, two Pixel 4a USB (dwc3) crash fixes, a stale touch frame after a
  failed read, PSI poll use-after-free, camera ioctls that ignored failed user
  copies, wrong batch check in RPMh, the PixelOS I2C error check, a lock for
  the Baseband-guard allow-list, strace under the cgroup v2 freezer.
- **Driver fixes**: PixelOS secure video below 720p, adsprpc invalid channel
  id, diag mask range and wakeup timer, unused display bridge drivers dropped
  ([`07bde51`](https://github.com/HongYue1/davinci_kernel/commit/07bde51), [`2ddbb8f`](https://github.com/HongYue1/davinci_kernel/commit/2ddbb8f), [`2518e55`](https://github.com/HongYue1/davinci_kernel/commit/2518e55), [`943f9c2`](https://github.com/HongYue1/davinci_kernel/commit/943f9c2)).
- **GPU driver hardening** ([`795643a`](https://github.com/HongYue1/davinci_kernel/commit/795643a), [`4507efb`](https://github.com/HongYue1/davinci_kernel/commit/4507efb)): a GPU buffer can be mapped only by the process
  that opened the GPU, a race in buffer mapping on a freed entry is closed,
  and the GPU-fault dump parser checks its bounds and depth.
- **Audio amplifier device bounds checks** ([`45ce29a`](https://github.com/HongYue1/davinci_kernel/commit/45ce29a), [`085b73c`](https://github.com/HongYue1/davinci_kernel/commit/085b73c)) (tfa98xx: a stack overflow
  reachable through the amplifier device nodes, i.e. the audio HAL), and the Droidspaces container option no longer builds
  a bare nf_tables core nothing can use.
- **Wi-Fi frame parsing from access points** ([`508b06b`](https://github.com/HongYue1/davinci_kernel/commit/508b06b), [`4cca6a3`](https://github.com/HongYue1/davinci_kernel/commit/4cca6a3), [`7d027b4`](https://github.com/HongYue1/davinci_kernel/commit/7d027b4), [`3183d7d`](https://github.com/HongYue1/davinci_kernel/commit/3183d7d), [`b077f1e`](https://github.com/HongYue1/davinci_kernel/commit/b077f1e), [`4873fa8`](https://github.com/HongYue1/davinci_kernel/commit/4873fa8), [`2016589`](https://github.com/HongYue1/davinci_kernel/commit/2016589)): the channel-switch element walk
  could read past its buffer, a rejected reassociation freed its response
  twice, and the protected-disconnect and FILS authentication parsers trusted
  frame lengths (Qualcomm fixes missing on all four ROMs); two send-path fixes
  in the common Wi-Fi layer (a packet unmapped and then sent again, an
  unchecked buffer slot index).
- **Audio DSP replies size-checked** ([`72fdcfb`](https://github.com/HongYue1/davinci_kernel/commit/72fdcfb), [`c4ad3e5`](https://github.com/HongYue1/davinci_kernel/commit/c4ad3e5), [`31d7371`](https://github.com/HongYue1/davinci_kernel/commit/31d7371)) before they are read (a Qualcomm fix the
  ROMs had lost), and the ultrasound proximity driver no longer copies user
  data with interrupts off.
- **ChaCha20 NEON** ([`4b1284b`](https://github.com/HongYue1/davinci_kernel/commit/4b1284b)) for ChaCha20-Poly1305 IPsec/IKEv2 VPNs.
- The GPU driver's "process owns this handle" check ([`6fd1393`](https://github.com/HongYue1/davinci_kernel/commit/6fd1393)) is kept and described
  correctly (hardening; the real CVE-2021-1905 fix was already there).

## Build

- Every external input (KernelSU ([`c18e268`](https://github.com/HongYue1/davinci_kernel/commit/c18e268)), SUSFS, toolchain, AnyKernel3 and others) is
  pinned to an exact version and bumped by a weekly job; the build fails on any
  error or on a requested option that did not make it into the config.
- The kernel's own patches apply exactly ([`498a97a`](https://github.com/HongYue1/davinci_kernel/commit/498a97a), [`ac7ccf6`](https://github.com/HongYue1/davinci_kernel/commit/ac7ccf6)) (no fuzzy matching) on all four ROMs.
- Builds are about a third faster ([`a054b08`](https://github.com/HongYue1/davinci_kernel/commit/a054b08), [`d1c6280`](https://github.com/HongYue1/davinci_kernel/commit/d1c6280)) (no debug info, ThinLTO and ccache caches);
  release zips come with SHA-256 checksums.
- The flashable zip warns about the wrong ROM ([`c4f0caa`](https://github.com/HongYue1/davinci_kernel/commit/c4f0caa), [`41432e6`](https://github.com/HongYue1/davinci_kernel/commit/41432e6), [`33a2d67`](https://github.com/HongYue1/davinci_kernel/commit/33a2d67)), backs up your boot image to
  internal storage and verifies what it wrote.
- The config check also requires f2fs compression ([`7d1b5b6`](https://github.com/HongYue1/davinci_kernel/commit/7d1b5b6), [`0721621`](https://github.com/HongYue1/davinci_kernel/commit/0721621)) and LZ4 (PixelOS mounts
  /data with compression), so they cannot drop out of a build unnoticed.

## Tools

- **Torch strength tile** ([`692aef6`](https://github.com/HongYue1/davinci_kernel/commit/692aef6), [`662c3d7`](https://github.com/HongYue1/davinci_kernel/commit/662c3d7), [`ddca8a0`](https://github.com/HongYue1/davinci_kernel/commit/ddca8a0)) (`tools/torch-tile`, root): a Quick Settings tile
  that steps the flashlight through 50/150/300/500 mA; long-press opens a
  0-500 mA slider with a short 1 A flash burst button.
- **USB drive mode** ([`3c83433`](https://github.com/HongYue1/davinci_kernel/commit/3c83433), [`65f0b28`](https://github.com/HongYue1/davinci_kernel/commit/65f0b28), [`9724d86`](https://github.com/HongYue1/davinci_kernel/commit/9724d86)) (`tools/usb-drive`, root): share a disk or ISO image as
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
