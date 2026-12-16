# Nebula release notes

Draft for the next release, covering everything merged since the Dec 13 build
(`4271b73`). Numbers are measurements on a Mi 9T running LineageOS, each an
A/B of this kernel with and without that one change; details and the full list
are in [IMPROVEMENTS.md](IMPROVEMENTS.md).

## Stock kernel vs Nebula release vs this build

Same phone, LineageOS 23.2, USB power, fixed brightness, two boots per kernel
(medians). Full table and method: [IMPROVEMENTS.md](IMPROVEMENTS.md).

| Test | Stock | Nebula release | This build |
|---|---|---|---|
| Settings launch while another app writes | 1025 ms | 1050 ms | **640 ms** (-38%) |
| Camera launch while another app writes | 838 ms | 888 ms | **462 ms** (-45%) |
| Contacts launch while another app writes | 56.5 ms | 56.5 ms | **41 ms** (-27%) |
| Idle launches Settings / Camera / Contacts | 495 / 416 / 53 ms | 484 / 392 / 47 ms | **470 / 386 / 45.5 ms** |
| Page fault, little core | 3528 ns | 3522 ns | **2745 ns** (-22%) |
| Page faults, 8 processes at once | 1100 ns | 1077 ns | **940 ns** (-15%) |
| Little cores in deep idle (home screen) | 98.3% | 98.2% | **98.9%** |

## Highlights (single-change A/Bs)

| Area | What changed | Measured |
|---|---|---|
| Storage | UFS on blk-mq with mq-deadline | Cold launch while another app writes: Documents 1076 -> 865 ms, Settings 992 -> 842 ms; worst read stall 104 -> 41 ms |
| Storage | Writeback throttling on top | Same test: Documents 845 -> 490 ms, Settings 734 -> 576 ms, Camera 620 -> 460 ms |
| Battery | UFS power-QoS vote off | Big cores in deep idle during heavy writes: 24% -> 88% |
| Battery | Display and GPU latency votes relaxed | Little cluster deep idle +39%; CPU0-1 0% -> 57-65% under light redraw |
| GPU/display | Sultan Alsawaf's hot paths | GPU and display driver CPU time per frame about -37% |
| Memory | No per-cgroup kernel memory accounting | Idle kernel CPU samples -36%; unreclaimable slab 259 -> 202 MB |
| Memory | Page faults skip the empty CMA list | Anonymous page fault 3630 -> 3031 ns on the little cores (-16.5%), -27% with 8 processes faulting |
| Code size | Intended ThinLTO inlining limit | About 14% less kernel code |

## Storage and filesystems

- UFS runs on blk-mq with mq-deadline and writeback throttling instead of cfq:
  reads no longer wait behind a big background write (numbers above).
- UFS power-QoS vote off by default on LineageOS and DerpFest (read latency
  unchanged); `echo 1 > /sys/devices/platform/soc/1d84000.ufshc/pm_qos_enable`
  turns it back on.
- dm-verity checks system reads on a high-priority queue; the UFS clock-ungate
  work runs at high priority.
- f2fs: LineageOS, DerpFest and crDroid now use the PixelOS f2fs (f2fs-stable
  4.14 head with Android's inline encryption), about 420 upstream fixes newer
  than the May 2020 code they had (quota/checkpoint deadlocks, GC races,
  sanity checks); existing /data mounts unchanged, `checkpoint_merge` from the
  fstab now works. Tested on the phone (boot, encrypted /data, fsck clean).
- f2fs: fewer checkpoints after mkdir, no 50 ms discard-thread wakeups on a
  nearly full /data, hardware CRC32 for metadata checksums.

## Battery and power

- Display (CPU0-1) and GPU latency votes no longer keep the little cores out of
  deep idle (numbers above); an open rotator session no longer holds CPU0-3.
- Suspend freezer fixes (no lost wakeups, 1 s freeze timeout); no wakeup of a
  thread on every cgroup move.
- Wakelock blocker ships with an empty list (the old default delayed Wi-Fi
  reconnects with the screen off).
- About 1000 of 2237 kernel log lines per 10 min while charging, and about
  3200 lines from 617 su calls, are gone (charger, fuel gauge, KernelSU,
  Baseband-guard logs at debug level).
- Cold battery: below 15 C the shown charge follows a falling real charge again.
- The virtual GPU temperature zone is polled once a second while it is far
  below its trips, instead of ten times a second whenever the phone is awake.
- Wi-Fi, UFS storage and the rotator suspend and resume in parallel (as on the
  Pixel 4a and crDroid) instead of one after another.

## CPU, scheduler and memory

- Kernel tuned for the Cortex-A55 little cores; ThinLTO inlining limit applied
  (about 14% less code).
- No per-cgroup kernel memory accounting (`cgroup.memory=kmem,socket` restores
  it) and cheaper page faults (numbers above).
- Less work on every wakeup, idle entry and task switch (WALT-only and
  core_ctl-only bookkeeping, CAF mutex spin delay, MSM event timer, unused
  memory-latency IPIs), faster PM QoS updates.
- Little cores identified as Cortex-A55: dirty-bit erratum 1024718 handled and
  no Spectre-v2 firmware call on every process switch.
- 32-bit vDSO on LineageOS, DerpFest and crDroid; CLOCK_BOOTTIME in the 64-bit
  vDSO.
- zram: fast swap-in path kept with a writeback device, CVE-2024-26759 fix,
  LZ4 1.10, 3 GiB, page-cluster 0; zstd available (opt-in). kswapd stops
  escalating once nothing waits for memory.
- About 16 MB more free RAM (Wi-Fi packet log and its netlink log pool, GPU
  crash-dump buffers on LineageOS and DerpFest, unused drivers, DVB/TV tuners,
  external audio codec drivers and display bridges the phone lacks, SUSFS
  tables, smaller TCP sockets).
- 64-byte cache lines on LineageOS, DerpFest and PixelOS (the hardware's line
  size; crDroid already used it): small kmalloc caches are back, about 20 MB
  less unreclaimable slab after boot.
- schedutil applies a power-HAL boost or thermal limit at once (the forced
  update was held back by the 20 ms down rate limit).
- schedutil no longer counts real-time task time twice in the frequency
  request on LineageOS, DerpFest and PixelOS (crDroid runs WALT); RT-heavy UI
  and audio work should run at lower frequencies (not measured separately).
- Order-3 page blocks (Sultan Alsawaf; PixelOS had it): shorter zone-lock
  walks; on the phone no loss of high-order free pages, no compaction stalls.
- DerpFest: memory is no longer zeroed on every allocation by default
  (`init_on_alloc`), as on the other ROMs.
- Faster `/proc/<pid>/maps` (Sultan Alsawaf); the page allocator lets go of the
  zone lock between pages while refilling a per-CPU list.

## GPU and display

- Sultan Alsawaf's GPU and display hot paths (number above), atomic state
  recycling, SDE event logs off, vsync timer only with autorefresh, no
  per-vblank sysfs notification.
- GPU memory of killed apps freed off the real-time GPU thread; the GPU
  dispatcher runs at the display threads' real-time priority (16 instead of 2);
  display plane QoS registers are written only when they change.

## Networking

- BBR3 by default with fq pacing; CAKE (linux-6.1.y level) and fq_codel built.
- BBR3 rate-sample and fq pacing-status fixes; smaller BBR3 socket state.
- IPv6 routing: 33 upstream fixes for the backported route code (memory
  leaked per route on every network change, races, a use-after-free
  CVE-2024-26852); VPN: upstream fixes for the xfrm interface driver.
- Less per-packet work (radio idle timer, Wi-Fi DP trace off, unused CAF
  socket notifier gone); ChaCha20 NEON for IPsec/IKEv2 VPNs.

## Fixes

- Security: two adsprpc use-after-free bugs; 25 vendor fixes PixelOS lacked
  (incl. CVE-2024-43047); USB/HID 2025 fixes; heap overflow in the Goodix
  debug tool (now off); kgsl snapshot parser and mmap hardening; tfa98xx misc
  device bounds; bus-vote use-after-free; PCM control double free; taskstats
  NULL dereference; PSI poll use-after-free; rmnet changelink and IPv6
  parsing; camera user-copy errors.
- Wi-Fi and audio DSP: bounds checks when parsing frames from the access point
  (RMF disconnect, FILS auth, channel-switch wrapper, SAP SSID) and payloads
  from the audio DSP (q6afe, Elliptic ultrasound); two CLO send-path fixes in
  the Wi-Fi host driver; icnss PM count and regulator error handling.
- Wi-Fi: roam pre-auth wakelock on WoW wake, SAP assoc confirm without a
  session, every adapter checked for a connection in progress (hotspot
  handshakes), max tx power lookup.
- More fixes: Wi-Fi beacon MBSSID parsing bounds, six CLO Wi-Fi data path
  fixes, wrong-SSID hotspot (re)assoc requests rejected, bounds on privileged
  Wi-Fi inputs; UFS error paths from the Pixel 4a kernel; CPU frequency never
  set above the policy maximum by the fast switch; diag mask overflow; adsprpc
  invalid channel id; ION CMA error path; QRTR lock left held on an
  allocation failure; disabled thermal zones not touched on resume; rwlock
  writers take the lock with acquire ordering; shorter RCU sections in lock
  spinning; PixelOS secure video decoding keeps full-size input buffers.
- Stability: two Pixel 4a dwc3 USB crash fixes, stale touch frame after a
  failed read, RPMh batch check, UFS error paths and PM QoS count.
- SELinux stays enforcing (runtime permissive only in `selinux_develop`
  builds).

## Install and rollback

- Flash the zip for your ROM from recovery. It warns if the ROM looks
  different, keeps the current boot image in `/sdcard/Nebula/` (last two)
  and reads the partition back after writing.
- Rollback from recovery:
  `dd if=/sdcard/Nebula/boot-backup-<date>.img of=/dev/block/bootdevice/by-name/boot`,
  or flash your ROM's boot image.

## Also in this release

- Two more cgroup v2 freezer fixes and the clone(CLONE_PIDFD) error paths.
- UDP GSO/GRO and connected-UDP reuseport fixes from upstream; irq_work claim
  ordering fix; audio routing rejects negative app-type counts.
- Wi-Fi no longer copies every cloned TCP transmit buffer.
- The resume reason now names the wakeup interrupt (battery debugging).
- Task delay accounting is not built (unused on these ROMs).
- Lineage Hide now also hardens KernelSU's SELinux hide: apps can't probe
  privileged SELinux contexts through /sys/fs/selinux to detect root.
- Installer: tells the ROMs apart by their own version properties and also
  keeps the replaced boot image (gzipped) in /cache.

## Tested and not included

ADIOS (no gain over mq-deadline with writeback
throttling), LSE atomic operand prefetch and inlined spinlocks (no measurable
gain; inlining cost 2.1 MB of code), the Cortex-A76 erratum 1286807
workaround (every TLB flush doubled, +40-45% on a TLB-heavy microbenchmark;
the Pixel 4a ships it off), ThinLTO -O3 (larger kernel, no gain), and the rmqueue_bulk() zone-lock relax
(made 8 parallel page faults 30% slower).
