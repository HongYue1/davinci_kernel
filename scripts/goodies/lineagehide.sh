#!/bin/bash

# Lineage_Hide procfs scrub, applied with the upstream script.

# LINEAGE_HIDE_REF is pinned in scripts/sources.lock

lh_die() { echo "-- Fatal: $*"; exit 1; }

cd "${KERNEL_DIR:-.}" || lh_die "could not enter the kernel root"

echo "-- Setting up Lineage_Hide kernel patches..."
LINEAGE_HIDE_RAW="$(raw_url 3515615107/Lineage_Hide "$LINEAGE_HIDE_REF" scripts/patch/add_sus_lineage_hide.sh)"
run_remote lineage-hide "$LINEAGE_HIDE_RAW" "$PWD"
