#!/bin/bash

# Apply O3 flags to the compiler (ld.lld treats -O3 like -O2, so LDFLAGS stay)
echo "-- Applying O3 flags before compiling..."
if ! grep -qE 'KBUILD_CFLAGS\s+\+= -O2' Makefile && ! grep -qE 'KBUILD_CFLAGS\s+\+= -O3' Makefile; then
    gh_warn "Makefile has neither 'KBUILD_CFLAGS += -O2' nor -O3; -O3 not applied"
fi
sed -i 's/KBUILD_CFLAGS\s\++= -O2/KBUILD_CFLAGS   += -O3/g' Makefile
touch .scmversion

# Make sure out folder exist
mkdir -p out

# Common make command array for readability
MAKE_CMD=(make O=out "${MAKE_ARGS[@]}")

# Setup main defconfig
echo "-- Generating $ACTUAL_MAIN_DEFCONFIG..."
"${MAKE_CMD[@]}" "$ACTUAL_MAIN_DEFCONFIG" > "$NEBULA_LOG_DIR/defconfig.log" 2>&1 \
    || { tail -n 40 "$NEBULA_LOG_DIR/defconfig.log"; die "make $ACTUAL_MAIN_DEFCONFIG failed"; }

# Append additional configs
echo "-- Appending fragments to .config..."
for fragment in $COMMON_DEFCONFIG $DEVICE_DEFCONFIG $FEATURE_DEFCONFIG; do
    if [ -f "arch/arm64/configs/$fragment" ]; then
        echo "   -> Merging $fragment..."
        cat "arch/arm64/configs/$fragment" >> out/.config
    else
        gh_warn "Fragment arch/arm64/configs/$fragment not found"
    fi
done

# Build-wide settings go in after the ROM fragments, so they win over them:
# Nebula fragments (scripts/configs/*.config, e.g. speed.config) first, then
# the kernel name and the common settings below.
NEBULA_TAIL="$NEBULA_LOG_DIR/nebula-tail.config"
{
    for fragment in "${NEBULA_SCRIPTS:-scripts}"/configs/*.config; do
        [ -f "$fragment" ] || continue
        echo "   -> Merging Nebula fragment $(basename "$fragment")..." >&2
        cat "$fragment"
        echo
    done
    # Kernel name
    echo "CONFIG_LOCALVERSION=\"$KERNEL_NAME\""
    echo "# CONFIG_LOCALVERSION_AUTO is not set"
    # Enable pstore on all kernels
    echo "CONFIG_PSTORE=y"
    echo "CONFIG_PSTORE_CONSOLE=y"
    echo "CONFIG_PSTORE_PMSG=y"
    echo "CONFIG_PSTORE_RAM=y"
    # Disable IKHeaders
    echo "# CONFIG_IKHEADERS is not set"
} > "$NEBULA_TAIL"
echo "-- Appending kernel name and common settings..."
cat "$NEBULA_TAIL" >> out/.config

# Config generation
echo "-- Executing olddefconfig..."
"${MAKE_CMD[@]}" olddefconfig > "$NEBULA_LOG_DIR/olddefconfig.log" 2>&1 \
    || { tail -n 40 "$NEBULA_LOG_DIR/olddefconfig.log"; die "make olddefconfig failed"; }
grep -E 'warning|override' "$NEBULA_LOG_DIR/olddefconfig.log" | head -n 50

# Check that what the scripts asked for made it into out/.config
echo "-- Checking the final config..."
cat "$NEBULA_TAIL" >> "$MAIN_DEFCONFIG"
bash "${NEBULA_SCRIPTS:-scripts}/check_config.sh" "$MAIN_DEFCONFIG" out/.config \
    || die "required config options are missing from out/.config (see above)"
cp out/.config "$NEBULA_LOG_DIR/final.config"

# Stop here for a config-only run (CI dry runs, local checks)
if [ "${NEBULA_CONFIG_ONLY:-0}" = "1" ]; then
    echo "-- NEBULA_CONFIG_ONLY=1: config generated and checked, not compiling."
    return 0 2>/dev/null || exit 0
fi

# Warning start banner
echo "-- Starting to compile..."
echo " "
echo "====================================="
echo " COMPILING PROCESS HAVE BEEN STARTED "
echo "====================================="
echo " "

# Compile the kernel
make -j"$(nproc --all)" O=out "${MAKE_ARGS[@]}" || die "kernel compile failed"

# Warning finish banner
echo " "
echo "======================================"
echo " COMPILING PROCESS HAVE BEEN FINISHED "
echo "======================================"
echo " "
