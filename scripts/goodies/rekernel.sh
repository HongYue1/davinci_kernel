#!/bin/bash

# Default exports (pinned in scripts/sources.lock)
export REKERNEL_PATCH="$(raw_url JackA1ltman/NonGKI_Kernel_Build_2nd "$NONGKI_REF" Patches/Rekernel/rekernel_patches.sh)"
export REKERNEL_EXTRA="$(raw_url JackA1ltman/NonGKI_Kernel_Build_2nd "$NONGKI_REF" Patches/Rekernel/rekernel_extra.patch)"

echo "-- Setting up rekernel..."

# Run the rekernel patch script, then apply the extra patch
run_remote rekernel "$REKERNEL_PATCH"
apply_patches "$REKERNEL_EXTRA"

# Enable the necessary Rekernel configs
echo "CONFIG_REKERNEL=y" >> $MAIN_DEFCONFIG
