#!/bin/bash
echo "- Applying device specific patches for $DEVICE_IMPORT..."

# apply_patches comes from scripts/lib.sh (fuzz policy: PATCH_FUZZ, STRICT_PATCHES)

# Shared patches for 4.14
LTO_PATCH="$(raw_url TheSillyOk/kernel_ls_patches "$LS_PATCHES_REF" fix_lto.patch)"
KPATCH_PATCH="$(raw_url TheSillyOk/kernel_ls_patches "$LS_PATCHES_REF" kpatch_fix.patch)"

# Apply LTO and kpatch patches for 4.14
echo "-- Applying LTO patches..."
# PixelOS, DerpFest and crDroid already carry this Makefile.build change (other
# whitespace, so the patch only reverse-matches with fuzz 3): detect it by content.
if grep -q 'wildcard $(n).symversions' scripts/Makefile.build; then
    echo "-- LTO symversions fix already in tree, skipping: fix_lto.patch"
else
    apply_patches "$LTO_PATCH"
fi

echo "-- Applying KPATCH patches..."
apply_patches "$KPATCH_PATCH"

# sm7150 little cores are Kryo 4xx Silver (part 0x805, Cortex-A55 r1p0), unknown
# to the CAF errata lists: apply A55 erratum 1024718 (no HW dirty bit) and mark
# them Spectre-v2 safe (no firmware SMC on every mm switch). Mainline backport.
echo "-- Applying Kryo 4xx Silver errata/Spectre-v2 list fix..."
apply_patches "scripts/goodies/patches/arm64/kryo4xx-silver.patch"

# Small hot-path speedups: backports of Sultan Alsawaf's sync_file, ashmem,
# mbcache and kernfs patches, which PixelOS and crDroid already carry for this
# device; trees that already have one skip it.
echo "-- Applying sync_file, ashmem, mbcache and kernfs speedups..."
apply_patches "scripts/goodies/patches/fs-speedups/sync_file.patch" \
              "scripts/goodies/patches/fs-speedups/ashmem.patch" \
              "scripts/goodies/patches/fs-speedups/mbcache.patch"
case "$ROM_IMPORT" in
    pixelos) ;; # has its own 4 KiB variant of the kernfs change
    crdroid) apply_patches "scripts/goodies/patches/fs-speedups/kernfs-crdroid.patch" ;;
    *)       apply_patches "scripts/goodies/patches/fs-speedups/kernfs.patch" ;;
esac

# /proc/<pid>/maps: line headers without seq_printf (Sultan Alsawaf's sm8150
# kernel); PixelOS has the speed-up but not its fix for the device minor.
echo "-- Applying /proc/<pid>/maps fast path..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/proc/maps-majmin-pixelos.patch"
else
    apply_patches "scripts/goodies/patches/proc/maps-fast.patch"
fi

# BBR3 congestion control for 4.14
echo "-- Applying BBR3 patch..."
BBR3_DIR="scripts/goodies/patches/bbr3"
if [ "$ROM_IMPORT" = "pixelos" ]; then
    # PixelOS's own tcp_rate.c has the stale send-phase timestamp: fix it on top
    apply_patches "$BBR3_DIR/pixelos.patch" "$BBR3_DIR/pixelos-rate-sendphase.patch"
else
    apply_patches "$BBR3_DIR/lineageos.patch"
fi

# CAKE qdisc (v6.1 backport for 4.14)
echo "-- Applying CAKE patch..."
apply_patches "scripts/goodies/patches/cake/cake.patch"
# linux-6.1.y sch_cake fixes the backport predates (host count OOB, qlen accounting)
apply_patches "scripts/goodies/patches/cake/cake-6.1y-fixes.patch"

# UDP GSO/GRO backport (UDP_SEGMENT, plain UDP GRO): the upstream fixes that
# followed it (skb leak on UDP_SEGMENT errors, dropped single-segment sends,
# GRO length checks, no GRO socket lookup unless a socket wants UDP GRO)
echo "-- Applying UDP GSO/GRO fixes..."
apply_patches "scripts/goodies/patches/net/udp-gso-gro-fixes.patch"

# xt_IDLETIMER (netd radio-idle rules on every rx/tx packet): push the timer out
# at most once per jiffy instead of lock + clock read + mod_timer per packet
echo "-- Applying xt_IDLETIMER once-per-jiffy patch..."
apply_patches "scripts/goodies/patches/net/idletimer-once-per-jiffy.patch"
# SO_REUSEPORT backport: upstream fixes for connected UDP groups (hash fallback
# bound, has_conns kept on grow and set under reuseport_lock)
echo "-- Applying reuseport fixes..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/net/reuseport-fixes-pixelos.patch"
else
    apply_patches "scripts/goodies/patches/net/reuseport-fixes.patch"
fi
# sch_fq (default qdisc): mark sockets fq-paced when their flow is classified,
# so BBR3 does not keep TCP internal pacing hrtimers on reused flows (upstream
# bb3d0b8bf5be; sch_fq.c is the same on all 4 ROMs)
echo "-- Applying sch_fq pacing status fix..."
apply_patches "scripts/goodies/patches/net/fq-pacing-status.patch"
# IPv6 routing: the trees carry a v4.18-level fib6_info backport without the
# upstream fixes that followed it (per-route percpu/metrics/lwtstate leaks,
# rt->from races and NULL derefs, ip6_route_mpath_notify UAF, siphash for the
# exception table). Same files on all 4 ROMs.
echo "-- Applying IPv6 fib6_info route fixes..."
apply_patches "scripts/goodies/patches/net/ipv6-fib6-fixes.patch"

# xfrm interfaces (IPsec VPN tunnels): the driver is at v4.19.0 in all 4 trees,
# without the 4.19.y fixes (leak on creation, netns oops/list corruption,
# changelink corruption, PMTU, if_id 0)
echo "-- Applying xfrm interface fixes..."
apply_patches "scripts/goodies/patches/net/xfrmi-fixes.patch"

# Blind cross-app uid liveness oracle (aerath-stuff/fgetpriority port)
echo "-- Applying fgetpriority patch..."
apply_patches "scripts/goodies/patches/fgetpriority/find_user-blind.patch"

# gt9886 touch: a failed frame read or a gesture IRQ re-reported the previous frame
echo "-- Applying goodix touch stale event fix..."
case "$ROM_IMPORT" in
    lineageos|derpfest) apply_patches "scripts/goodies/patches/input/goodix-stale-event.patch" ;;
    *)                  apply_patches "scripts/goodies/patches/input/goodix-stale-event-crdroid.patch" ;;
esac

# Restart crashed subsystems instead of panicking the kernel
SSR_REPO="https://github.com/tbyool/android_kernel_xiaomi_sm6150/commit"
SSR_PATCH1="$SSR_REPO/a96d75e8fae4.patch"
SSR_PATCH2="$SSR_REPO/058cc89de375.patch"
SSR_PATCH3="$SSR_REPO/1bcf2ac53da3.patch"
SSR_PATCH4="$SSR_REPO/eaaff4d2092e.patch"
echo "-- Disabling panic on subsystem crash..."
apply_patches "$SSR_PATCH1"
apply_patches "$SSR_PATCH2"
apply_patches "$SSR_PATCH3"
apply_patches "$SSR_PATCH4"

# Page allocator: rmqueue_bulk() lets go of zone->lock between pages when another
# CPU waits for it (Sultan Alsawaf's sm8150 kernel); PixelOS already has it.
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying rmqueue_bulk zone lock relax..."
    apply_patches "scripts/goodies/patches/mm/rmqueue-bulk-relax.patch"
fi

# Scheduler, memory and GPU feature ports
# BORE_VARIANT: hybrid (default, in-repo port) or 510 (BORE 5.1.0 semantics:
# burst score lowers the load weight like nice, vruntime is not rescaled)
BORE_VARIANT="${BORE_VARIANT:-hybrid}"
case "$BORE_VARIANT" in
    hybrid) BORE_DIR="scripts/goodies/patches/bore" ;;
    510)    BORE_DIR="scripts/goodies/patches/bore510" ;;
    *)      echo "Fatal: unknown BORE_VARIANT=$BORE_VARIANT (hybrid|510)"; exit 1 ;;
esac
echo "-- Applying BORE scheduler patch ($BORE_VARIANT)..."
apply_patches "$BORE_DIR/$ROM_IMPORT.patch"

# Suspend: wakeups are cleared before the PM_SUSPEND_PREPARE notifiers instead of
# after them, a wakeup while freezing aborts at once, and the freeze timeout is
# 1 s instead of 20 s (Sultan Alsawaf's sm8150 kernel). PixelOS has all three,
# crDroid the timeout.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying suspend freezer fixes..."
        apply_patches "scripts/goodies/patches/power/freezer-timeout.patch" \
                      "scripts/goodies/patches/power/freezer-wakeups.patch" ;;
    crdroid)
        echo "-- Applying suspend freezer wakeup fixes..."
        apply_patches "scripts/goodies/patches/power/freezer-wakeups.patch" ;;
esac

if [ "$ROM_IMPORT" != "pixelos" ] && [ "$ROM_IMPORT" != "derpfest" ]; then
    # PixelOS and DerpFest already ship their own MGLRU backport
    echo "-- Applying MGLRU patch..."
    apply_patches "scripts/goodies/patches/mglru/$ROM_IMPORT.patch"
fi

# kswapd: while no allocation is waiting for it, restart each reclaim pass at the
# lowest scan priority instead of escalating (Sultan Alsawaf's floral change;
# PixelOS already carries it).
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying kswapd early stop..."
    apply_patches "scripts/goodies/patches/kswapd/$ROM_IMPORT.patch"
fi

echo "-- Applying schedutil iowait boost cap patch..."
apply_patches "scripts/goodies/patches/schedutil/$ROM_IMPORT.patch"

# Without WALT, schedutil adds rq->rt_avg (RT, deadline, IRQ time) to a CPU
# utilization whose CAF cpu_util() already holds the RT PELT signal, so RT
# time went into the frequency request twice: CFS util plus the larger of the
# two RT terms instead. crDroid runs WALT.
if [ "$ROM_IMPORT" != "crdroid" ]; then
    echo "-- Applying schedutil RT accounting fix..."
    apply_patches "scripts/goodies/patches/schedutil/rt-once.patch"
fi

# PSI: wake_up_pollfree() when a polled trigger goes away (upstream c2dbe32d5db5)
echo "-- Applying PSI trigger pollfree fix..."
apply_patches "scripts/goodies/patches/psi/trigger-pollfree.patch"

# No WALT pred-load rq lock in try_to_wake_up(), lpm idle event log off by
# default (lpm_levels.debug_events=1 turns it back on), and no sched_avg.c
# nr_running sums on every enqueue/dequeue (only WALT/core_ctl read them;
# without them the lpm_levels.bias_hyst knob has no effect, as on PixelOS).
# PixelOS has all three.
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying wakeup/idle path overhead patch..."
    apply_patches "scripts/goodies/patches/sched-overhead/$ROM_IMPORT.patch"
    # vmstat fold only when the tick stops, not on every idle entry (upstream 62cb1188ed86)
    apply_patches "scripts/goodies/patches/sched-overhead/quiet-vmstat-nohz.patch"
fi

# schedutil: the forced update after a cpufreq limits change (next_freq =
# UINT_MAX) was held back by down_rate_limit_us as if it were a decrease, so
# DVFS froze for up to 20 ms after every boost. PixelOS has the mainline code.
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying schedutil limits-change rate limit fix..."
    apply_patches "scripts/goodies/patches/schedutil/$ROM_IMPORT-limits.patch"
fi

# memlat: one parallel IPI per busy CPU instead of one synchronous IPI per
# perf event (LOS and DerpFest share the stock CAF driver; crDroid and
# PixelOS carry a different, already optimised version)
if [ "$ROM_IMPORT" = "lineageos" ] || [ "$ROM_IMPORT" = "derpfest" ]; then
    echo "-- Applying memlat parallel counter read patch..."
    apply_patches "scripts/goodies/patches/memlat/common.patch"
fi

# memcg: no kernel (slab) or socket memory accounting by default, as with
# cgroup.memory=nokmem,nosocket (AnyKernel3 keeps the ROM's command line);
# cgroup.memory=kmem / =socket turn it back on. Same code on all four ROMs.
echo "-- Applying memcg nokmem/nosocket default..."
apply_patches "scripts/goodies/patches/memcg/nokmem-default.patch"

# 32-bit vDSO (arm64 compat vDSO, C vgettimeofday shared with the 64-bit vDSO,
# kuser helpers split out): without it every clock_gettime()/gettimeofday()
# from a 32-bit process is a syscall. PixelOS already ships it; built with
# clang --target=arm-linux-gnueabi, so no 32-bit GCC is needed.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying 32-bit vDSO patch..."
        apply_patches "scripts/goodies/patches/vdso/common.patch" ;;
    crdroid)
        echo "-- Applying 32-bit vDSO patch..."
        apply_patches "scripts/goodies/patches/vdso/crdroid.patch" ;;
esac
# CAF CMA pcp list: every anonymous fault tried to refill the (empty) CMA list
# under zone->lock first, in zones without free CMA too; skip that (all 4 ROMs)
echo "-- Applying CMA pcp refill skip..."
apply_patches "scripts/goodies/patches/mm/cma-pcp-empty.patch"
# scatterlist chunks from kmalloc instead of a raw buddy page (Sultan Alsawaf's
# floral kernel; PixelOS has it)
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying scatterlist kmalloc chunks..."
    apply_patches "scripts/goodies/patches/mm/sg-kmalloc.patch"
fi
# zram swap-in without the swap cache: pin the entry so two threads cannot map a
# stale page (upstream 13ddaf26be32, CVE-2024-26759); PixelOS has SPF labels
echo "-- Applying skip-swapcache swap-in race fix..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/mm/swapin-race-pixelos.patch"
else
    apply_patches "scripts/goodies/patches/mm/swapin-race.patch"
fi
# zram with a backing device (Android idle writeback) stays synchronous: reads of
# written-back slots wait in ->rw_page() instead of dropping the swap fast path
echo "-- Applying zram synchronous backing-device reads..."
apply_patches "scripts/goodies/patches/mm/zram-wb-sync.patch"
# order-3 pageblocks instead of MAX_ORDER-1 without hugetlb pages: shorter
# zone->lock walks (Sultan Alsawaf's floral kernel; PixelOS has it)
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying smaller pageblock order..."
    apply_patches "scripts/goodies/patches/mm/pageblock-order.patch"
fi

echo "-- Applying kgsl patch: high-prio workqueue, ioctl fd-owner check (hardening)..."
apply_patches "scripts/goodies/patches/kgsl/$ROM_IMPORT.patch"

# Small GPU/display fixes, same code on all ROMs: the dsi doze_mode sysfs read
# returned an uninitialized stack value with the panel off, and kgsl's
# MAP_USER_MEM aligned 64K..1M buffers to 64 bytes (SZ_64 typo for SZ_64K),
# so they could not use 64K GPU SMMU pages.
echo "-- Applying display/doze-mode-init and kgsl-map-align..."
apply_patches "scripts/goodies/patches/display/doze-mode-init/common.patch"
apply_patches "scripts/goodies/patches/kgsl-map-align/common.patch"

# Display: recycle the atomic state allocations (state, CRTC/plane/connector
# arrays and the commit work, ~2 KB) through a lock-less list instead of
# kzalloc/kfree on every commit, and end the commit (waking the next one)
# before the old state is put (Sultan Alsawaf's floral 92b8147b5894). crDroid
# carries the older commit-cleanup offload instead, so it is skipped there.
if [ "$ROM_IMPORT" != "crdroid" ]; then
    echo "-- Applying display/atomic-recycle..."
    apply_patches "scripts/goodies/patches/display/atomic-recycle/common.patch"
fi

# Display: every vblank called sysfs_notify() on the CRTC vsync_event node,
# which queues a kworker (kernfs_mutex, inode lookups, fsnotify) from the MDSS
# IRQ 60 times a second while vsync is on; nothing on the device polls the node
# (no open file descriptors on it). The node stays readable. Same on all ROMs.
echo "-- Applying display/vsync-notify-off..."
apply_patches "scripts/goodies/patches/display/vsync-notify-off/common.patch"

# kgsl dispatcher worker at the display commit threads' FIFO priority (16, as
# Sultan's floral and PixelOS) instead of 2, level with SurfaceFlinger/audio.
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying kgsl worker priority patch..."
    apply_patches "scripts/goodies/patches/kgsl/worker-prio.patch"
fi

# kgsl GPU-fault snapshot IB parser: recursion limit, packet bounds, header
# read once (CLO a99bae96, d0111dc8, d3f61ab3). crDroid and PixelOS do not
# build the snapshot code.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying kgsl IB parser hardening..."
        apply_patches "scripts/goodies/patches/kgsl/cp-parser-hardening.patch" ;;
esac

# kgsl: mmap limited to the opening process like the ioctls, and no map_count
# update on an entry that is being freed (CLO cf0cc17f, 76e43c64). All ROMs.
echo "-- Applying kgsl mmap owner check..."
apply_patches "scripts/goodies/patches/kgsl/mmap-owner.patch"

# kgsl: no GPU fault snapshot memory (2 MB + ~450 KB crash dumper buffers held
# forever for a root-only dump); crDroid and PixelOS do not build snapshot.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying kgsl snapshot-off..."
        apply_patches "scripts/goodies/patches/kgsl/snapshot-off.patch" ;;
esac

# Display: drop the sde encoder's 300 us CPU_DMA_LATENCY vote on CPU0-1 (held
# them in WFI for every frame stream); PixelOS and crDroid ship without it.
if [ "$ROM_IMPORT" = "lineageos" ] || [ "$ROM_IMPORT" = "derpfest" ]; then
    echo "-- Applying display sde pm_qos removal..."
    apply_patches "scripts/goodies/patches/display/sde-pmqos/$ROM_IMPORT.patch"
fi

# Display: the SDE rotator holds a 75 us CPU_DMA_LATENCY vote on CPU0-3 while
# any rotator session is open (inline rotation of 90/270-degree layers:
# landscape video, games), keeping those cores out of power collapse; PixelOS
# and crDroid ship without it.
if [ "$ROM_IMPORT" = "lineageos" ] || [ "$ROM_IMPORT" = "derpfest" ]; then
    echo "-- Applying display rotator pm_qos removal..."
    apply_patches "scripts/goodies/patches/display/rot-pmqos/$ROM_IMPORT.patch"
fi

# Display and GPU driver hot paths: less CPU work per frame in the SDE
# commit/IRQ path and per submission in kgsl, from Sultan Alsawaf's sm8150 4.14
# kernel. Each ROM gets the subset its tree does not carry yet (crDroid and
# PixelOS already ship most of it).
for p in display/sde-hotpath display/sde-qos-remap kgsl-hotpath kgsl-ioctl-wake; do
    if [ -f "scripts/goodies/patches/$p/$ROM_IMPORT.patch" ]; then
        echo "-- Applying $p..."
        apply_patches "scripts/goodies/patches/$p/$ROM_IMPORT.patch"
    fi
done

# Display: every DSI kickoff armed the SDE vsync event timer, whose work only
# acts while panel autorefresh is on (it is off here) but still woke the FIFO
# crtc_event thread and took the SDE power mutex once per frame. Arm it only
# with autorefresh on, and compute its expiry from jiffies (it was an absolute
# monotonic time, so the timer fired on the next tick). Same code on all ROMs.
echo "-- Applying display/sde-vsync-timer..."
apply_patches "scripts/goodies/patches/display/sde-vsync-timer/common.patch"

# kgsl: while the GPU is awake, kgsl holds a CPU_DMA_LATENCY vote on the CPU that
# handles its IRQ (pm-qos-active-latency, 67 us in the sdmmagpie DT). That only
# allows WFI, so the CPU never power-collapses during light redraw. Raise the
# active vote to 1000 us so silver C3/C4 (exit 901/915 us) stay available; the
# short wake-up vote is unchanged and sysfs pmqos_active_latency still works.
# AnyKernel3 does not flash the DT, so this goes into the driver.
ADRENO_C=drivers/gpu/msm/adreno.c
KGSL_ACTIVE_QOS_US=1000
if [ -f "$ADRENO_C" ] && grep -q '"qcom,pm-qos-active-latency"' "$ADRENO_C"; then
    echo "-- Raising the kgsl active PM QoS vote to ${KGSL_ACTIVE_QOS_US} us..."
    awk -v us="$KGSL_ACTIVE_QOS_US" '
        /"qcom,pm-qos-active-latency"/ { seen = 1 }
        seen && !done && /pm_qos_active_latency = [0-9]+;/ {
            print
            print "\tif (device->pwrctrl.pm_qos_active_latency < " us ")"
            print "\t\tdevice->pwrctrl.pm_qos_active_latency = " us ";"
            done = 1
            next
        }
        { print }
    ' "$ADRENO_C" > "$ADRENO_C.nebula" && mv "$ADRENO_C.nebula" "$ADRENO_C"
    grep -q "pm_qos_active_latency < $KGSL_ACTIVE_QOS_US" "$ADRENO_C" \
        || die "adreno.c: kgsl active PM QoS clamp not applied"
else
    gh_warn "adreno.c: qcom,pm-qos-active-latency parsing not found, kgsl PM QoS left as is"
fi

# kgsl: GPU memory freed on a timestamp (GPUMEM_FREE_ON_TIMESTAMP, GPUOBJ_FREE)
# was released on the SCHED_FIFO kgsl-events worker that also signals fences,
# so freeing a large buffer (app close, LMK kill) delayed every app's frames.
# Run those frees on a normal-priority worker (Google's Pixel 4a kernel does the
# same). PixelOS signals events from a normal workqueue already.
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying kgsl-lowprio-free..."
    apply_patches "scripts/goodies/patches/kgsl-lowprio-free/common.patch"
fi

# PixelOS lags LineageOS on vendor security fixes for the same SoC (adsprpc
# CVE-2024-43047, kgsl, smcinvoke, npu, Wi-Fi, audio DSP, camera, usb).
# Refreshed LOS commits; already-present ones are skipped. Must run before the
# adsprpc fixes below, whose pixelos.patch is made on top of this series.
if [ "$ROM_IMPORT" = "pixelos" ]; then
    echo "-- Applying PixelOS vendor security backports..."
    apply_patches scripts/goodies/patches/security/pixelos/*.patch
fi

# Camera: CAM_DBG is an out-of-line call at each of its 2045 sites (many per
# frame, 33 in the IFE/CSID IRQ controller) that evaluates its arguments and
# only then checks a debug mask nobody sets; compile it out (errors stay).
# crDroid already stubs the whole camera log API (Sultan's floral
# 014e55f2d019); the patch applies there too and changes nothing.
echo "-- Applying camera CAM_DBG stub..."
apply_patches "scripts/goodies/patches/camera/dbg-stub.patch"

# AFE APR callback: the rest of CLO's payload size checks (only the V3 part is
# in the trees) and a size check for ultrasound replies. After the PixelOS
# series above, which brings PixelOS's q6afe.c to the LOS state.
echo "-- Applying q6afe payload size checks..."
apply_patches "scripts/goodies/patches/audio/q6afe-payload-size.patch"
# Elliptic ultrasound: no user copy under its IRQ-safe fifo lock, debug-level
# logs for every DSP message (same files on all four ROMs)
echo "-- Applying Elliptic ultrasound fixes..."
apply_patches "scripts/goodies/patches/audio/elliptic-fixes.patch"

# f2fs: LineageOS, DerpFest and crDroid ship f2fs-stable linux-4.14.y of May 2020;
# about 420 later 4.14.y fixes are missing (quota and checkpoint deadlocks,
# write/GC races, sanity checks). Take the PixelOS fs/f2fs instead: f2fs-stable
# 4.14.y head plus the Android inline-crypto hunks (plain f2fs-stable cannot
# mount an inlinecrypt /data), with a compat patch for these trees and the stock
# defaults. It already has upstream 2d721e608ca4 (discard thread wakeups) and
# needs no on-disk change. PixelOS keeps its own copy.
case "$ROM_IMPORT" in
    lineageos|derpfest|crdroid)
        echo "-- Updating fs/f2fs to the PixelOS f2fs ($PIXELOS_F2FS_REF)..."
        rm -rf fs/f2fs
        mkdir -p fs/f2fs include/uapi/linux
        for f in \
        Kconfig Makefile acl.c acl.h checkpoint.c compress.c data.c debug.c \
        dir.c extent_cache.c f2fs.h file.c gc.c gc.h hash.c inline.c inode.c \
        iostat.c iostat.h namei.c node.c node.h recovery.c segment.c \
        segment.h shrinker.c super.c sysfs.c verity.c xattr.c xattr.h; do
            fetch "$(raw_url PixelOS-Devices/android_kernel_xiaomi_sm6150 "$PIXELOS_F2FS_REF" "fs/f2fs/$f")" "fs/f2fs/$f"
        done
        for f in include/linux/f2fs_fs.h include/trace/events/f2fs.h include/uapi/linux/f2fs.h; do
            fetch "$(raw_url PixelOS-Devices/android_kernel_xiaomi_sm6150 "$PIXELOS_F2FS_REF" "$f")" "$f"
        done
        apply_patches "scripts/goodies/patches/f2fs/pixelos-f2fs/compat.patch" \
                      "scripts/goodies/patches/f2fs/pixelos-f2fs/stock-defaults.patch" ;;
esac

# Camera ioctls: copy_from_user() failures were tested with "< 0" (never true),
# and the CSIPHY/ICP acquire paths returned 0 after failing (ICP even after
# releasing the context). Same code on all ROMs; after the PixelOS security
# backports, which touch cam_sensor_core.c.
echo "-- Applying camera ioctl error-path fixes..."
apply_patches "scripts/goodies/patches/camera/ioctl-errors.patch"
# vidc: PixelOS halves the secure decoder input buffer at every resolution; keep
# the full size below 720p as CLO 22c10f1762c2 does (the other trees have it)
if [ "$ROM_IMPORT" = "pixelos" ]; then
    echo "-- Applying vidc secure input buffer size fix..."
    apply_patches "scripts/goodies/patches/vidc/secure-bufsize-pixelos.patch"
fi

# Casefolded dcache lookups: exact byte match before the UTF-8 casefold compare
echo "-- Applying casefold exact-match fast path..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/fs/casefold-exact-match-pixelos.patch"
else
    apply_patches "scripts/goodies/patches/fs/casefold-exact-match.patch"
fi

# rmnet: changelink took the real device from the optional IFLA_LINK (NULL
# dereference, or another port's endpoint table) and allowed duplicate mux ids;
# the coalesced IPv6 header length error was stored in a u16 (crDroid has that).
echo "-- Applying rmnet changelink/coalescing fixes..."
if [ "$ROM_IMPORT" = "crdroid" ]; then
    apply_patches "scripts/goodies/patches/rmnet/changelink-crdroid.patch"
else
    apply_patches "scripts/goodies/patches/rmnet/changelink-coal.patch"
fi

echo "-- Applying adsprpc map lifetime fixes..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/adsprpc/pixelos.patch"
else
    apply_patches "scripts/goodies/patches/adsprpc/common.patch"
fi

# adsprpc: an invalid channel id in invoke jumped to the exit path, which
# indexes the channel array with it (Google's Pixel 4a kernel, all ROMs)
echo "-- Applying adsprpc invalid channel id fix..."
apply_patches "scripts/goodies/patches/adsprpc/invalid-cid.patch"

# rmnet: the ingress headroom expansion runs in NAPI softirq context but used
# GFP_KERNEL (crDroid and PixelOS already have GFP_ATOMIC).
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying rmnet ingress GFP_ATOMIC fix..."
        apply_patches "scripts/goodies/patches/rmnet/ingress-gfp-atomic.patch"
        ;;
esac

echo "-- Applying Boeffla wakelock blocker patch..."
apply_patches "scripts/goodies/patches/boeffla/boeffla.patch"
# PM wakeup: the CAF rework of pm_system_irq_wakeup() dropped the call that
# records the wakeup IRQ, so /sys/kernel/wakeup_reasons/last_resume_reason
# (suspend HAL, batterystats) never named it. Same code on all ROMs; after
# the Boeffla blocker, which also patches wakeup.c.
echo "-- Applying wakeup reason IRQ logging fix..."
apply_patches "scripts/goodies/patches/power/wakeup-reason-irq.patch"

# pinctrl-msm: relaxed MMIO where a data dependency or the lock already keeps
# the order (Sultan); PixelOS has the first half, so it only gets the barriers
# that keep dependent TLMM writes in order.
echo "-- Applying pinctrl-msm relaxed MMIO..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/pinctrl/msm-relaxed-mmio-pixelos.patch"
else
    apply_patches "scripts/goodies/patches/pinctrl/msm-relaxed-mmio.patch"
fi
# SoundWire master register access: update last_busy before the autosuspend
# put, so the 3 s autosuspend counts from this access. Same code on all ROMs.
echo "-- Applying SoundWire master runtime PM order fix..."
apply_patches "scripts/goodies/patches/audio/swr-last-busy.patch"

# irq_work: the ROMs carry the v5.5 atomic_t flags conversion without its
# follow-up: a claim that found the work pending returned through a failed
# cmpxchg (no barrier), so the queued callback could miss the claimer's
# update (upstream 25269871db1a + feb4a51323ba). Same code on all ROMs.
echo "-- Applying irq_work claim ordering fix..."
apply_patches "scripts/goodies/patches/kernel/irq-work-claim-ordering.patch"

# dm-verity: verify on a WQ_HIGHPRI workqueue, as upstream and the Android
# common kernels do; every cold read of system/vendor/product waits for it.
echo "-- Applying dm-verity high-priority workqueue patch..."
if [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/dm-verity/pixelos.patch"
else
    apply_patches "scripts/goodies/patches/dm-verity/common.patch"
fi

# ion CMA heap: a failed allocation freed its write-combined buffer without
# the write-combine attribute (Google's Pixel 4a kernel, all ROMs)
echo "-- Applying ion CMA heap free fix..."
apply_patches "scripts/goodies/patches/ion/cma-free-attrs.patch"

# i2c-qcom-geni: PixelOS clears the transfer error right before checking it,
# so a failed message no longer ends the transfer.
if [ "$ROM_IMPORT" = "pixelos" ]; then
    echo "-- Applying i2c-qcom-geni error check fix..."
    apply_patches "scripts/goodies/patches/i2c/geni-err-pixelos.patch"
fi

# qrwlock: the ROMs carry the v4.15 qrwlock rework without its v5.12 stable
# fix: a writer took the lock with a relaxed cmpxchg after an acquire load,
# so on arm64 its critical section could read before it owned the lock
# (upstream 84a24bf8c52e). Same code on all ROMs.
echo "-- Applying qrwlock write lock ordering fix..."
apply_patches "scripts/goodies/patches/kernel/qrwlock-write-ordering.patch"

# tfa98xx speaker amp misc devices: bound the profile name and RPC sizes,
# fail cleanly on copy errors. crDroid has an LF copy of the file.
echo "-- Applying tfa98xx misc device bounds..."
if [ "$ROM_IMPORT" = "crdroid" ]; then
    apply_patches "scripts/goodies/patches/audio/tfa98xx-misc-bounds-crdroid.patch"
else
    apply_patches "scripts/goodies/patches/audio/tfa98xx-misc-bounds.patch"
fi

# clk-cpu-osm: fast switch rounded a target at policy->max up to the next
# table frequency, above the limit when the max sits between two entries
# (Google's Pixel 4a kernel; crDroid and PixelOS have it)
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying OSM fast switch max fix..."
        apply_patches "scripts/goodies/patches/clk/osm-fast-switch-max.patch" ;;
esac
# icnss, UFS and SDE rotator suspend/resume run async (Pixel 4a): they no
# longer serialise every suspend and resume. crDroid already has all three.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying async suspend/resume for icnss, UFS and rotator..."
        apply_patches "scripts/goodies/patches/pm/async-suspend.patch" ;;
    pixelos)
        echo "-- Applying async suspend/resume for icnss..."
        apply_patches "scripts/goodies/patches/pm/async-suspend-pixelos.patch" ;;
esac

echo "-- Applying upstream USB/HID fixes missing from openela 4.14..."
apply_patches "scripts/goodies/patches/usb/upstream-2025.patch"

# qrtr: a failed tx flow allocation in qrtr_tx_wait() returned with the
# node's tx mutex held, so the next sender to that node hung (Google's
# Pixel 4a kernel, 3888d1a3f951); a failed radix tree insert leaked the
# flow. Same code on all ROMs.
echo "-- Applying qrtr tx wait unlock fix..."
apply_patches "scripts/goodies/patches/net/qrtr-tx-wait-unlock.patch"

# cgroup v2 freezer backport fixes: no wake_up_process() on every cgroup move
# (upstream 742e8cd3e1ba, all ROMs); LineageOS also lacks the ptrace_stop()
# frozen-state fixes (05b289263772, 937c6b27c73e) the other trees carry.
echo "-- Applying cgroup freezer fixes..."
apply_patches "scripts/goodies/patches/cgroup/freezer-migrate.patch"
if [ "$ROM_IMPORT" = "lineageos" ]; then
    apply_patches "scripts/goodies/patches/cgroup/ptrace-frozen-lineageos.patch"
fi
# LineageOS and PixelOS also stop before cb2c4cd87874 + 96b9c592def5 (a frozen
# task woken by a signal or vfork unfroze its cgroup for a moment); DerpFest and
# crDroid have them. All 4: the trap bit is now tested under siglock (1af3dc8e128d).
if [ "$ROM_IMPORT" = "lineageos" ] || [ "$ROM_IMPORT" = "pixelos" ]; then
    apply_patches "scripts/goodies/patches/cgroup/freezer-spurious-unfrozen.patch"
fi
apply_patches "scripts/goodies/patches/cgroup/freezer-trap-siglock.patch"

# diag: the set-all msg mask command cleared mask->range entries of a buffer
# sized for range_tools, past its end once a tools request shrank it (all
# ROMs); and a peripheral notify kept the diag wakeup source until a read
# that may never come: relax it after 5 s (crDroid and PixelOS have this).
# Both from Google's Pixel 4a kernel.
echo "-- Applying diag msg mask range fix..."
apply_patches "scripts/goodies/patches/diag/msg-mask-range.patch"
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying diag wakeup source timer..."
        apply_patches "scripts/goodies/patches/diag/wake-timer.patch" ;;
esac

# mutex optimistic spinning without the CAF 1 us delay after each owner change
# (PixelOS and crDroid already dropped it)
if [ "$ROM_IMPORT" = "lineageos" ] || [ "$ROM_IMPORT" = "derpfest" ]; then
    echo "-- Applying mutex spin delay removal..."
    apply_patches "scripts/goodies/patches/locking/mutex-spin-udelay.patch"
fi
# mutex/rwsem optimistic spinning takes the RCU read lock only around the owner
# check, not for the whole spin (Sultan Alsawaf's floral kernel; PixelOS has the
# mutex half and a newer rwsem)
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying short RCU sections in lock spinning..."
    apply_patches "scripts/goodies/patches/locking/spin-rcu.patch"
fi

# clone(CLONE_PIDFD) error paths (upstream 6fd2fe494b17, 28dd29c06d0d): LineageOS
# installed the pidfd before the last failure point and closed it with sys_close();
# the other trees return the fd number as a task pointer if the pidfd file can't be made
if [ "$ROM_IMPORT" = "lineageos" ]; then
    apply_patches "scripts/goodies/patches/kernel/clone-pidfd-lineageos.patch"
else
    apply_patches "scripts/goodies/patches/kernel/clone-pidfd-errcode.patch"
fi
# CAF taskstats2: a dump request without its FOREACH attribute dereferenced NULL
# with genl_mutex held (all 4 ROMs)
echo "-- Applying taskstats2 dump attribute check..."
apply_patches "scripts/goodies/patches/kernel/taskstats2-foreach-attr.patch"
# dwc3: two crash fixes from the Pixel 4a kernel (same CAF dwc3): ep0 request
# queued twice, and a NULL endpoint descriptor in giveback after a disable.
echo "-- Applying dwc3 crash fixes..."
apply_patches "scripts/goodies/patches/usb/dwc3-crashfix.patch"
# icnss: regulator power-on error unwind disabled the regulator that failed
# to enable (unbalanced disable on a shared rail; all ROMs)
echo "-- Applying icnss regulator unwind fix..."
apply_patches "scripts/goodies/patches/wlan/icnss-vreg-unwind.patch"
# ALSA pcm volume/usr controls: snd_ctl_add() already frees the control info
# on failure, so the error path must not free it again. Same file on all ROMs.
echo "-- Applying ALSA pcm control error-path fix..."
apply_patches "scripts/goodies/patches/audio/pcm-ctl-double-free.patch"
# msm-pcm-routing: the (Listen) App Type Config controls accepted negative
# counts, which the int truncation can turn into a loop past the 16-entry
# table (CLO 6678bc64391f, all ROMs)
echo "-- Applying audio app type count check..."
apply_patches "scripts/goodies/patches/audio/routing-app-type-neg.patch"
# qcacld csr_get_cfg_max_tx_power(): no 0-byte malloc (error log on every
# connect; PixelOS/crDroid have the check) and range-check the entry whose
# power is returned (all ROMs).
echo "-- Applying qcacld max tx power lookup fixes..."
case "$ROM_IMPORT" in
    lineageos|derpfest)
        apply_patches "scripts/goodies/patches/wlan/max-tx-power-nolen.patch" ;;
esac
apply_patches "scripts/goodies/patches/wlan/max-tx-power-loop.patch"

# ufs-qcom PM QoS: create the knobs (pm_qos_enable, pm_qos_latency_us) and start with the vote off;
# PixelOS and crDroid dropped UFS PM QoS from ufs-qcom altogether.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying ufs-qcom PM QoS sysfs fix..."
        apply_patches "scripts/goodies/patches/ufs/pm-qos-sysfs.patch"
        # vote off by default (same latency, big cores sleep during writes)
        apply_patches "scripts/goodies/patches/ufs/pm-qos-default-off.patch"
        # turning the vote on during I/O must not leave it stuck on
        apply_patches "scripts/goodies/patches/ufs/pm-qos-count.patch" ;;
esac

# RPM/RPMh sleep stats (/sys/power/system_sleep/stats, /sys/power/rpmh_stats/master_stats):
# SoC deep-sleep (AOSD/CXSD) counters for battery tests. The driver only uses sysfs,
# but its Kconfig depends on DEBUG_FS, which Android builds turn off.
echo "-- Enabling RPM sleep stats without debugfs..."
sed -i '/^config QTI_RPM_STATS_LOG$/,/^config /{/depends on DEBUG_FS/d}' drivers/soc/qcom/Kconfig
echo "CONFIG_QTI_RPM_STATS_LOG=y" >> $MAIN_DEFCONFIG

# techpack/audio: sm6150auto.conf builds the external Tavil WCD934x codec (with
# its MBHC, DSD, DSP manager, SPI and glink-spi parts) and the WSA881x smart amp;
# davinci's DT has none of them (bolero + wcd937x + TFA9874) and the machine
# driver has stubs. PixelOS keeps WSA881x: its wsa881x.h stubs do not compile.
AUDIO_CFG=techpack/audio/config
AUDIO_TRIM="SND_SOC_WCD934X SND_SOC_WCD934X_MBHC SND_SOC_WCD934X_DSD SND_SOC_WCD_DSP_MGR SND_SOC_WCD_SPI MSM_GLINK_SPI_XPRT WCD_DSP_GLINK"
if [ "$ROM_IMPORT" != "pixelos" ]; then
    AUDIO_TRIM="$AUDIO_TRIM SND_SOC_WSA881X"
fi
if [ -f "$AUDIO_CFG/sm6150auto.conf" ]; then
    echo "-- Building techpack/audio without the external codec drivers..."
    for o in $AUDIO_TRIM; do
        sed -i "/^CONFIG_${o}=y$/d" "$AUDIO_CFG/sm6150auto.conf"
        sed -i "/^#define CONFIG_${o} 1$/d" "$AUDIO_CFG/sm6150autoconf.h"
    done
fi

# rpmh_write_batch(): check each active set's complete bit at that set's own
# offset (the loop added the next set's size). Same rpmh.c on all 4 ROMs.
echo "-- Applying rpmh batch check fix..."
apply_patches "scripts/goodies/patches/rpmh/batch-complete-check.patch"
# msm_bus: a failed msm_bus_scale_register() returned the freed handle instead
# of NULL (use after free on the next vote). Same code on all 4 ROMs.
echo "-- Applying msm_bus registration fix..."
apply_patches "scripts/goodies/patches/msm_bus/register-adhoc-uaf.patch"
# icnss: PM count and wakeup source changed without a lock, so a relax could
# drop the wakeup source while an event was in flight (all ROMs)
echo "-- Applying icnss PM lock fix..."
apply_patches "scripts/goodies/patches/wlan/icnss-pm-lock.patch"
# qca-wifi-host-cmn: with pktlog compiled out (REMOVE_PKT_LOG), post no rx
# buffers on the Adrastea pktlog copy engine (CE11): 511 skbs (~1.3 MB) and
# their SMMU mappings were held for a pipe that never receives anything.
# Same file on all ROMs; a no-op where pktlog is still built.
echo "-- Applying qca-wifi-host-cmn CE11 rx buffer trim..."
apply_patches "scripts/goodies/patches/wlan/ce11-no-pktlog-bufs.patch"

# f2fs: a directory xattr write (each mkdir's SELinux label) made the next fsync()
# of any file a full checkpoint; upstream aaf8c0b9 checkpoints only when the
# file's parent changed. All ROMs now build the PixelOS f2fs, so one variant.
echo "-- Applying f2fs checkpoint frequency fix..."
apply_patches "scripts/goodies/patches/f2fs/xattr-checkpoint-pixelos.patch"

# qca-wifi-host-cmn: two CLO fixes missing from all ROMs. HTC's send-queue
# overflow path unmapped HTT packets it then sent again (SMMU fault; CLO
# ade01cf0d), and wbuff_buff_put() indexed its module/pool arrays with slot
# bits from the skb without a bounds check (CLO 7be08f157).
echo "-- Applying qca-wifi-host-cmn CLO fixes..."
apply_patches "scripts/goodies/patches/wlan/cmn-clo-fixes.patch"

# PM QoS: kgsl adds and removes a CPU_DMA_LATENCY request around every ioctl.
# Recompute only the CPUs a request can change, and on a change send an empty
# IPI only to CPUs inside an idle state (Sultan Alsawaf's floral qos/cpuidle
# changes). PixelOS already carries Sultan's versions.
if [ "$ROM_IMPORT" != "pixelos" ]; then
    echo "-- Applying PM QoS and cpuidle notifier fast paths..."
    apply_patches "scripts/goodies/patches/pm_qos/qos-affected-cpus.patch" \
                  "scripts/goodies/patches/pm_qos/cpuidle-wakeup-ipi.patch"
fi
# qca-wifi-host-cmn logging service: every WLAN log line was also copied into a
# 532 KB static netlink pool and broadcast for cnss_diag by its own thread, on
# top of the dmesg print. PixelOS builds it out.
QCACLD_CFG=drivers/staging/qcacld-3.0/configs/default_defconfig
if grep -q '^CONFIG_WLAN_LOGGING_SOCK_SVC := y$' "$QCACLD_CFG"; then
    echo "-- Building qcacld without the netlink logging service..."
    sed -i 's/^CONFIG_WLAN_LOGGING_SOCK_SVC := y$/CONFIG_WLAN_LOGGING_SOCK_SVC := n/' "$QCACLD_CFG"
fi
# Without the service, print only FATAL..INFO at their own levels, as the
# service's console path did (PixelOS printed every level at KERN_ERR).
apply_patches "scripts/goodies/patches/wlan/qdf-trace-console-levels.patch"

# qcacld-3.0 data path: six CLO fixes missing from all ROMs: TSO segment
# skb reference counting when a copy engine send fails (72f846f20), a per-TID
# lock for rx fragments against the key-install flush (8dceb03dc), firmware
# input checks for the rx security type, offload msdu length and stats
# confirmations (9404c9559, 7064d2f61, a125c3b7b), and the flow-control pool
# deficit count (c07607873). One patch; it applies with offsets on crDroid and
# PixelOS.
echo "-- Applying qcacld data path CLO fixes..."
apply_patches "scripts/goodies/patches/wlan/dp-clo-fixes.patch"

# UFS clock-ungate work on a WQ_HIGHPRI queue (the first I/O after a 10 ms idle
# gap waits for it); PixelOS and crDroid already have this.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying UFS clock gating WQ_HIGHPRI patch..."
        apply_patches "scripts/goodies/patches/ufs/clk-gating-highpri.patch"
        # queuecommand error paths: release exactly the holds that were taken
        apply_patches "scripts/goodies/patches/ufs/queuecommand-holds.patch" ;;
esac

# UFS error paths from Google's Pixel 4a kernel: clock scaling returned with
# clk_scaling_lock held after a failed hibern8 enter/exit, descriptor reads
# could copy past the descriptor, reset and restore lost a runtime PM count,
# and suspend went on after auto bkops failed to turn off. PixelOS has the
# runtime PM fix; crDroid has all four.
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying UFS error path fixes..."
        apply_patches "scripts/goodies/patches/ufs/sunfish-fixes.patch" ;;
    pixelos)
        echo "-- Applying UFS error path fixes..."
        apply_patches "scripts/goodies/patches/ufs/sunfish-fixes-pixelos.patch" ;;
esac

# qcacld DP trace: built in and on by default, it takes one global spinlock per
# Wi-Fi tx/rx packet and parses each tx completion for DNS, for a ring that is
# only readable through debugfs (off). PixelOS already builds it out.
QCACLD_DEFCONFIG=drivers/staging/qcacld-3.0/configs/default_defconfig
if grep -q '^CONFIG_DP_TRACE := y$' "$QCACLD_DEFCONFIG"; then
    echo "-- Disabling qcacld DP trace..."
    sed -i 's/^CONFIG_DP_TRACE := y$/CONFIG_DP_TRACE := n/' "$QCACLD_DEFCONFIG"
fi
# qcacld: a WoW wake for roam preauth fell through to 'return' and never took
# its 2 s wakelock (same code on all 4 ROMs; later CAF has the break).
echo "-- Applying qcacld WoW roam preauth wakelock fix..."
apply_patches "scripts/goodies/patches/wlan/wow-roam-preauth-wakelock.patch"
# qcacld-3.0: bound the CSA wrapper IE walk and clear the reassoc response
# pointer before its failure-path free (CLO ef839810, 2ef5cda3). Same code on
# all ROMs.
echo "-- Applying qcacld CSA wrapper and reassoc reject fixes..."
apply_patches "scripts/goodies/patches/wlan/csa-wrapper-reassoc-fixes.patch"
# qcacld SAP assoc confirm: a failed BSSID lookup left the session id unset
# (LOS/DerpFest) or leaked the confirm's IEs (PixelOS/crDroid return early).
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying qcacld SAP assoc confirm session fix..."
        apply_patches "scripts/goodies/patches/wlan/sap-assoc-cnf-session.patch" ;;
    *)
        echo "-- Applying qcacld SAP assoc confirm IE leak fix..."
        apply_patches "scripts/goodies/patches/wlan/sap-assoc-cnf-ies.patch" ;;
esac
# qcacld SAP: (re)assoc requests with a wrong SSID were accepted (lim_chk_ssid()
# compared the memcmp result with true, and lim_cmp_ssid() skipped the last SSID
# byte; CLO aca93a99 + 54d93a74a). Same code on all ROMs.
echo "-- Applying qcacld SAP assoc SSID check fix..."
apply_patches "scripts/goodies/patches/wlan/sap-assoc-ssid-check.patch"

# Xiaomi QG/SMB5/step-chg: CAF default debug masks and pr_debug for per-poll prints
# (they filled the 128 KB log ring in ~10 min while charging); all 4 ROMs
echo "-- Applying charger/fuel gauge log trim..."
apply_patches "scripts/goodies/patches/power/chg-log-quiet.patch"
# qpnp-qg: abs(raw_soc - soc > 2) in the cold SoC tracking branch (all 4 ROMs)
echo "-- Applying qpnp-qg cold catch-up fix..."
apply_patches "scripts/goodies/patches/power/qg-cold-abs.patch"
# qcacld pktlog: the device ini (gEnablePacketLog=1) makes it vmalloc a 10 MB
# page-reserved ring at Wi-Fi start that stays empty (firmware pktlog needs
# FEATURE_PKTLOG, off in user builds). PixelOS already builds it out.
QCACLD_DEFCONFIG=drivers/staging/qcacld-3.0/configs/default_defconfig
if grep -q '^CONFIG_REMOVE_PKT_LOG := n$' "$QCACLD_DEFCONFIG"; then
    echo "-- Building qcacld without pktlog..."
    sed -i 's/^CONFIG_REMOVE_PKT_LOG := n$/CONFIG_REMOVE_PKT_LOG := y/' "$QCACLD_DEFCONFIG"
    # the RFC 8325 DSCP-to-UP map sits inside the pktlog block: keep it
    printf '%s\n' 'ifeq ($(CONFIG_HELIUMPLUS), y)' 'CONFIG_WLAN_CUSTOM_DSCP_UP_MAP := y' \
        'CONFIG_WLAN_SEND_DSCP_UP_MAP_TO_FW := y' 'endif' >> "$QCACLD_DEFCONFIG"
fi
# qcacld tx: skb_unshare() fully copied every TCP clone (64 KB linear with TSO);
# release the clone's socket accounting as the copy did, copy only a shared header.
echo "-- Applying qcacld tx clone handling without the copy..."
apply_patches "scripts/goodies/patches/wlan/tx-cow-head.patch"

# thermal: the 100 ms polled gpuss-max-step zone (virtual sensor, no trip IRQ)
# polls once a second while it is more than 15 C below its trips (all 4 ROMs)
echo "-- Applying relaxed thermal polling..."
apply_patches "scripts/goodies/patches/thermal/relaxed-poll.patch"
# thermal: after resume, disabled zones were re-initialised and read too
# (Google's Pixel 4a kernel; crDroid and PixelOS have it)
case "$ROM_IMPORT" in
    lineageos|derpfest)
        echo "-- Applying thermal resume fix for disabled zones..."
        apply_patches "scripts/goodies/patches/thermal/resume-skip-disabled.patch" ;;
esac
# qcacld: hdd_adapter_iterate() skipped the last adapter, so the scan/suspend
# 'connection in progress' gate never looked at the hotspot interface.
echo "-- Applying qcacld adapter iterate fix..."
apply_patches "scripts/goodies/patches/wlan/adapter-iterate-all.patch"
# qcacld-3.0: bounds checks on received RMF deauth/disassoc and FILS auth frames
# (CLO 5ad81686, 2ba480bc). Same code on all ROMs; crDroid has an extra check
# next to the FILS compare, so it gets its own copy.
echo "-- Applying qcacld LIM frame bounds checks..."
if [ "$ROM_IMPORT" = "crdroid" ]; then
    apply_patches "scripts/goodies/patches/wlan/lim-rmf-fils-bounds-crdroid.patch"
else
    apply_patches "scripts/goodies/patches/wlan/lim-rmf-fils-bounds.patch"
fi
# qcacmn scan: MBSSID beacon parsing read element lengths past the IE buffer
# and the MaxBSSID indicator before the length check (any AP in range); walk
# the elements like cfg80211 does. Same code on all ROMs.
echo "-- Applying qcacmn MBSSID parsing bounds..."
apply_patches "scripts/goodies/patches/wlan/scan-mbssid-bounds.patch"
# qdf_mem_free(): only frees above the pre-alloc threshold can be pre-alloc
# chunks, so skip the locked table walk for the rest (CLO 0fedc360, all ROMs)
echo "-- Applying qdf small-free pre-alloc skip..."
apply_patches "scripts/goodies/patches/wlan/qdf-free-prealloc-skip.patch"
# qcacld/cmn: bounds on privileged netlink/ioctl/sysfs inputs that CLO fixed
# later (roam freq list, softap STA list, auth mgmt_tx, wifi_pos fields,
# power debug stats, adapter init). Same hunks on all ROMs.
echo "-- Applying qcacld input bounds fixes..."
apply_patches "scripts/goodies/patches/wlan/clo-input-bounds.patch"

# Common configs for 4.14
echo "-- Tuning default configs..."
echo "CONFIG_LTO_CLANG=y" >> $MAIN_DEFCONFIG
echo "CONFIG_THINLTO=y" >> $MAIN_DEFCONFIG

echo "CONFIG_MODVERSIONS=n" >> $MAIN_DEFCONFIG
echo "CONFIG_EROFS_FS=y" >> $MAIN_DEFCONFIG
# SELinux develop mode (runtime setenforce 0) is opt-in: workflow input selinux_develop
# Kconfig defaults it to y, so it has to be turned off explicitly.
if [ "${SELINUX_DEVELOP:-false}" = "true" ]; then
    echo "CONFIG_SECURITY_SELINUX_DEVELOP=y" >> $MAIN_DEFCONFIG
else
    echo "CONFIG_SECURITY_SELINUX_DEVELOP=n" >> $MAIN_DEFCONFIG
fi
# erofs: per-cpu FIFO-low decompression workers (lower read-fault latency)
echo "CONFIG_EROFS_FS_PCPU_KTHREAD=y" >> $MAIN_DEFCONFIG
echo "CONFIG_EROFS_FS_PCPU_KTHREAD_HIPRI=y" >> $MAIN_DEFCONFIG
echo "CONFIG_KALLSYMS_ALL=y" >> $MAIN_DEFCONFIG
# f2fs compression (+ LZ4 below): PixelOS mounts /data with it, so it is
# REQUIRED in config-expect.txt; do not drop it as unused on the other ROMs.
echo "CONFIG_F2FS_FS_COMPRESSION=y" >> $MAIN_DEFCONFIG
# ARMv8 CRC32/PMULL crc32 + crc32c: f2fs and ext4 metadata checksums go through
# the crypto API, generic table code otherwise
echo "CONFIG_CRYPTO_CRC32_ARM64_CE=y" >> $MAIN_DEFCONFIG
# NEON ChaCha20 for IPsec rfc7539esp(chacha20,poly1305) (Android IKEv2 VPN);
# the generic C version is used otherwise
echo "CONFIG_CRYPTO_CHACHA20_NEON=y" >> $MAIN_DEFCONFIG
echo "CONFIG_F2FS_FS_LZ4=y" >> $MAIN_DEFCONFIG
echo "CONFIG_F2FS_FS_LZO=y" >> $MAIN_DEFCONFIG
# zram: offer zstd (lib/zstd already linked via F2FS_FS_ZSTD); lz4 stays default
echo "CONFIG_CRYPTO_ZSTD=y" >> $MAIN_DEFCONFIG

# Congestion control
echo "CONFIG_TCP_CONG_ADVANCED=y" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_BBR=y" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_BBR2=n" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_BBR3=y" >> $MAIN_DEFCONFIG
echo "CONFIG_DEFAULT_BBR3=y" >> $MAIN_DEFCONFIG

# CAKE qdisc
echo "CONFIG_NET_SCH_CAKE=y" >> $MAIN_DEFCONFIG

# Default qdisc: fq paces BBR3 flows (no TCP internal-pacing hrtimers); fq_codel built for tc users
echo "CONFIG_NET_SCH_FQ=y" >> $MAIN_DEFCONFIG
echo "CONFIG_NET_SCH_FQ_CODEL=y" >> $MAIN_DEFCONFIG
echo "CONFIG_NET_SCH_DEFAULT=y" >> $MAIN_DEFCONFIG
echo "CONFIG_DEFAULT_FQ=y" >> $MAIN_DEFCONFIG

# Scheduler and memory features
echo "CONFIG_SCHED_BORE=y" >> $MAIN_DEFCONFIG
echo "CONFIG_LRU_GEN=y" >> $MAIN_DEFCONFIG
echo "CONFIG_LRU_GEN_ENABLED=y" >> $MAIN_DEFCONFIG
echo "CONFIG_RCU_BOOST=y" >> $MAIN_DEFCONFIG
# No WALT: schedutil follows PELT, 16ms half-life ramps 2x faster (PixelOS default)
echo "CONFIG_PELT_UTIL_HALFLIFE_16=y" >> $MAIN_DEFCONFIG
echo "CONFIG_NETFILTER_XT_TARGET_HL=y" >> $MAIN_DEFCONFIG
echo "CONFIG_USB_CONFIGFS_F_HID=y" >> $MAIN_DEFCONFIG

# Skip dead congestion-control modules
echo "CONFIG_TCP_CONG_BIC=n" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_HTCP=n" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_WESTWOOD=n" >> $MAIN_DEFCONFIG

# Checkpoint/restore
echo "CONFIG_CHECKPOINT_RESTORE=y" >> $MAIN_DEFCONFIG

# 64-byte cache lines: Kryo 4xx L1/L2/L3 lines and the cache writeback granule are
# 64 bytes, but LOS/DerpFest/PixelOS keep L1_CACHE_SHIFT 7, so ARCH_DMA_MINALIGN and
# KMALLOC_MIN_SIZE are 128 (no kmalloc-8..96 caches: every small kmalloc takes 128 B)
# and cacheline-aligned data is padded to 128. crDroid's tree already uses 6.
CACHE_H=arch/arm64/include/asm/cache.h
if grep -qE '^#define L1_CACHE_SHIFT[[:space:]]+7$' "$CACHE_H"; then
    echo "-- Setting L1_CACHE_SHIFT to 6 (64-byte lines)..."
    sed -i -E 's/^(#define L1_CACHE_SHIFT[[:space:]]+)7$/\1(6)/' "$CACHE_H"
fi
grep -qE '^#define L1_CACHE_SHIFT[[:space:]]+\(?6\)?$' "$CACHE_H" \
    || die "$CACHE_H: L1_CACHE_SHIFT is not 6"
# DerpFest's defconfig turns on init_on_alloc: every page and slab object is
# zeroed when allocated (page cache fills, skbs, kmalloc), a steady CPU and
# memory-bandwidth cost. The other three ROMs leave it off; so does DerpFest now.
if [ "$ROM_IMPORT" = "derpfest" ]; then
    echo "CONFIG_INIT_ON_ALLOC_DEFAULT_ON=n" >> $MAIN_DEFCONFIG
fi

# ARMv8.1 LSE atomics (A76 + A55 both have them; LL/SC fallback patched out at boot)
echo "CONFIG_ARM64_LSE_ATOMICS=y" >> $MAIN_DEFCONFIG

# 32-bit vDSO (patched in above for LOS/DerpFest/crDroid, already in PixelOS)
echo "CONFIG_COMPAT_VDSO=y" >> $MAIN_DEFCONFIG

# CPU tuning
echo "-- Applying CPU tuning..."
# Tune for the 6 in-order A55s (most kernel work runs there); the OoO A76s
# barely care (llvm-mca). cortex-a55 implies armv8.2-a+crc+crypto. The explicit
# -mtune matters on crDroid, whose arch Makefile adds -mtune=cortex-a76: clang
# takes the tuning from -mtune over -mcpu, and the last -mtune wins.
sed -i '$ a\KBUILD_CFLAGS += -mcpu=cortex-a55 -mtune=cortex-a55' Makefile

# ThinLTO import limit: the 4.14 Makefile puts -mllvm -import-instr-limit=5 into
# KBUILD_LDFLAGS, a 4.19+ name that 4.14 never reads, so the LTO link runs with
# LLVM's default limit (100). Move it to LDFLAGS so the intended limit applies
# (13% less .text: fewer cross-unit inlined copies, smaller I-cache footprint).
if grep -q '^KBUILD_LDFLAGS += $(LD_FLAGS_LTO_CLANG)' Makefile; then
    echo "-- Applying the ThinLTO import limit to the LTO link..."
    sed -i 's/^KBUILD_LDFLAGS += $(LD_FLAGS_LTO_CLANG)/LDFLAGS += $(LD_FLAGS_LTO_CLANG)/' Makefile
fi
if grep -q 'import-instr-limit' Makefile && ! grep -q '^LDFLAGS += $(LD_FLAGS_LTO_CLANG)' Makefile; then
    gh_warn "Makefile: ThinLTO import limit is not on LDFLAGS, LTO link uses the LLVM default"
fi

# F2FS IO timeout: raise to at least 6ms (PixelOS ships 1ms; LOS/DerpFest
# use upstream 20ms, crDroid 6ms, both left as they are). Fails the build
# when the define is not found instead of silently doing nothing.
echo "-- Fixing F2FS IO timeout..."
F2FS_IO_TIMEOUT_RE='^(#define[[:space:]]+DEFAULT_IO_TIMEOUT[[:space:]]+\(msecs_to_jiffies\()([0-9]+)'
# crDroid had 6 ms in its own f2fs; the updated f2fs starts from upstream 20 ms
if [ "$ROM_IMPORT" = "crdroid" ]; then
    sed -i -E "s/$F2FS_IO_TIMEOUT_RE/\\16/" fs/f2fs/f2fs.h
fi
F2FS_IO_TIMEOUT=$(sed -nE "s/$F2FS_IO_TIMEOUT_RE.*/\2/p" fs/f2fs/f2fs.h)
if [ -z "$F2FS_IO_TIMEOUT" ]; then
    echo "Fatal: DEFAULT_IO_TIMEOUT not found in fs/f2fs/f2fs.h"
    exit 1
fi
if [ "$F2FS_IO_TIMEOUT" -lt 6 ]; then
    sed -i -E "s/$F2FS_IO_TIMEOUT_RE/\\16/" fs/f2fs/f2fs.h
fi
echo "-- F2FS IO timeout: $F2FS_IO_TIMEOUT ms -> $(sed -nE "s/$F2FS_IO_TIMEOUT_RE.*/\2/p" fs/f2fs/f2fs.h) ms"
