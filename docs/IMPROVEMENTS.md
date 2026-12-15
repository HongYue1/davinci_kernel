# Nebula kernel (davinci): changes and improvements

Source: `git log` of `master` and the review branches, plus the build and phone test notes.
Updated after every train or landing.

Last update: 2026-12-15 22:00 (Africa/Cairo). `master` = `d6ceecf` (train-3 landed and pushed to origin; history rewritten with your identity, hashes below are the new ones).

## Train-3 on the phone

Train-3 was RAM-booted on your phone (fastboot boot, nothing flashed). Checked there:
LSE atomics detected, fq on wlan0, zstd offered by zram, crc32/crc32c-arm64-ce active
(priority 200), SELinux Enforcing, `/dev/gtp_tools` gone, RPM sleep stats readable.
Only expected log noise (IPC logging off).
CI then built all 4 ROMs green (run 49580143500) and train-3 landed on `master` (`d6ceecf`).

## Status legend

| Status | Meaning |
|---|---|
| **landed** | On `master` at `d6ceecf` (train-3). CI run 49580143500 built all 4 ROMs (LOS 9m40, crDroid 11m47, DerpFest 12m04, PixelOS 11m02), config check 159/159, RAM-booted on your phone. |
| **seen on phone** | Checked on the train-3 boot (see below). |
| **train-5** | In the train-5 integration branch: LineageOS build passed, RAM-booted and A/B-tested on your phone; lands with train-5. |
| **review** | On a review branch, not in a train yet. |
| **A/B** | Waits for an on-device A/B test on your phone (you need to be present; each test image is about 17 MB). |
| **no change** | Looked at, measured or reasoned out, and decided against. |
| **open** | Filed, waiting for a decision or an owner. |

Commit hashes are the ones on `master` (after the rebase onto `review/c3-dedupe`).
"How to test" lists the check on the phone, unless it says build.

## Kernel performance and battery

| Change | Commit | Status | Perf / battery note | How to test |
|---|---|---|---|---|
| BORE: group entities (cgroups) no longer collect burst time forever. Before, app cgroups (top-app, fg, bg) were charged 10-1000x more vruntime than root-cgroup tasks as uptime grew | `f99bf73` | landed | Fairness fix: foreground apps stop losing CPU time to root tasks after long uptime | After >30 min uptime: UI jank (`dumpsys gfxinfo`, perfetto) with background load, `sched_bore=1` |
| BORE 5.1.0 as a selectable variant (`BORE_VARIANT=hybrid\|510`, workflow input `bore_variant`) next to the current hybrid port | `fa68493`, `5bf410f` | landed, A/B | Your decision: A/B both. Zip suffix `-bore510` | jank (perfetto), `am start -W` x5, hackbench in background; 30 min screen-on idle + video drain |
| PELT half-life 32 ms -> 16 ms (no WALT here, so schedutil follows PELT; ramps twice as fast) | `efb9af6` | landed, A/B | Snappier frequency ramp; some battery cost possible (higher average frequency) | `am start -W`, scroll jank, screen-on idle drain, 32 vs 16 |
| ARMv8.1 LSE atomics on (A76 and A55 both have them) | `10c443c` | landed, seen on phone | Cheaper atomics under contention. ThinLTO link checked: `__ll_sc_*` fallbacks keep their register contract | `dmesg \| grep -i lse` shows LSE on all 8 CPUs; boot |
| fq as default qdisc + fq_codel built, so BBR3 gets real pacing instead of TCP's internal timers | `a3f53b9` | landed, seen on phone (wlan0, rmnet_data0 children fq) | Neutral to slightly positive on battery (one qdisc timer instead of per-socket hrtimers). Also changes the cellular interface (rmnet mq children) | `tc qdisc show dev wlan0` / `rmnet_data0`, `ss -tin` pacing_rate, speedtest + ping under load, a VoWiFi call during a download |
| BBR2 dropped (dead next to BBR3, about 2.6k lines) | `70663c7` | landed, seen on phone (reno bbr bbr3 cubic) | None (no runtime path used it) | `cat /proc/sys/net/ipv4/tcp_available_congestion_control` still lists bbr, bbr3, cubic, reno |
| BBR3 patch kept the kernel's cubic fallback and default when TCP_CONG_ADVANCED is off; BBR2 default n | `97e2b54` | landed | None (Kconfig only) | build |
| CRC32/CRC32C crypto driver with ARMv8 CRC32/PMULL instructions (f2fs and ext4 metadata checksums go through it) | `1c286cb`, `9b96d5c` | landed, seen on phone | Fewer CPU cycles per checksum, no new wakeups | `/proc/crypto` lists `crc32-arm64-ce` and `crc32c-arm64-ce` (selftest passed); f2fs `/data` and ext4 `/` mount clean |
| zram can use zstd (CRYPTO_ZSTD on; lz4 stays the default) | `7a7609d` | landed, seen on phone | Opt-in. zstd packs more per page but compresses slower on A55; measure before switching | `cat /sys/block/zram0/comp_algorithm` lists zstd; compare `mm_stat` ratio and app-switch time lz4 vs zstd |
| erofs per-CPU high-priority decompression threads | `cc48b08` | landed | Lower read-fault latency, but only where a ROM mounts erofs. On your LOS, `/`, `/vendor`, `/product` are ext4, so it has no effect there | `ps -A \| grep erofs` (only on erofs ROMs); cold app launch |
| Debug trim: IPC_LOGGING and SELINUX_AVC_STATS off (others kept on purpose: SCHED_DEBUG gates sysctls init writes, PSI, tracing) | `727f486` | landed | Small gain on modem/IPA/USB traffic | 30 min cellular streaming + idle, batterystats, old vs new |
| Boeffla wakelock blocker ships with an empty default list (2 of 4 default names never matched; the live ones blocked Wi-Fi PNO/extscan wakelocks) | `d6ca999` | landed | Restores Wi-Fi reconnect with the screen off; the blocker still works if you set a list in sysfs | Wi-Fi reconnect with screen off after leaving and re-entering range; `/sys/class/misc/boeffla_wakelock_blocker/` present |
| page-cluster 0 on every ROM (zram swap-in reads one page, not 4-8) | `ca56262` | landed | Less wasted decompression on swap-in | `cat /proc/sys/vm/page-cluster` = 0 on PixelOS/DerpFest/crDroid |
| zram size override (3 GiB) now keeps input validation (a write of 0 or garbage is rejected again) | `52545a5` | landed | None | `cat /sys/block/zram0/disksize` = 3 GiB after boot |
| Dead swappiness=30 sed dropped (it matched nothing on LOS and fought the MGLRU patch's default) | `f525cff` | landed | None (ROM init sets swappiness) | `cat /proc/sys/vm/swappiness` |
| f2fs IO timeout: the sed only matched PixelOS; now parsed and asserted (raised to at least 6 ms, others kept) | `d7c2121` | landed | None | build log line "F2FS IO timeout: N ms -> M ms" |
| SoC sleep counters readable without debugfs (QTI_RPM_STATS_LOG), needed to measure battery A/Bs | `d3ca2cf` | landed, seen on phone | Measurement aid only | `cat /sys/power/system_sleep/stats` |
| Build speed: DEBUG_INFO off via fragment (Image.gz carries no DWARF) | `a054b08` | landed | Build time -33% cold, no runtime change | build |
| Display: drop the sde encoder's CPU0-1 pm_qos latency vote, held while the encoder is powered (any frame stream + 58 ms), which kept both cores in WFI under any redraw | `bd61042` | train-5 | CPU0-1 deep idle 0% -> 57-65% under light redraw, jank unchanged. The extra commit-state offload was dropped: it adds a worker wakeup per frame (its author reverted it too) and showed no gain | stopwatch idle run: per-CPU deep idle %, Settings scroll jank |
| GPU: raise the kgsl active CPU PM QoS vote to 1000 us (kernel-side default, AnyKernel3 does not flash the DT) | `0f09a66` | train-5 | With the display fix in, CPU3 deep idle 0% -> 65%, CPU2 56%, silver deep-idle time +39% vs train-3; jank: no regression (janky 0.13-0.40%, p50-p99 17/19/20/23 ms) | same as above |
| Tune the kernel for the A55 little cores (`-mcpu=cortex-a55`, duplicate -march dropped) instead of A76 | `a7e7eaf` | train-5 | RAM-boot A/B: launch median Settings 340 -> 333.5 ms, DocumentsUI 353 -> 357.5, Camera 280 -> 279, Contacts 52.5 -> 42 ms; jank p90 19 = 19 ms, janky 1.1 -> 1.0%; idle deep % per CPU equal within 3 points. Neutral to slightly better | `am start -W` medians, gfxinfo jank |

## Security

| Change | Commit | Status | Note | How to test |
|---|---|---|---|---|
| SELinux DEVELOP mode is opt-in (workflow input `selinux_develop`, default off): no runtime `setenforce 0` | `f990022` | landed, seen on phone (Enforcing) | Your decision. KernelSU needs nothing from DEVELOP | `getenforce` = Enforcing; `setenforce 0` fails; KSU modules work |
| adsprpc: two Qualcomm map lifetime UAF fixes, all ROMs | `ade6a05` | landed | None | DSP sensors, camera, audio |
| PixelOS: 25 vendor security fixes LOS already has (adsprpc CVE-2024-43047, kgsl, smcinvoke, npu, Wi-Fi OTA parsers, audio DSP, camera, memshare, IPA, USB) | `62fd76b` | landed | PixelOS only; battery none | PixelOS: GPU, camera, DSP sensors, Wi-Fi scan/connect on several APs, calls + recording, USB modes |
| Four 2025 upstream USB/HID fixes missing from openela 4.14 | `28dc077` | landed | Root or physical access only | adb, MTP, USB tethering, OTG keyboard |
| Goodix touch debug tool `/dev/gtp_tools` off (heap overflow in GTP_SEND_CONFIG; nothing uses it). First fix did not stick on LOS/DerpFest/crDroid; now set in a fragment merged after the device config | `a28a60e`, `1643075` | landed, seen on phone | None | `/dev/gtp_tools` absent; touch and double-tap work |
| kgsl patch relabeled: its ioctl owner check is hardening, not the CVE-2021-1905 fix (that fix is already in the ROM trees). Dead "pin GPU IRQ to CPU3" removed (the phone spreads it over CPU0-3 anyway) | `6fd1393`, `aaf4717` | landed | None | GPU apps, camera, video playback |
| Kernel taint hide moved out of the MGLRU patch into a labeled step (now on every ROM; writes still add taint, oops/dmesg keep real flags) | `8e1a782` | landed | None | `cat /proc/sys/kernel/tainted` = 0 |

## Build and CI

| Change | Commit | Status | Note |
|---|---|---|---|
| Every external input pinned in `scripts/sources.lock` (BakaSU, SUSFS/hooks, BBG, NoMount, Droidspaces, Lineage_Hide, ls_patches, AnyKernel3, Neutron clang) + weekly bump job | `c18e268`, `5ba10b2` | landed | You: allow Actions to create PRs (Settings > Actions > General) for the bump job |
| Fail-fast helpers (`scripts/lib.sh`), checked make/defconfig return codes, logs on failure, build fails without Image.gz | `c18e268` | landed | |
| Strict config check: every option the scripts ask for must end up in `out/.config` (per-ROM IGNORE lines) | `c18e268`, `0721621` | landed | A ROM update that drops a requested option now fails the weekly build instead of shipping |
| Token scope (build job read-only), SHA256SUMS.txt with releases, timeouts, concurrency | `c18e268`, `a054b08` | landed | |
| ccache basedir/sloppiness, ThinLTO cache, 1 GB ccache per ROM (10 GB cache cap) | `a054b08`, `d1c6280` | landed | Warm rebuild 254 s -> 54-66 s with the ThinLTO cache (sandbox, 4 vCPU, LOS). The -33% cold build comes from DEBUG_INFO off |
| Reusable `build.yml` (normal.yml/test.yml no longer duplicate 300 lines) | `7a6d684` | landed | |
| Local Docker/WSL2 build matching CI (`local-build.sh`, `docker/Dockerfile`) | `517e505`, `b278b95` | landed | |
| `.gitattributes`: LF for scripts, patches byte-exact | `e85fe52` | landed | |
| `tools/ci-train.sh`: push a branch, dispatch test.yml, report results via gh, no artifact downloads | `66680ef` | landed | Blocked until you enable Actions on the fork once (https://github.com/HongYue1/davinci_kernel/actions) |
| PixelOS build break fixed: Droidspaces waitid backport added a duplicate `pidfd_pid()` | `c66ef2b` | landed | |
| Charger: `dump_stack()` on every input_suspend write (smb5-lib.c:2914) removed: dmesg spam and CPU cost for charge-limit apps; meltdown sysfs no longer says Vulnerable on Kryo 470 (cosmetic) | `b0f2492`, `dfdede2` | train-5 | `review/c5-small`, in train-5 |
| AnyKernel3 overlay: ROM warning, boot backup on internal storage, kernel-only flash, readback verify | `5807c0e` | train-5 | `review/c4-ak3`, in train-5. Not yet tested in a real recovery; an on-device flash and restore test is still to do |

## Patch hygiene

| Change | Commit | Status | Note |
|---|---|---|---|
| All in-repo patches apply with fuzz 0 and no offsets on all 4 ROM heads (BORE was made on top of MGLRU but applied before it; one fuzzed hunk had deleted the wrong line) | `498a97a` | landed | Checked with a per-ROM harness on lineage-24.0, seventeen-qpr2, 17, 17.0 |
| In-repo patches now applied strictly at fuzz 0 (a ROM bump that moves context fails loudly); remote patches keep fuzz 5 with a warning; no `*.orig` files left in the tree | `ac7ccf6` | landed | Remaining fuzz: SUSFS (remote, lands right today), SSR a96d75e8 on crDroid (fuzz 2, lands right) |
| `fix_lto.patch` skipped by content where the tree already has the fix (was "already applied" only by luck of fuzz) | `be9f7e7` | landed | Inert today (MODVERSIONS off) |
| LZ4 1.10 port: `LZ4_compress_destSize` took 16 KiB of stack (the whole kernel stack); now uses the caller's work memory like the old kernel API | `63b7a23` | landed | No caller today; latent overflow removed |

## Waiting for an on-device A/B

| Idea | What is compared | Perf / battery expectation |
|---|---|---|
| Make the ThinLTO import limit 5 actually apply (it sat in a variable 4.14 never reads, so the LLVM default 100 is used) | A vs import limit 5 | .text -13%, Image.gz -11% (less I-cache pressure on A55, maybe less inlining); next train |
| CPU min-frequency floor at the most efficient OPP (little 768 MHz, big 806 MHz; 300/576 MHz cost more energy per cycle) | stock vs floor: light use, video, screen-off drain, jank | Battery gain expected, perf neutral or better |
| I/O scheduler: cfq (slice_idle 0) vs deadline + WBT | fio/AndroBench rand4k under background write, app launch while installing | Keep cfq unless measured better (cfq disables WBT) |
| UFS PM QoS: every I/O burst votes 67 us on all six little cores for the burst + 10 ms (WFI only, no power collapse) | pm_qos enable / latency / unvote timeout vs I/O p99 latency | Battery gain on light I/O expected; I/O tail latency must not regress |
| cfq tunables for UFS: group_idle still 8 ms (the ROM zeroes only slice_idle), quantum 8, target_latency 300 ms, fifo_expire_sync / slice_sync | runtime A/B of the tunables vs I/O p99 and app launch | Less idling between requests; small battery effect |
| Memory tunables: swappiness 60 vs 100, watermark_scale_factor 10 vs 50, lru_gen min_ttl_ms 0 vs 1000 (runtime, no rebuild) | app reloads, refaults, launch time, battery | Fewer app reloads vs more reclaim work; pick by measurement |
| SCHEDSTATS: init turns `sched_schedstats` on, so it costs something | `echo 0 > /proc/sys/kernel/sched_schedstats` vs 1: hackbench, gfxinfo | Small |

## Decided: no change

| Idea | Why |
|---|---|
| LZ4 NEON decompressor from the PixelOS tree (lz4armv8) for zram | Measured on your phone: 0.92x on A55 (slower), 1.05x on A76. Most swap-ins run on little cores. Kept LZ4 1.10 C |
| Kernel CPU input boost | LOS libperfmgr already boosts on touch and launch; a kernel boost would double-boost and cost battery |
| Unlocking more hardware (panel refresh overclock, DC dimming, audio gain, vibration strength, charge limit/bypass, HW RNG) | Reviewed: nothing worth unlocking; you said no panel overclock |
| Polly loop optimizer | Finds no profitable loop nests in kernel code (0 SCoPs at default heuristics) |
| `-fno-plt` / `-fno-semantic-interposition` | No-op: kernel C is built `-fno-PIE -fno-pic` |
| Clang PGO / AutoFDO / Propeller, HZ=1000 (CachyOS-style) | Not done (your call): no CoreSight ETM on this phone (secure boot, no coresight nodes); IP-sample AutoFDO works but needs a debug profiling image and a device session per ROM refresh. Propeller has no arm64 support in 4.14. HZ=1000 is a desktop choice, 300 kept for tick power |
| Default qdisc CAKE | CAKE stays built (you added it), fq is the default because it paces BBR3 |
| kgsl owner check on mmap paths | The real CVE-2021-1905 fixes are already in the ROM trees |
| Turn off RCU expedited grace periods (DT bootargs keep them on) | A/B on your phone: rcu_expedited=0 did not reduce IPIs, screen on (8.1k/6.0k vs 6.1k/4.2k) or screen off. Kept as is |
| SSR patches | No-op on LOS after boot (rc writes restart levels); no fix needed, comment wording only |

## Open (in work or waiting for a decision)

| Item | State |
|---|---|
| Clang hardening: INIT_STACK_ALL_ZERO, SHADOW_CALL_STACK | Parked as opt-in. ~0-1% CPU; SCS needs a boot test (any asm using x18 crashes) |
| Droidspaces turns on NF_TABLES core with no families (dead, attack surface) | Do you want nftables inside Droidspaces containers? If not, drop it |
| schedutil iowait boost cap is one absolute frequency for both clusters | Low value; keep or make it relative per cluster |
| F2FS compression: unused on LOS/DerpFest/crDroid, but PixelOS needs it (fstab fscompress + compress_extension); guard it in config-expect so it is never dropped | Guard only; no change for the other ROMs |
| f2fs: every directory xattr write (each mkdir's SELinux label) forces a full checkpoint on the next fsync; port upstream aaf8c0b9 (crDroid already has it) | `7eb1f04` on `review/k3-f2fs-cp`, in train-5: applies at fuzz 0 on LOS/DerpFest/PixelOS, crDroid skipped, f2fs builds; fewer checkpoints = less flash writing and fsync latency |
| 5 GHz Wi-Fi and hotspot stop working right after GApps setup (fine without GApps) | Investigating: suspect the country code / regulatory domain set during setup; needs logs from a GApps install |
| UFS clock-ungate work runs on a normal-priority kworker on LOS/DerpFest (PixelOS/crDroid and upstream 5.11 use WQ_HIGHPRI); clocks gate after 10 ms idle, so it sits on the first-I/O-after-idle path | `bc29343` on `review/k3-f2fs-cp`, in train-5: applies at fuzz 0 on LOS/DerpFest, ufshcd builds. Faster first I/O after idle, no battery cost expected |
| Quick Settings tile app 'Torch strength' (cycles torch current via su, clamped to max_brightness; long-press flash boost) | `cb7554e` on `review/torch-tile`; separate APK, not part of the kernel. Review fixes are in: only SystemUI can open the boost (STATUS_BAR_SERVICE), boost at most every 30 s, signing key kept out of git |

## Review coverage

Which parts of the kernel and the build were reviewed, and how deep.
Depth: **code** = source read in a ROM tree (LOS lineage-24.0 unless noted, often all 4 ROMs),
**config** = Kconfig/.config only, **device** = checked on your phone (read-only dumps or A/B).

| Area | Depth | Not covered yet |
|---|---|---|
| Scheduler: BORE, CFS, PELT, schedtune, RT | code, device (sched sysctls, A/B pending) | EAS placement under real load (needs traces) |
| cpufreq / schedutil, CPU frequency floors | code, device | |
| cpuidle (lpm-levels), thermal (msm thermal/LMH), EAS energy model | code (DT), device | thermal-engine userspace config |
| RCU | code (DT bootargs), device A/B | |
| Memory: MGLRU, reclaim, compaction, PSI/LMK, swap | code (42-file MGLRU audit), device | |
| zram / zsmalloc / LZ4 / zstd | code, device bench | |
| f2fs | code, device (mount options) | GC tuning under load |
| erofs, ext4 | code (erofs), config (ext4) | ext4 (/ /vendor /product, low value) |
| Block layer, UFS, I/O scheduler | code, device (scheduler) | UFS ICE / inline crypto path |
| Networking: TCP CC (BBR3), qdisc (fq/CAKE), netfilter | code, device (tc, cc list) | |
| Data path: IPA, rmnet, QMI, modem | in work | |
| GPU: kgsl, devfreq, GPU QoS | code, device A/B | |
| Display / DRM: msm sde, DSI panel, backlight/HBM | in work | |
| Camera and video (cam_*, msm_vidc) | in work | vidc0 probe -22 seen on the train-3 boot |
| Audio (wcd937x, q6 DSP), Bluetooth | in work | |
| Wi-Fi (qcacld) | code (security backports), user issue | driver power/perf |
| Touch (Goodix) | code | fingerprint driver |
| Charger, power supply, wakeup sources, suspend | code, device (wakeup dump, RPM stats) | |
| Security / CVE backports (adsprpc, kgsl, smcinvoke, npu, USB/HID) | code, cross-ROM diff | full Android security bulletin sweep for LOS/DerpFest/crDroid |
| SELinux, kernel hardening | code, device (Enforcing) | |
| CPU errata / mitigations | code, device (MIDRs) | |
| Crypto | code, device (/proc/crypto) | |
| Compiler flags, LTO, PGO | build A/B (sizes, llvm-mca), device A/B pending | |
| Debug config trim | config, code | |
| In-repo patches (fuzz, placement), external patch application | code, 4-ROM harness | |
| KernelSU, SUSFS, hooks, Lineage_Hide, NoMount, ReKernel, Baseband Guard | partial | their own code (pinned, not audited) |
| Droidspaces | code | |
| Build scripts and CI | code, CI runs | |
| AnyKernel3 flashing | code, qemu harness | real recovery flash + restore test |

Not reviewed by anyone yet: sensors (SSC/ADSP sensor path), NFC, IOMMU/ION/DMA-BUF memory paths, binder, USB gadget beyond the 2025 fixes, vendor firmware loading.

## Your decisions so far

- SELinux DEVELOP: off by default, opt-in via workflow input.
- BORE: A/B the 5.1.0 port against the fixed hybrid, as a selectable variant.
- CI: review branches may be pushed to your fork and test.yml dispatched.
- Goal: squeeze performance while keeping battery life in mind; every perf change carries a battery note and a test plan.
