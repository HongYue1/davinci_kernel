#!/bin/bash
# bump-sources.sh: point scripts/sources.lock at the newest upstream commits.
# Prints a summary of what moved; exits 0 with no change when all are current.
# Usage: scripts/bump-sources.sh [KEY...]   (default: all keys)
set -euo pipefail
cd "$(dirname "$0")/.."
LOCK=scripts/sources.lock

head_of() {  # head_of OWNER/REPO -> SHA of the default branch
    git ls-remote "https://github.com/$1" HEAD | awk 'NR==1{print $1}'
}
latest_tag() {  # latest_tag OWNER/REPO -> newest v* tag by version sort
    git ls-remote --tags --sort=-v:refname "https://github.com/$1" 'v*' \
        | awk 'index($2,"^{}")==0 {sub("refs/tags/","",$2); print $2; exit}'
}
neutron_tag() {
    curl -fsSL https://raw.githubusercontent.com/Neutron-Toolchains/clang-build-catalogue/main/latest.txt \
        | grep -A1 '^\[tag\]' | tail -n1 | tr -d '[:space:]'
}

resolve() {
    case "$1" in
        BAKASU_REF)                head_of Baka-SU/BakaSU ;;
        NONGKI_REF)                head_of JackA1ltman/NonGKI_Kernel_Build_2nd ;;
        BBG_REF)                   head_of vc-teahouse/Baseband-guard ;;
        NOMOUNT_REF)               latest_tag maxsteeel/nomount ;;
        DROIDSPACES_OSS_REF)       head_of ravindu644/Droidspaces-OSS ;;
        DROIDSPACES_BACKPORTS_REF) head_of Droidspaces/droidspaces-backports ;;
        LINEAGE_HIDE_REF)          head_of 3515615107/Lineage_Hide ;;
        LS_PATCHES_REF)            head_of TheSillyOk/kernel_ls_patches ;;
        ANYKERNEL3_REF)            head_of Drsexo/AnyKernel3 ;;
        NEUTRON_TAG)               neutron_tag ;;
        # pinned by hand: the f2fs compat patches are made against this commit
        PIXELOS_F2FS_REF)          sed -nE 's/^: "\$\{PIXELOS_F2FS_REF:=([^}]*)\}"/\1/p' "$LOCK" ;;
        *) echo "unknown key $1" >&2; return 1 ;;
    esac
}

keys=("$@")
[ ${#keys[@]} -gt 0 ] || mapfile -t keys < <(sed -nE 's/^: "\$\{([A-Z0-9_]+):=.*/\1/p' "$LOCK")

changed=0
for key in "${keys[@]}"; do
    old=$(sed -nE "s/^: \"\\$\{${key}:=([^}]*)\}\"/\1/p" "$LOCK")
    new=$(resolve "$key") || { echo "$key: could not resolve, kept $old" >&2; continue; }
    [ -n "$new" ] || { echo "$key: empty answer, kept $old" >&2; continue; }
    if [ "$old" != "$new" ]; then
        sed -i -E "s|^(: \"\\$\{${key}:=)[^}]*(\}\")|\1${new}\2|" "$LOCK"
        echo "$key: $old -> $new"
        changed=1
    fi
done
[ "$changed" = 1 ] || echo "All pinned sources are current."
