#!/bin/bash
# Shared helpers for the Nebula build scripts. Sourced by build.sh first.

# shellcheck source=scripts/sources.lock
source "${NEBULA_SCRIPTS:-scripts}/sources.lock"

export NEBULA_LOG_DIR="${NEBULA_LOG_DIR:-$PWD/out/nebula-logs}"
mkdir -p "$NEBULA_LOG_DIR"

# GitHub Actions annotations when running in CI, plain text otherwise.
gh_warn() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::$*"; else echo "-- Warning: $*"; fi
    echo "$*" >> "$NEBULA_LOG_DIR/warnings.txt"
}
die() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::$*"; else echo "-- Fatal: $*"; fi
    exit 1
}

# raw_url OWNER/REPO REF PATH
raw_url() { echo "https://raw.githubusercontent.com/$1/$2/$3"; }

# fetch URL OUT: download, fail on HTTP errors and on empty files.
fetch() {
    curl -fsSL --retry 3 --retry-all-errors -o "$2" "$1" || die "download failed: $1"
    [ -s "$2" ] || die "download is empty: $1"
}

# run_remote NAME URL [ARGS...]: fetch a setup script and run it; its output
# goes to a log file, whose tail is shown when it fails.
run_remote() {
    local name="$1" url="$2" script log
    shift 2
    script="$NEBULA_LOG_DIR/$name.sh"
    log="$NEBULA_LOG_DIR/$name.log"
    fetch "$url" "$script"
    if ! bash "$script" "$@" > "$log" 2>&1; then
        tail -n 40 "$log"
        die "$name failed (full log: $log)"
    fi
}

# Patch fuzz policy:
#   in-repo patches (scripts/goodies/patches/*) are kept fuzz-free per ROM, so
#   they apply with LOCAL_PATCH_FUZZ (default 0): a ROM bump that moves their
#   context fails loudly instead of landing a hunk in the wrong place;
#   remote patches (URLs) apply with PATCH_FUZZ (default 5), and any hunk that
#   needs fuzz is reported as a warning; STRICT_PATCHES=1 makes that fatal too.
# Real runs pass --no-backup-if-mismatch, so offsets leave no *.orig files.
PATCH_FUZZ="${PATCH_FUZZ:-5}"
LOCAL_PATCH_FUZZ="${LOCAL_PATCH_FUZZ:-0}"
STRICT_PATCHES="${STRICT_PATCHES:-0}"

# apply_patches FILE_OR_URL...: skip patches already applied, apply the rest.
apply_patches() {
    local src name tmp out fuzz
    for src in "$@"; do
        # dir/file, so bore/lineageos.patch and mglru/lineageos.patch differ
        name="$(basename "$(dirname "$src")")/$(basename "$src")"
        tmp="$NEBULA_LOG_DIR/patch-${name//\//_}"
        echo "-- Applying patch: $name"
        if [[ "$src" == http://* || "$src" == https://* ]]; then
            fetch "$src" "$tmp"
            fuzz="$PATCH_FUZZ"
        else
            [ -s "$src" ] || die "patch not found: $src"
            cp "$src" "$tmp"
            fuzz="$LOCAL_PATCH_FUZZ"
        fi
        if out=$(patch --dry-run -R -p1 -f --fuzz="$fuzz" < "$tmp" 2>&1); then
            echo "-- Already applied upstream, skipping: $name"
            echo "$out" | grep -q 'with fuzz' && gh_warn "$name: taken as already applied, but only with fuzz"
            continue
        fi
        if ! out=$(patch --dry-run -p1 -f --fuzz="$fuzz" < "$tmp" 2>&1); then
            echo "$out" | grep -E 'FAILED|rej|malformed|can.t find' | head -n 20
            die "patch does not apply at fuzz $fuzz: $name"
        fi
        if echo "$out" | grep -q 'with fuzz'; then
            gh_warn "$name applies with fuzz: $(echo "$out" | grep 'with fuzz' | tr '\n' ';')"
            [ "$STRICT_PATCHES" = "1" ] && die "STRICT_PATCHES=1: $name needs fuzz"
        fi
        patch -s -p1 -f --no-backup-if-mismatch --fuzz="$fuzz" < "$tmp" > /dev/null || die "patch failed: $name"
    done
}

# defconfig_set OPTION VALUE: set an option in $MAIN_DEFCONFIG once, last wins.
defconfig_set() {
    local opt="${1#CONFIG_}" val="${2:-y}"
    sed -i -E -e "/^CONFIG_${opt}=/d" -e "/^# CONFIG_${opt} is not set/d" "$MAIN_DEFCONFIG"
    if [ "$val" = "n" ]; then
        echo "# CONFIG_${opt} is not set" >> "$MAIN_DEFCONFIG"
    else
        echo "CONFIG_${opt}=${val}" >> "$MAIN_DEFCONFIG"
    fi
}
