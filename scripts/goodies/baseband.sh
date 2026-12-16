#!/bin/bash

# Defaults exports
BBG_REPO_URL="https://github.com/vc-teahouse/Baseband-guard"
export BBG_SETUP_URI="$(raw_url vc-teahouse/Baseband-guard "$BBG_REF" setup.sh)"

echo "-- Setting up Baseband Guard..."
# setup.sh clones with "git clone --branch <ref>", which takes no commit SHA;
# clone at the pinned commit first, so it only checks the ref out.
if [ ! -d Baseband-guard/.git ]; then
    git clone -q "$BBG_REPO_URL" Baseband-guard || die "could not clone Baseband-guard"
fi
git -C Baseband-guard checkout -q "$BBG_REF" || die "Baseband-guard has no BBG_REF=$BBG_REF"
# setup.sh needs gawk (mawk lacks match(s, re, arr)).
command -v gawk > /dev/null || die "gawk is required by the Baseband-guard setup script"
run_remote bbg-setup "$BBG_SETUP_URI" "$BBG_REF"
echo "CONFIG_BBG=y" >> "$MAIN_DEFCONFIG"
# allow-list cache insert under a lock (concurrent LSM hooks), ratelimited deny details
apply_patches "scripts/goodies/patches/security/bbg-allowlist-lock.patch"

# Check and configure LSM Hooks
if grep -q "#define DEFINE_LSM(lsm)" "include/linux/lsm_hooks.h" 2>/dev/null; then
    if grep -q "^CONFIG_LSM=" "$MAIN_DEFCONFIG"; then
        sed -i 's/^\(CONFIG_LSM=".*\)"/\1,baseband_guard"/' "$MAIN_DEFCONFIG"
        echo "-- Appended baseband_guard to existing CONFIG_LSM."
    else
        echo 'CONFIG_LSM="lockdown,yama,loadpin,safesetid,integrity,selinux,smack,tomoyo,apparmor,bpf,baseband_guard"' >> "$MAIN_DEFCONFIG"
        echo "-- Added default CONFIG_LSM with baseband_guard."
    fi
fi

# Check and remove duplicate task_security_struct
if grep -q "struct[[:space:]]\+task_security_struct[[:space:]]\+\*selinux_cred" "security/selinux/include/objsec.h" 2>/dev/null; then
    echo "-- Removing duplicate task_security_struct definition..."
    sed -i '/static inline struct task_security_struct \*selinux_cred/,/[[:space:]]*}/d' security/baseband-guard/tracing/tracing.c
fi