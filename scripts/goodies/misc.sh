#!/bin/bash
echo "- Setting up miscellaneous improvements..."

# LZ4 1.10 upgrade
# Source: SOVIET-ANDROID/kernel_xiaomi_raphael 
# Commit: ce31fef3ea2e6ca2a9349641ea0829397b255a69
# Author: Juhyung Park <qkrwngud825@gmail.com>
if [ -f lib/lz4/lz4.c ]; then
    echo "-- LZ4 1.10 already present, skipping."
else
    echo "-- Upgrading LZ4 to v1.10.0..."

    LZ4_SRC="scripts/goodies/patches/lz4"

    rm -f lib/lz4/lz4_compress.c lib/lz4/lz4_decompress.c lib/lz4/lz4defs.h lib/lz4/lz4hc_compress.c
    rm -rf lib/lz4/lz4armv8

    for f in lz4.c lz4.h lz4hc.c lz4hc.h; do
        cp "$LZ4_SRC/$f" "lib/lz4/$f" \
            || { echo "Fatal: Failed to copy lib/lz4/$f"; exit 1; }
    done

    cat > lib/lz4/Makefile << 'EOF'
ccflags-y += -O3 \
    -DLZ4_FREESTANDING=1

obj-$(CONFIG_LZ4_COMPRESS) += lz4.o
obj-$(CONFIG_LZ4_DECOMPRESS) += lz4.o
obj-$(CONFIG_LZ4HC_COMPRESS) += lz4hc.o
EOF

    cp "$LZ4_SRC/lz4_wrapper.h" include/linux/lz4.h \
        || { echo "Fatal: Failed to copy include/linux/lz4.h"; exit 1; }

    sed -i '/#include "lz4armv8\/lz4accel.h"/d' lib/lz4/lz4.h

    echo "-- LZ4 upgraded to v1.10.0."
fi

# ZRAM lz4
echo "-- Setting zram default compressor to lz4..."
sed -i 's/default_compressor = "lzo"/default_compressor = "lz4"/' drivers/block/zram/zram_drv.c 2>/dev/null || true
echo "CONFIG_ZRAM_DEF_COMP_LZ4=y" >> $MAIN_DEFCONFIG

# ZRAM size override: 3GB
echo "-- Setting zram size to 3GB..."
if grep -q "ZRAM_SIZE_OVERRIDE" drivers/block/zram/Kconfig; then
    echo "-- ZRAM_SIZE_OVERRIDE already in Kconfig, setting config only."
else
    echo "-- Porting ZRAM_SIZE_OVERRIDE to Kconfig and zram_drv.c..."

    if grep -q "CONFIG_ZRAM_SIZE_OVERRIDE" drivers/block/zram/zram_drv.c; then
        echo "-- zram_drv.c already patched, skipping."
    else
        awk '
        /disksize = memparse\(buf, NULL\);/ {
            in_disksize = 1
            print
            next
        }
        /return -EINVAL;/ && in_disksize && !done {
            # Keep the parse + -EINVAL check, then override a valid size.
            print
            print "#ifdef CONFIG_ZRAM_SIZE_OVERRIDE"
            print "\tdisksize = (u64)(1ULL << 30) * CONFIG_ZRAM_SIZE_OVERRIDE;"
            print "\tpr_info(\"overriding disksize to %llu bytes\\n\", disksize);"
            print "#endif"
            done = 1
            in_disksize = 0
            next
        }
        { print }
        ' drivers/block/zram/zram_drv.c > /tmp/zram_drv_patched.c && mv /tmp/zram_drv_patched.c drivers/block/zram/zram_drv.c

        if ! grep -q "CONFIG_ZRAM_SIZE_OVERRIDE" drivers/block/zram/zram_drv.c; then
            echo "Fatal: Failed to patch zram_drv.c"
            exit 1
        fi
    fi

    cat >> drivers/block/zram/Kconfig << 'EOF'

config ZRAM_SIZE_OVERRIDE
    int "zram size to set from kernel (in GB)"
    range 1 8
    default 2
    help
      Override zram disk size in GB. When set, the kernel forces this
      size regardless of userspace disksize_store() calls.
EOF
fi
echo "CONFIG_ZRAM_SIZE_OVERRIDE=3" >> $MAIN_DEFCONFIG

# Swap readahead off (page-cluster 0): with zram every extra page read
# ahead is a decompression nobody asked for. The LOS/crDroid MGLRU patches
# already set it; PixelOS/DerpFest (own MGLRU) keep 2/3 from swap_setup().
echo "-- Setting swap page_cluster to 0..."
sed -i -E 's/^([[:space:]]+)page_cluster = [1-9];/\1page_cluster = 0;/' mm/swap.c
if grep -qE 'page_cluster = [1-9]' mm/swap.c || ! grep -q 'page_cluster = 0;' mm/swap.c; then
    echo "Fatal: Failed to set page_cluster in mm/swap.c"
    exit 1
fi

# Swappiness: left to the ROM. Its init writes vm.swappiness after boot
# (LineageOS sm6150-common init.target.rc: 60), so a kernel default here
# never survives boot, and 30 would fight MGLRU's own default of 100.

# Suppress overlayfs log spam
echo "-- Suppressing overlayfs log spam..."
sed -i 's/pr_err("overlayfs: upperdir is in-use/pr_debug_once("overlayfs: upperdir is in-use/' fs/overlayfs/super.c
sed -i 's/pr_warn("overlayfs: upperdir is in-use/pr_debug_once("overlayfs: upperdir is in-use/' fs/overlayfs/super.c
sed -i 's/pr_err("overlayfs: workdir is in-use/pr_debug_once("overlayfs: workdir is in-use/' fs/overlayfs/super.c
sed -i 's/pr_warn("overlayfs: workdir is in-use/pr_debug_once("overlayfs: workdir is in-use/' fs/overlayfs/super.c

# Charger: smblib_set_prop_input_suspend() starts with a debug dump_stack()
# (all 4 ROM trees), so every input_suspend write, e.g. from a charge-limit
# app, printed a full stack trace to dmesg. Drop that one line.
SMB5_LIB=drivers/power/supply/qcom/smb5-lib.c
if [ -f "$SMB5_LIB" ] && grep -q '^int smblib_set_prop_input_suspend(' "$SMB5_LIB"; then
    echo "-- Removing debug dump_stack() from smblib_set_prop_input_suspend..."
    awk '
        /^int smblib_set_prop_input_suspend\(/ { infn = 1 }
        infn && /^}/ { infn = 0 }
        infn && /^[[:space:]]*dump_stack\(\);[[:space:]]*$/ { next }
        { print }
    ' "$SMB5_LIB" > "$SMB5_LIB.nebula" && mv "$SMB5_LIB.nebula" "$SMB5_LIB"
    if awk '/^int smblib_set_prop_input_suspend\(/{f=1} f&&/^}/{exit} f&&/dump_stack\(\)/{found=1} END{exit !found}' "$SMB5_LIB"; then
        echo "Fatal: dump_stack() still in smblib_set_prop_input_suspend"
        exit 1
    fi
else
    gh_warn "smb5-lib.c: smblib_set_prop_input_suspend not found, dump_stack removal skipped"
fi

# Meltdown sysfs said "Vulnerable" on Kryo 470: its silver cores (QCOM part
# 0x805, A55-based) are missing from kpti_safe_list. Add them as upstream does
# (MIDR_QCOM_KRYO_4XX_SILVER); gold cores pass via their CSV3 field. Text only:
# KPTI is off in these builds either way.
CPUFEAT=arch/arm64/kernel/cpufeature.c
if grep -q 'kpti_safe_list\[\] = {' "$CPUFEAT" && ! grep -q 'ARM_CPU_IMP_QCOM, 0x805' "$CPUFEAT"; then
    echo "-- Adding Kryo 4xx Silver to the kpti safe list..."
    awk '
        /kpti_safe_list\[\] = \{/ { inl = 1 }
        inl && /MIDR_ALL_VERSIONS\(MIDR_CORTEX_A73\),/ {
            print
            print "\t\tMIDR_ALL_VERSIONS(MIDR_CPU_MODEL(ARM_CPU_IMP_QCOM, 0x805)), /* Kryo 4xx Silver, upstream MIDR_QCOM_KRYO_4XX_SILVER */"
            inl = 0
            next
        }
        { print }
    ' "$CPUFEAT" > "$CPUFEAT.nebula" && mv "$CPUFEAT.nebula" "$CPUFEAT"
    grep -q 'ARM_CPU_IMP_QCOM, 0x805' "$CPUFEAT" || gh_warn "cpufeature.c: kpti_safe_list layout changed, Kryo 4xx Silver not added"
fi
