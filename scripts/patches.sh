#!/bin/bash
echo "- Applying device specific patches for $DEVICE_IMPORT..."

# apply_patches comes from scripts/lib.sh (fuzz policy: PATCH_FUZZ, STRICT_PATCHES)

# Shared patches for 4.14
LTO_PATCH="$(raw_url TheSillyOk/kernel_ls_patches "$LS_PATCHES_REF" fix_lto.patch)"
KPATCH_PATCH="$(raw_url TheSillyOk/kernel_ls_patches "$LS_PATCHES_REF" kpatch_fix.patch)"

# Apply LTO and kpatch patches for 4.14
echo "-- Applying LTO patches..."
apply_patches "$LTO_PATCH"

echo "-- Applying KPATCH patches..."
apply_patches "$KPATCH_PATCH"

# BBR3 congestion control for 4.14
echo "-- Applying BBR3 patch..."
BBR3_DIR="scripts/goodies/patches/bbr3"
if [ "$ROM_IMPORT" = "pixelos" ]; then
    BBR3_PATCH="$BBR3_DIR/pixelos.patch"
else
    BBR3_PATCH="$BBR3_DIR/lineageos.patch"
fi
apply_patches "$BBR3_PATCH"

# CAKE qdisc (v6.1 backport for 4.14)
echo "-- Applying CAKE patch..."
apply_patches "scripts/goodies/patches/cake/cake.patch"

# Blind cross-app uid liveness oracle (aerath-stuff/fgetpriority port)
echo "-- Applying fgetpriority patch..."
apply_patches "scripts/goodies/patches/fgetpriority/find_user-blind.patch"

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

# Scheduler, memory and GPU feature ports
echo "-- Applying BORE scheduler patch..."
apply_patches "scripts/goodies/patches/bore/$ROM_IMPORT.patch"

if [ "$ROM_IMPORT" != "pixelos" ] && [ "$ROM_IMPORT" != "derpfest" ]; then
    # PixelOS and DerpFest already ship their own MGLRU backport
    echo "-- Applying MGLRU patch..."
    apply_patches "scripts/goodies/patches/mglru/$ROM_IMPORT.patch"
fi

echo "-- Applying schedutil iowait boost cap patch..."
apply_patches "scripts/goodies/patches/schedutil/$ROM_IMPORT.patch"

echo "-- Applying kgsl high-prio workqueue and CVE-2021-1905 patch..."
apply_patches "scripts/goodies/patches/kgsl/$ROM_IMPORT.patch"

echo "-- Applying Boeffla wakelock blocker patch..."
apply_patches "scripts/goodies/patches/boeffla/boeffla.patch"

# Common configs for 4.14
echo "-- Tuning default configs..."
echo "CONFIG_LTO_CLANG=y" >> $MAIN_DEFCONFIG
echo "CONFIG_THINLTO=y" >> $MAIN_DEFCONFIG

echo "CONFIG_MODVERSIONS=n" >> $MAIN_DEFCONFIG
echo "CONFIG_EROFS_FS=y" >> $MAIN_DEFCONFIG
echo "CONFIG_SECURITY_SELINUX_DEVELOP=y" >> $MAIN_DEFCONFIG
echo "CONFIG_KALLSYMS_ALL=y" >> $MAIN_DEFCONFIG
echo "CONFIG_F2FS_FS_COMPRESSION=y" >> $MAIN_DEFCONFIG
echo "CONFIG_F2FS_FS_LZ4=y" >> $MAIN_DEFCONFIG
echo "CONFIG_F2FS_FS_LZO=y" >> $MAIN_DEFCONFIG

# Congestion control
echo "CONFIG_TCP_CONG_ADVANCED=y" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_BBR=y" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_BBR2=y" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_BBR3=y" >> $MAIN_DEFCONFIG
echo "CONFIG_DEFAULT_BBR3=y" >> $MAIN_DEFCONFIG

# CAKE qdisc
echo "CONFIG_NET_SCH_CAKE=y" >> $MAIN_DEFCONFIG

# Scheduler and memory features
echo "CONFIG_SCHED_BORE=y" >> $MAIN_DEFCONFIG
echo "CONFIG_LRU_GEN=y" >> $MAIN_DEFCONFIG
echo "CONFIG_LRU_GEN_ENABLED=y" >> $MAIN_DEFCONFIG
echo "CONFIG_RCU_BOOST=y" >> $MAIN_DEFCONFIG
echo "CONFIG_NETFILTER_XT_TARGET_HL=y" >> $MAIN_DEFCONFIG
echo "CONFIG_USB_CONFIGFS_F_HID=y" >> $MAIN_DEFCONFIG

# Skip dead congestion-control modules
echo "CONFIG_TCP_CONG_BIC=n" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_HTCP=n" >> $MAIN_DEFCONFIG
echo "CONFIG_TCP_CONG_WESTWOOD=n" >> $MAIN_DEFCONFIG

# Checkpoint/restore
echo "CONFIG_CHECKPOINT_RESTORE=y" >> $MAIN_DEFCONFIG

# CPU tuning
echo "-- Applying CPU tuning..."
sed -i '$ a\KBUILD_CFLAGS += -mcpu=cortex-a76+crc+crypto -mtune=cortex-a76 -march=armv8.2-a+crc+crypto' Makefile

# F2FS IO timeout: raise to at least 6ms (PixelOS ships 1ms; LOS/DerpFest
# use upstream 20ms, crDroid 6ms, both left as they are). Fails the build
# when the define is not found instead of silently doing nothing.
echo "-- Fixing F2FS IO timeout..."
F2FS_IO_TIMEOUT_RE='^(#define[[:space:]]+DEFAULT_IO_TIMEOUT[[:space:]]+\(msecs_to_jiffies\()([0-9]+)'
F2FS_IO_TIMEOUT=$(sed -nE "s/$F2FS_IO_TIMEOUT_RE.*/\2/p" fs/f2fs/f2fs.h)
if [ -z "$F2FS_IO_TIMEOUT" ]; then
    echo "Fatal: DEFAULT_IO_TIMEOUT not found in fs/f2fs/f2fs.h"
    exit 1
fi
if [ "$F2FS_IO_TIMEOUT" -lt 6 ]; then
    sed -i -E "s/$F2FS_IO_TIMEOUT_RE/\\16/" fs/f2fs/f2fs.h
fi
echo "-- F2FS IO timeout: $F2FS_IO_TIMEOUT ms -> $(sed -nE "s/$F2FS_IO_TIMEOUT_RE.*/\2/p" fs/f2fs/f2fs.h) ms"
