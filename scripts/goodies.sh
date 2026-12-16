#!/bin/bash
echo "- Setting up additional goodies..."

# KernelSU
chmod +x scripts/goodies/kernelsu.sh
source scripts/goodies/kernelsu.sh

# Baseband Guard
chmod +x scripts/goodies/baseband.sh
source scripts/goodies/baseband.sh

# Root logging: per-su-call and per-spawn info lines down to debug level
apply_patches "scripts/goodies/patches/susfs/ksu-log-debug.patch" \
              "scripts/goodies/patches/security/bbg-log-debug.patch"

# NoMount
chmod +x scripts/goodies/nomount.sh
source scripts/goodies/nomount.sh

# Droidspaces
chmod +x scripts/goodies/droidspaces.sh
source scripts/goodies/droidspaces.sh

# ReKernel
chmod +x scripts/goodies/rekernel.sh
source scripts/goodies/rekernel.sh

# Misc
chmod +x scripts/goodies/misc.sh
source scripts/goodies/misc.sh

# Lineage_Hide
chmod +x scripts/goodies/lineagehide.sh
source scripts/goodies/lineagehide.sh