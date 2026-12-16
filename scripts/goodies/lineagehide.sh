#!/bin/bash

# Lineage_Hide procfs scrub, applied with the upstream script.

# LINEAGE_HIDE_REF is pinned in scripts/sources.lock

lh_die() { echo "-- Fatal: $*"; exit 1; }

cd "${KERNEL_DIR:-.}" || lh_die "could not enter the kernel root"

echo "-- Setting up Lineage_Hide kernel patches..."
LINEAGE_HIDE_RAW="$(raw_url 3515615107/Lineage_Hide "$LINEAGE_HIDE_REF" scripts/patch/add_sus_lineage_hide.sh)"
run_remote lineage-hide "$LINEAGE_HIDE_RAW" "$PWD"

# KernelSU SELinux hide: refuse the privileged-context probes apps use to
# detect root through /sys/fs/selinux (adbroot, shell+su, fsck_untrusted) and
# keep the KernelSU version free of the -dirty suffix. Needs the KernelSU
# tree, so it runs after kernelsu.sh (goodies.sh order).
echo "-- Hardening the KernelSU SELinux hide against app probes..."
LINEAGE_HIDE_SELINUX_RAW="$(raw_url 3515615107/Lineage_Hide "$LINEAGE_HIDE_REF" scripts/patch/aosp_selinux_hide.sh)"
run_remote lineage-hide-selinux "$LINEAGE_HIDE_SELINUX_RAW" "$PWD"

# Taint hide: /proc/sys/kernel/tainted reads 0 (writes still add taint;
# oops/dmesg keep the real flags). Used to sit unlabeled inside the MGLRU
# patch (LOS/crDroid only); now explicit and applied on every ROM.
echo "-- Hiding kernel taint from /proc/sys/kernel/tainted..."
sed -i 's/^\tunsigned long tmptaint = get_taint();/\tunsigned long tmptaint = 0; \/* Nebula hide: report no taint *\//' kernel/sysctl.c
grep -q 'tmptaint = 0; /\* Nebula hide' kernel/sysctl.c || lh_die "could not hide taint in kernel/sysctl.c"
