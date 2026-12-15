#!/bin/bash
echo "Nebula build script 2.0 - by drsexo"
# No set -e/pipefail: the scripts test pipelines like "grep | grep -q" whose
# first command may die of SIGPIPE; every step checks its own result instead.

# Validate input arguments
echo "- Validating input arguments..."
if [ $# -ne 2 ]; then
    echo ""
    echo "-- Usage: $0 [rom] [device]"
    echo "-- Example: $0 lineageos davinci"
    echo "-- Env: NEBULA_CONFIG_ONLY=1 stops after the config check;"
    echo "--      PATCH_FUZZ=<n> / STRICT_PATCHES=1 set the patch fuzz policy;"
    echo "--      any *_REF in scripts/sources.lock can be overridden."
    echo ""
    exit 1
fi

# Export arguments so sourced scripts can access them
echo "- Exporting input arguments..."
export ROM_IMPORT="$1"
export DEVICE_IMPORT="$2"
case "$ROM_IMPORT" in
    lineageos|pixelos|derpfest|crdroid) ;;
    *) echo "-- Fatal: unknown rom '$ROM_IMPORT' (lineageos, pixelos, derpfest, crdroid)"; exit 1 ;;
esac

# Shared helpers and pinned sources
export NEBULA_SCRIPTS="$PWD/scripts"
source scripts/lib.sh

# Setup Environment
source scripts/env.sh

# Setup patches
source scripts/patches.sh

# Setup goodies
source scripts/goodies.sh

# Build process
source scripts/compile.sh

if [ "${NEBULA_CONFIG_ONLY:-0}" = "1" ]; then
    echo "- Config-only run finished: out/.config and $NEBULA_LOG_DIR"
    exit 0
fi

# Finalize
if [ -f "out/arch/arm64/boot/Image.gz" ]; then
    echo "- Build process finished, listed below are the build artifacts:"
    echo "==============================================="
    ls -alh out/arch/arm64/boot/
    echo "==============================================="
    if [ -s "$NEBULA_LOG_DIR/warnings.txt" ]; then
        echo "- Build warnings ($(wc -l < "$NEBULA_LOG_DIR/warnings.txt")):"
        cat "$NEBULA_LOG_DIR/warnings.txt"
    fi
else
    echo "- Build process either failed during pre-compile or during compile."
    echo "==============================================="
    ls -alh out/arch/arm64/boot/ 2>/dev/null
    echo "==============================================="
    die "out/arch/arm64/boot/Image.gz was not produced"
fi
