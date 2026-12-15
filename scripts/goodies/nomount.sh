#!/bin/bash

# Default exports (tag pinned in scripts/sources.lock)
NOMOUNT_LATEST="$NOMOUNT_REF"

export NOMOUNT_SETUP_URI="$(raw_url maxsteeel/nomount "$NOMOUNT_LATEST" kernel/setup.sh)"
export NOMOUNT_SETUP_BRANCH="$NOMOUNT_LATEST"

cat > /tmp/nomount_resolved.env << RESOLVEDEOF
NOMOUNT_RESOLVED_TAG="${NOMOUNT_LATEST}"
RESOLVEDEOF

echo "-- Running nomount setup script..."
run_remote nomount-setup "$NOMOUNT_SETUP_URI" "$NOMOUNT_SETUP_BRANCH"

# Enable the necessary Nomount configs
echo "CONFIG_NOMOUNT=y" >> $MAIN_DEFCONFIG

# Allow nomount to compile on C89 environment
echo "ccflags-y += -Wno-declaration-after-statement" >> fs/nomount/Makefile
