#!/usr/bin/env bash
# Local build for Nebula (davinci), mirroring .github/workflows/*.yml.
# Runs on Linux or WSL2; --docker builds inside docker/Dockerfile (same apt deps as CI).
#   ./local-build.sh lineageos            # -> work/Nebula-LineageOS-davinci-BakaSU-<date>.zip
#   ./local-build.sh pixelos --docker
# Env: WORK_DIR (default ./work), CCACHE_DIR (default WORK_DIR/.ccache), KEEP_SRC=1 reuses the tree,
#      BORE_VARIANT (hybrid|510) and any *_REF of scripts/sources.lock, as for build.sh.
# Downloads: kernel tree (~250 MB, depth 1), Neutron clang (~600 MB, once), AnyKernel3.
set -euo pipefail

usage() { echo "Usage: $0 <lineageos|pixelos|derpfest|crdroid> [--docker]"; exit 1; }
[ $# -ge 1 ] || usage
ROM="$1"; shift
USE_DOCKER=0
for a in "$@"; do
    case "$a" in
        --docker) USE_DOCKER=1 ;;
        *) usage ;;
    esac
done

case "$ROM" in
    lineageos) REPO="LineageOS/android_kernel_xiaomi_sm6150";      NAME="LineageOS" ;;
    pixelos)   REPO="PixelOS-Devices/android_kernel_xiaomi_sm6150"; NAME="PixelOS" ;;
    derpfest)  REPO="DerpFest-Devices/kernel_xiaomi_sm6150";       NAME="Derpfest" ;;
    crdroid)   REPO="crdroidandroid/android_kernel_xiaomi_sm6150";  NAME="crDroid" ;;
    *) usage ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK_DIR="${WORK_DIR:-$HERE/work}"
mkdir -p "$WORK_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"

if [ "$USE_DOCKER" = 1 ]; then
    command -v docker >/dev/null || { echo "Fatal: docker not found"; exit 1; }
    docker build -t nebula-builder "$HERE/docker"
    exec docker run --rm -t \
        -u "$(id -u):$(id -g)" \
        -e WORK_DIR=/work -e KEEP_SRC="${KEEP_SRC:-}" -e BORE_VARIANT="${BORE_VARIANT:-hybrid}" \
        -v "$HERE:/src:ro" -v "$WORK_DIR:/work" \
        nebula-builder bash /src/local-build.sh "$ROM"
fi

for t in git curl zstd make bc bison flex zip ccache jq gawk; do
    command -v "$t" >/dev/null || { echo "Fatal: missing $t (docker/Dockerfile has the CI package list)"; exit 1; }
done

export CCACHE_DIR="${CCACHE_DIR:-$WORK_DIR/.ccache}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-3G}"
export CCACHE_BASEDIR="$WORK_DIR"
export CCACHE_NOHASHDIR=true
export CCACHE_SLOPPINESS=time_macros,include_file_mtime,include_file_ctime

SRC="$WORK_DIR/android_kernel_xiaomi_sm6150-$ROM"
BRANCH=$(git ls-remote --symref "https://github.com/$REPO.git" HEAD | awk '/^ref:/{sub("refs/heads/","",$2); print $2}')
[ -n "$BRANCH" ] || { echo "Fatal: could not resolve default branch for $REPO"; exit 1; }
echo "- $NAME: $REPO @ $BRANCH"

if [ -n "${KEEP_SRC:-}" ] && [ -d "$SRC/.git" ]; then
    echo "- Reusing $SRC (KEEP_SRC set: already-applied patches will not re-apply cleanly)"
else
    # Keep the downloaded toolchain and the ThinLTO cache across fresh clones
    if [ -d "$SRC/clang" ]; then rm -rf "$WORK_DIR/.clang-$ROM"; mv "$SRC/clang" "$WORK_DIR/.clang-$ROM"; fi
    if [ -d "$SRC/out/.thinlto-cache" ]; then rm -rf "$WORK_DIR/.thinlto-$ROM"; mv "$SRC/out/.thinlto-cache" "$WORK_DIR/.thinlto-$ROM"; fi
    rm -rf "$SRC"
    git clone --depth=1 -b "$BRANCH" "https://github.com/$REPO.git" "$SRC"
    if [ -d "$WORK_DIR/.clang-$ROM" ]; then mv "$WORK_DIR/.clang-$ROM" "$SRC/clang"; fi
    if [ -d "$WORK_DIR/.thinlto-$ROM" ]; then mkdir -p "$SRC/out"; mv "$WORK_DIR/.thinlto-$ROM" "$SRC/out/.thinlto-cache"; fi
fi
cp "$HERE/build.sh" "$SRC/"
cp -r "$HERE/scripts" "$SRC/"
chmod +x "$SRC/build.sh"

ccache -z >/dev/null
START=$(date +%s)
( cd "$SRC" && ./build.sh "$ROM" davinci )
echo "- Build wall time: $(( $(date +%s) - START ))s"
ccache -s

IMG="$SRC/out/arch/arm64/boot/Image.gz"
[ -f "$IMG" ] || { echo "Fatal: $IMG not produced"; exit 1; }

# AnyKernel3 at the commit pinned in scripts/sources.lock, as CI does
ANYKERNEL3_REF=$(bash -c 'source "$1"; echo "$ANYKERNEL3_REF"' _ "$HERE/scripts/sources.lock" 2>/dev/null || true)
AK="$WORK_DIR/AnyKernel3"
rm -rf "$AK"
git init -q "$AK"
git -C "$AK" fetch -q --depth 1 https://github.com/Drsexo/AnyKernel3 "${ANYKERNEL3_REF:-HEAD}"
git -C "$AK" checkout -q FETCH_HEAD
rm -rf "$AK/.git"
# Nebula flash steps overlay
sed "s/@NEBULA_ROM@/$ROM/" "$HERE/ak3/anykernel.sh" > "$AK/anykernel.sh"
cp "$IMG" "$AK/"
printf '\nBuild timestamp: %s\n' "$(date +%s)" >> "$AK/banner"
SUFFIX=""
[ "${BORE_VARIANT:-hybrid}" = "hybrid" ] || SUFFIX="-bore$BORE_VARIANT"
ZIP="$WORK_DIR/Nebula-$NAME-davinci-BakaSU$SUFFIX-$(date +%Y%m%d).zip"
rm -f "$ZIP"
( cd "$AK" && zip -rq9 "$ZIP" ./* )
( cd "$WORK_DIR" && sha256sum "$(basename "$ZIP")" )
echo "- Done: $ZIP"
