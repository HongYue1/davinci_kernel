#!/bin/bash

# Droidspaces integration for davinci (sm6150, 4.14 non-GKI).
# The upstream GKI/5.4+ paths do not apply to this tree and are dropped.

DROIDSPACES_BACKPORTS="${DROIDSPACES_BACKPORTS:-true}"
# DROIDSPACES_BACKPORTS_REF and DROIDSPACES_OSS_REF are pinned in scripts/sources.lock

DS_OSS_PATCHES="${DROIDSPACES_OSS_PATCHES:-https://raw.githubusercontent.com/ravindu644/Droidspaces-OSS/${DROIDSPACES_OSS_REF}/Documentation/resources/kernel-patches}"
DS_BACKPORTS_RAW="${DROIDSPACES_BACKPORTS_RAW:-https://raw.githubusercontent.com/Droidspaces/droidspaces-backports/${DROIDSPACES_BACKPORTS_REF}}"
export DROIDSPACES_XT_QTAGUID="${DROIDSPACES_XT_QTAGUID:-$DS_OSS_PATCHES/non-GKI/01.fix_kernel_panic_in_xt_qtaguid.patch}"
export DROIDSPACES_CGROUP="${DROIDSPACES_CGROUP:-$DS_OSS_PATCHES/non-GKI/02.fix_restore%20cgroup%20file%20prefix%20handling%20.patch}"
DS_START_DIR="$PWD"
DS_TMP="$(mktemp -d "${TMPDIR:-/tmp}/droidspaces.XXXXXX")" || { echo "-- Fatal: Droidspaces could not create a temporary directory"; exit 1; }
DS_BACKPORT_CACHE="$DS_TMP/backports"
DS_PATCH_APPLIED=0
DS_PATCH_SKIPPED=0
DS_PATCH_FAILED=0
DS_PATCH_SEQ=0

ds_log() { echo "-- Droidspaces: $*"; }
ds_warn() { echo "-- Droidspaces: WARNING: $*"; }
ds_err() { echo "-- Droidspaces: ERROR: $*"; }

ds_cleanup() {
    cd "$DS_START_DIR" 2>/dev/null || true
    [ -n "$DS_TMP" ] && rm -rf "$DS_TMP"
}

ds_die() {
    ds_err "$*"
    ds_cleanup
    exit 1
}

ds_fetch() {
    local url="$1" out="$2"
    if command -v curl >/dev/null 2>&1; then
        if [ -n "$GITHUB_TOKEN" ]; then
            curl -fsSL --retry 3 --retry-all-errors -H "Authorization: Bearer $GITHUB_TOKEN" -o "$out" "$url"
        else
            curl -fsSL --retry 3 --retry-all-errors -o "$out" "$url"
        fi
    elif command -v wget >/dev/null 2>&1; then
        if [ -n "$GITHUB_TOKEN" ]; then
            wget -q --header="Authorization: Bearer $GITHUB_TOKEN" -O "$out" "$url"
        else
            wget -qO "$out" "$url"
        fi
    else
        return 1
    fi
}

ds_src_has() {
    grep -qE -- "$2" "$1" 2>/dev/null
}

ds_feature() {
    case "$1" in
        pidfd_open)              ds_src_has kernel/pid.c 'SYSCALL_DEFINE2\(pidfd_open' ;;
        waitid_P_PIDFD)          ds_src_has include/uapi/linux/wait.h 'P_PIDFD' ;;
        SO_BINDTOIFINDEX)        ds_src_has include/uapi/asm-generic/socket.h 'SO_BINDTOIFINDEX' ;;
        STATX_MNT_ID)            ds_src_has include/uapi/linux/stat.h 'STATX_MNT_ID' ;;
        STATX_ATTR_MOUNT_ROOT)   ds_src_has include/uapi/linux/stat.h 'STATX_ATTR_MOUNT_ROOT' ;;
        utimensat_AT_EMPTY_PATH) ds_src_has fs/utimes.c 'AT_EMPTY_PATH' ;;
        faccessat2)              ds_src_has include/uapi/asm-generic/unistd.h '__NR_faccessat2' ;;
        close_range)             ds_src_has include/uapi/asm-generic/unistd.h '__NR_close_range' ;;
        nexthop_RTNLGRP)         ds_src_has include/uapi/linux/rtnetlink.h 'RTNLGRP_NEXTHOP' ;;
        cgroup_events_frozen)    ds_src_has kernel/cgroup/cgroup.c 'frozen (%d|0)' || ds_src_has kernel/cgroup.c 'frozen (%d|0)' ;;
        *) return 1 ;;
    esac
}

ds_patch_targets() {
    awk '
        /^--- a\// {
            p = substr($0, 7)
            sub(/\t.*/, "", p)
            print p
        }
        /^\+\+\+ b\// {
            p = substr($0, 7)
            sub(/\t.*/, "", p)
            print p
        }
    ' "$1" | sort -u
}

ds_patch_snapshot() {
    local file="$1" dir="$2" target
    mkdir -p "$dir/files"
    : >"$dir/existing"
    while IFS= read -r target; do
        [ -f "$target" ] || continue
        mkdir -p "$dir/files/$(dirname "$target")"
        cp -a "$target" "$dir/files/$target"
        printf '%s\n' "$target" >>"$dir/existing"
    done < <(ds_patch_targets "$file")
}

ds_patch_rollback() {
    local file="$1" dir="$2" target
    while IFS= read -r target; do
        rm -f "$target.rej" "$target.orig"
        if [ -f "$dir/files/$target" ]; then
            cp -a "$dir/files/$target" "$target"
        else
            rm -f "$target"
        fi
    done < <(ds_patch_targets "$file")
}

ds_patch_clean_rejects() {
    local file="$1" target
    while IFS= read -r target; do
        rm -f "$target.rej" "$target.orig"
    done < <(ds_patch_targets "$file")
}

ds_patch() {
    local file="$1" label="$2" required="${3:-false}" fuzz="${4:-5}" quiet="${5:-false}"
    local snap

    if [ ! -f "$file" ]; then
        ds_warn "$label: patch file not found ($file)."
        DS_PATCH_FAILED=$((DS_PATCH_FAILED + 1))
        return 1
    fi

    if patch -p1 --fuzz="$fuzz" -s -f -R --dry-run <"$file" >/dev/null 2>&1; then
        ds_patch_clean_rejects "$file"
        ds_log "$label: already applied, skipping."
        DS_PATCH_SKIPPED=$((DS_PATCH_SKIPPED + 1))
        return 0
    fi

    local dry
    if ! dry=$(patch -p1 --fuzz="$fuzz" -f --dry-run <"$file" 2>&1); then
        ds_patch_clean_rejects "$file"
        if [ "$required" = "true" ]; then
            ds_err "$label: patch does not apply."
        elif [ "$quiet" != "true" ]; then
            ds_warn "$label: patch does not apply, skipping."
        fi
        DS_PATCH_FAILED=$((DS_PATCH_FAILED + 1))
        return 1
    fi

    if printf '%s\n' "$dry" | grep -q 'with fuzz'; then
        gh_warn "Droidspaces $label applies with fuzz: $(printf '%s\n' "$dry" | grep 'with fuzz' | tr '\n' ';')"
    fi

    snap="$DS_TMP/patch-snap/$DS_PATCH_SEQ"
    DS_PATCH_SEQ=$((DS_PATCH_SEQ + 1))
    ds_patch_snapshot "$file" "$snap"

    if patch -p1 --fuzz="$fuzz" -s -f --no-backup-if-mismatch <"$file" >/dev/null 2>&1; then
        ds_patch_clean_rejects "$file"
        rm -rf "$snap"
        ds_log "$label: applied."
        DS_PATCH_APPLIED=$((DS_PATCH_APPLIED + 1))
        return 0
    fi

    ds_patch_rollback "$file" "$snap"
    rm -rf "$snap"
    ds_warn "$label: patch failed, changes reverted and .rej files removed."
    DS_PATCH_FAILED=$((DS_PATCH_FAILED + 1))
    return 1
}

# fs/mount.h has no include guard; keep only the first include of it.
ds_dedupe_include() {
    local f="$1" hdr="$2" n

    [ -f "$f" ] || return 0
    n=$(grep -cxF "#include \"$hdr\"" "$f")
    [ "$n" -gt 1 ] || return 0
    awk -v line="#include \"$hdr\"" '
        $0 == line { if (seen++) next }
        { print }
    ' "$f" >"$f.ds-tmp" && mv "$f.ds-tmp" "$f"
    ds_log "removed duplicate #include \"$hdr\" from $f."
}

ds_config() {
    local opt="${1#CONFIG_}" val="${2:-y}"

    sed -i -E \
        -e "/^CONFIG_${opt}=/d" \
        -e "/^# CONFIG_${opt} is not set[[:space:]]*$/d" \
        "$MAIN_DEFCONFIG" || ds_die "could not update $MAIN_DEFCONFIG"

    if [ "$val" = "n" ]; then
        echo "# CONFIG_${opt} is not set" >>"$MAIN_DEFCONFIG"
    else
        echo "CONFIG_${opt}=${val}" >>"$MAIN_DEFCONFIG"
    fi
}

ds_config_group() {
    local title="$1"
    shift
    ds_log "  $title"
    local opt
    for opt in "$@"; do
        ds_config "$opt" "y"
    done
}

# --- non-GKI --------------------------------------------------------------

ds_apply_nongki_patches() {
    local xt="$DS_TMP/01.xt_qtaguid.patch"
    local cg="$DS_TMP/02.cgroup.patch"

    if [ -f net/netfilter/xt_qtaguid.c ]; then
        ds_log "applying the xt_qtaguid panic fix..."
        ds_fetch "$DROIDSPACES_XT_QTAGUID" "$xt" || ds_die "could not download the xt_qtaguid patch"
        [ -s "$xt" ] || ds_die "the xt_qtaguid patch download is empty"
        ds_patch "$xt" "xt_qtaguid panic fix" "true" 5 ||
            ds_die "failed to apply the Droidspaces xt_qtaguid patch"
    else
        ds_log "xt_qtaguid not present in this tree, skipping its patch."
    fi

    if [ -f kernel/cgroup/cgroup.c ] || [ -f kernel/cgroup.c ]; then
        # netprio_cgroup reads the kernfs node id; its type differs between trees.
        if [ -f include/net/netprio_cgroup.h ] || [ -f net/core/netprio_cgroup.c ]; then
            if grep -q "union kernfs_node_id" include/linux/kernfs.h; then
                ds_log "netprio: union kernfs_node_id, switching to ->kn->id.id."
                sed -i 's/css->cgroup->id/css->cgroup->kn->id.id/g' include/net/netprio_cgroup.h
                sed -i 's/css->cgroup->id/css->cgroup->kn->id.id/g' net/core/netprio_cgroup.c
            else
                ds_log "netprio: scalar kernfs_node id, switching to ->kn->id."
                sed -i 's/css->cgroup->id/css->cgroup->kn->id/g' include/net/netprio_cgroup.h
                sed -i 's/css->cgroup->id/css->cgroup->kn->id/g' net/core/netprio_cgroup.c
            fi
        fi

        ds_log "applying the cgroup file prefix fix..."
        ds_fetch "$DROIDSPACES_CGROUP" "$cg" || ds_die "could not download the cgroup patch"
        [ -s "$cg" ] || ds_die "the cgroup patch download is empty"
        ds_patch "$cg" "cgroup file prefix fix" "true" 5 ||
            ds_die "failed to apply the Droidspaces cgroup patch"
    else
        ds_warn "cgroup core not found, skipping the cgroup patch."
    fi
}

ds_apply_nongki_configs() {
    ds_log "applying non-GKI configs..."

    ds_config_group "IPC mechanisms" \
        CONFIG_SYSCTL CONFIG_SYSVIPC CONFIG_POSIX_MQUEUE
    ds_config_group "Core namespaces" \
        CONFIG_NAMESPACES CONFIG_PID_NS CONFIG_UTS_NS CONFIG_IPC_NS
    ds_config_group "Seccomp" \
        CONFIG_SECCOMP CONFIG_SECCOMP_FILTER
    ds_config_group "Control groups" \
        CONFIG_CGROUPS CONFIG_CGROUP_SCHED \
        CONFIG_FAIR_GROUP_SCHED CONFIG_CGROUP_FREEZER CONFIG_CGROUP_CPUACCT
    if [ "$ROM_IMPORT" != "pixelos" ]; then
        ds_config_group "Control groups (device, net_prio)" \
            CONFIG_CGROUP_DEVICE CONFIG_CGROUP_NET_PRIO
        ds_config_group "Resource limits" \
            CONFIG_MEMCG CONFIG_MEMCG_SWAP CONFIG_MEMCG_SWAP_ENABLED \
            CONFIG_CFS_BANDWIDTH CONFIG_CGROUP_PIDS
    fi
    ds_config_group "Device filesystem" \
        CONFIG_DEVTMPFS
    ds_config_group "Overlay filesystem (volatile mode)" \
        CONFIG_OVERLAY_FS
    ds_config_group "tmpfs xattr and POSIX ACL (NixOS)" \
        CONFIG_TMPFS_POSIX_ACL CONFIG_TMPFS_XATTR
    ds_config_group "Firmware loading" \
        CONFIG_FW_LOADER CONFIG_FW_LOADER_USER_HELPER CONFIG_FW_LOADER_COMPRESS
    ds_config_group "Network isolation (NAT/none)" \
        CONFIG_NET_NS CONFIG_VETH CONFIG_BRIDGE CONFIG_NETFILTER \
        CONFIG_BRIDGE_NETFILTER CONFIG_NETFILTER_ADVANCED CONFIG_NF_CONNTRACK \
        CONFIG_IP_NF_IPTABLES CONFIG_IP_NF_FILTER CONFIG_NF_NAT \
        CONFIG_IP_NF_TARGET_MASQUERADE CONFIG_NETFILTER_XT_TARGET_MASQUERADE \
        CONFIG_NETFILTER_XT_TARGET_TCPMSS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE \
        CONFIG_NF_CONNTRACK_NETLINK CONFIG_NF_NAT_REDIRECT \
        CONFIG_IP_ADVANCED_ROUTER CONFIG_IP_MULTIPLE_TABLES
    ds_config_group "IPv4 legacy compat" \
        CONFIG_NF_CONNTRACK_IPV4 CONFIG_NF_NAT_IPV4 CONFIG_IP_NF_NAT
    ds_config_group "IPv6 NAT (NAT66)" \
        CONFIG_IPV6 CONFIG_IPV6_MULTIPLE_TABLES CONFIG_IPV6_SUBTREES \
        CONFIG_IP6_NF_IPTABLES CONFIG_IP6_NF_FILTER CONFIG_IP6_NF_MANGLE
    ds_config CONFIG_NF_CONNTRACK_IPV6 "y"
    if [ "$ROM_IMPORT" != "pixelos" ]; then
        ds_config_group "IPv6 NAT (NAT66) rules" \
            CONFIG_IP6_NF_NAT CONFIG_IP6_NF_TARGET_MASQUERADE
        ds_config CONFIG_NF_NAT_IPV6 "y"
    fi
    ds_config_group "Macvlan mode" \
        CONFIG_MACVLAN
    ds_config_group "Sparse image containers (loop + ext4)" \
        CONFIG_BLK_DEV_LOOP CONFIG_EXT4_FS
    ds_config_group "FUSE and TUN inside containers" \
        CONFIG_FUSE_FS CONFIG_TUN
    ds_config_group "Firewall (UFW/Fail2Ban)" \
        CONFIG_NETFILTER_XT_MATCH_COMMENT CONFIG_NETFILTER_XT_MATCH_STATE \
        CONFIG_NETFILTER_XT_MATCH_CONNTRACK CONFIG_NETFILTER_XT_MATCH_MULTIPORT \
        CONFIG_NETFILTER_XT_MATCH_HL CONFIG_NETFILTER_XT_TARGET_REJECT \
        CONFIG_IP_NF_TARGET_REJECT CONFIG_IP6_NF_TARGET_REJECT \
        CONFIG_NETFILTER_XT_TARGET_LOG CONFIG_IP_NF_TARGET_ULOG \
        CONFIG_NETFILTER_XT_MATCH_RECENT CONFIG_NETFILTER_XT_MATCH_LIMIT \
        CONFIG_NETFILTER_XT_MATCH_HASHLIMIT CONFIG_NETFILTER_XT_MATCH_OWNER \
        CONFIG_NETFILTER_XT_MATCH_PKTTYPE CONFIG_NETFILTER_XT_MATCH_MARK \
        CONFIG_NETFILTER_XT_TARGET_MARK CONFIG_IP_SET CONFIG_IP_SET_HASH_IP \
        CONFIG_IP_SET_HASH_NET CONFIG_NETFILTER_XT_SET \
        CONFIG_NETFILTER_NETLINK_QUEUE CONFIG_NETFILTER_NETLINK_LOG \
        CONFIG_NETFILTER_XT_TARGET_NFLOG
    ds_config_group "User namespaces (Docker, sandboxing)" \
        CONFIG_USER_NS
    # No CONFIG_NF_TABLES: with no NF_TABLES_INET/IPV4/IPV6 family and no NFT_*
    # expression it only adds the nf_tables netlink core (a frequent LPE source)
    # and no nft ruleset can be built; containers use iptables-legacy (IP_NF_*).
    # No CONFIG_ANDROID_PARANOID_NETWORK line: no Kconfig in these trees defines
    # it (INTERNET is enforced by netd's BPF program), so it did nothing.
}

# --- systemd 258-262 backports --------------------------------------------

ds_backport_file() {
    local rel="$1" file
    file="$DS_BACKPORT_CACHE/${rel//\//_}"

    if [ ! -s "$file" ]; then
        if ! ds_fetch "$DS_BACKPORTS_RAW/$rel" "$file" || [ ! -s "$file" ]; then
            return 1
        fi
    fi
    printf '%s\n' "$file"
}

# ds_patch_drop_files PATCH OUT FILE...: copy PATCH without the sections for FILE...
ds_patch_drop_files() {
    local in="$1" out="$2"
    shift 2
    awk -v drop=" $* " '
        /^diff --git a\// { skip = (index(drop, " " substr($3, 3) " ") > 0) }
        !skip { print }
    ' "$in" >"$out"
}

# Some trees already carry part of a backport: drop those files' hunks, or fuzz
# lands them elsewhere (a second pidfd_pid() in fork.c broke PixelOS).
ds_backport_prune() {
    local rel="$1" file="$2" drop=()
    case "$rel" in
        */0001-pidfd-add-P_PIDFD-to-waitid.patch)
            grep -qE '^struct pid \*pidfd_pid\(const struct file \*file\)' kernel/fork.c kernel/pid.c 2>/dev/null &&
                drop+=(kernel/fork.c)
            grep -q 'pidfd_pid(const struct file' include/linux/pid.h 2>/dev/null &&
                drop+=(include/linux/pid.h)
            ;;
    esac
    if [ ${#drop[@]} -eq 0 ]; then
        printf '%s\n' "$file"
        return 0
    fi
    ds_patch_drop_files "$file" "$file.pruned" "${drop[@]}"
    ds_log "${rel##*/}: tree already has pidfd_pid(), dropping hunks for ${drop[*]}." >&2
    printf '%s\n' "$file.pruned"
}

ds_backport_patch() {
    local rel="$1" label="$2" feature="${3:-}" file

    if [ -n "$feature" ] && ds_feature "$feature"; then
        ds_log "$label: $feature already present, skipping."
        DS_PATCH_SKIPPED=$((DS_PATCH_SKIPPED + 1))
        return 0
    fi

    file=$(ds_backport_file "$rel") || {
        ds_warn "$label: could not download $rel."
        DS_PATCH_FAILED=$((DS_PATCH_FAILED + 1))
        return 1
    }
    case "$rel" in
        */0001-pidfd-add-P_PIDFD-to-waitid.patch)
            # PixelOS carries the 5.x pid API (PIDTYPE_TGID, pidfd_get_pid(fd, flags)):
            # the 4.14 patch redefines pidfd_get_pid() there and does not build.
            if grep -qE 'pidfd_get_pid\(unsigned int fd, unsigned int \*flags\)' kernel/pid.c 2>/dev/null; then
                ds_warn "$label: tree has the newer pidfd API (pidfd_get_pid(fd, flags)), skipping."
                DS_PATCH_SKIPPED=$((DS_PATCH_SKIPPED + 1))
                return 0
            fi
            ;;
    esac
    file=$(ds_backport_prune "$rel" "$file")
    ds_patch "$file" "$label" "false" 2
}

ds_backport_list() {
    local entry rel label feature
    for entry in "$@"; do
        IFS='|' read -r rel label feature <<<"$entry"
        ds_backport_patch "$rel" "$label" "$feature"
    done
}

# The stock patch expects syscall tables ending at pidfd_open (434); ours carry
# close_range (436) and epoll_pwait2 (441) already, so its count hunks miss and
# the dry-run rejects the whole patch. Force it, then add what the rejected
# hunks were supposed to add. The KernelSU hook does not collide with the
# fs/open.c hunks.
ds_faccessat2_repair() {
    local label="$1" n

    if ! grep -q '#define __NR_faccessat2' include/uapi/asm-generic/unistd.h; then
        sed -i '/^__SYSCALL(__NR_pidfd_open, sys_pidfd_open)/a #define __NR_faccessat2 439\n__SYSCALL(__NR_faccessat2, sys_faccessat2)' include/uapi/asm-generic/unistd.h
        ds_log "$label: added __NR_faccessat2 to asm-generic/unistd.h."
    fi
    n=$(sed -n 's/^#define __NR_syscalls \([0-9]\+\).*/\1/p' include/uapi/asm-generic/unistd.h | head -n1)
    if [ -n "$n" ] && [ "$n" -lt 440 ]; then
        sed -i "s/^#define __NR_syscalls $n\$/#define __NR_syscalls 440/" include/uapi/asm-generic/unistd.h
        ds_log "$label: bumped __NR_syscalls $n to 440."
    fi

    if ! grep -q '#define __NR_faccessat2' arch/arm64/include/asm/unistd32.h; then
        sed -i '/^__SYSCALL(__NR_pidfd_open, sys_pidfd_open)/a #define __NR_faccessat2 439\n__SYSCALL(__NR_faccessat2, sys_faccessat2)' arch/arm64/include/asm/unistd32.h
        ds_log "$label: added __NR_faccessat2 to arm64 unistd32.h."
    fi
    n=$(sed -n 's/^#define __NR_compat_syscalls[[:space:]]\+\([0-9]\+\).*/\1/p' arch/arm64/include/asm/unistd.h | head -n1)
    if [ -n "$n" ] && [ "$n" -lt 440 ]; then
        sed -i "s/^#define __NR_compat_syscalls[[:space:]]\+$n\$/#define __NR_compat_syscalls\t\t440/" arch/arm64/include/asm/unistd.h
        ds_log "$label: bumped __NR_compat_syscalls $n to 440."
    fi

    if [ -f arch/arm/tools/syscall.tbl ] && ! grep -q 'faccessat2' arch/arm/tools/syscall.tbl; then
        sed -i '/^434[[:space:]]\+common[[:space:]]\+pidfd_open/a 439\tcommon\tfaccessat2\t\t\tsys_faccessat2' arch/arm/tools/syscall.tbl
    fi
    if [ -f arch/x86/entry/syscalls/syscall_32.tbl ] && ! grep -q 'faccessat2' arch/x86/entry/syscalls/syscall_32.tbl; then
        sed -i '/^434[[:space:]]\+i386[[:space:]]\+pidfd_open/a 439\ti386\tfaccessat2\t\tsys_faccessat2' arch/x86/entry/syscalls/syscall_32.tbl
    fi
    if [ -f arch/x86/entry/syscalls/syscall_64.tbl ] && ! grep -q 'faccessat2' arch/x86/entry/syscalls/syscall_64.tbl; then
        sed -i '/^434[[:space:]]\+common[[:space:]]\+pidfd_open/a 439\tcommon\tfaccessat2\t\t\tsys_faccessat2' arch/x86/entry/syscalls/syscall_64.tbl
    fi

    grep -q '#define __NR_faccessat2' include/uapi/asm-generic/unistd.h ||
        ds_warn "$label: asm-generic/unistd.h still lacks faccessat2."
    grep -q '#define __NR_faccessat2' arch/arm64/include/asm/unistd32.h ||
        ds_warn "$label: arm64 compat table still lacks faccessat2."
}

ds_backport_faccessat2() {
    local rel="$1" label="$2" file before snap

    if ds_feature faccessat2; then
        ds_log "$label: faccessat2 already present, skipping."
        DS_PATCH_SKIPPED=$((DS_PATCH_SKIPPED + 1))
        return 0
    fi

    file=$(ds_backport_file "$rel") || {
        ds_warn "$label: could not download $rel."
        DS_PATCH_FAILED=$((DS_PATCH_FAILED + 1))
        return 1
    }

    before=$DS_PATCH_FAILED
    if ds_patch "$file" "$label" "false" 2 "true"; then
        return 0
    fi
    DS_PATCH_FAILED=$before

    snap="$DS_TMP/faccessat2-snap"
    ds_patch_snapshot "$file" "$snap"
    patch -p1 --fuzz=5 -s -f --no-backup-if-mismatch <"$file" >/dev/null 2>&1
    ds_patch_clean_rejects "$file"

    if ! grep -q 'long do_faccessat(int dfd' fs/open.c ||
        ! grep -q 'SYSCALL_DEFINE4(faccessat2' fs/open.c ||
        ! grep -q 'flags & ~(AT_EACCESS' fs/open.c; then
        ds_patch_rollback "$file" "$snap"
        rm -rf "$snap"
        ds_warn "$label: patch does not apply, skipping."
        DS_PATCH_FAILED=$((before + 1))
        return 1
    fi

    ds_faccessat2_repair "$label"
    rm -rf "$snap"
    ds_log "$label: applied with repaired syscall tables."
    DS_PATCH_APPLIED=$((DS_PATCH_APPLIED + 1))
    return 0
}

# No upstream patch for flat 4.14 trees; add the missing "frozen 0" line by hand.
ds_cgroup_frozen_fix() {
    local f bak

    ds_feature cgroup_events_frozen && return 0

    for f in kernel/cgroup/cgroup.c kernel/cgroup.c; do
        [ -f "$f" ] || continue
        grep -q 'static int cgroup_events_show' "$f" || continue
        bak="$f.ds-bak"
        cp -a "$f" "$bak" || return 1
        awk '
            /static int cgroup_events_show\(/ { infn = 1 }
            infn && !done && /^[[:space:]]*return 0;/ {
                print "\tseq_puts(seq, \"frozen 0\\n\");"
                done = 1
            }
            { print }
            infn && done { infn = 0 }
        ' "$f" >"$f.ds-tmp" && mv "$f.ds-tmp" "$f" || {
            rm -f "$f.ds-tmp"
            mv "$bak" "$f"
            return 1
        }
        if ds_feature cgroup_events_frozen; then
            rm -f "$bak"
            ds_log "cgroup: added the frozen key to cgroup.events."
            return 0
        fi
        mv "$bak" "$f"
        return 1
    done
    return 1
}

ds_pidfd_backport_414() {
    local rel
    ds_log "applying the 4.14 pidfd backport..."
    for rel in \
        "pidfd-backport-4.14/0001-BACKPORT-signal-add-pidfd_send_signal-syscall.patch" \
        "pidfd-backport-4.14/0002-UPSTREAM-signal-don-t-silently-convert-SI_USER-signa.patch" \
        "pidfd-backport-4.14/0003-UPSTREAM-signal-use-fdget-since-we-don-t-allow-O_PAT.patch" \
        "pidfd-backport-4.14/0004-BACKPORT-clone-add-CLONE_PIDFD.patch" \
        "pidfd-backport-4.14/0005-BACKPORT-signal-support-CLONE_PIDFD-with-pidfd_send_.patch" \
        "pidfd-backport-4.14/0006-UPSTREAM-fork-do-not-release-lock-that-wasn-t-taken.patch" \
        "pidfd-backport-4.14/0007-UPSTREAM-signal-improve-comments.patch" \
        "pidfd-backport-4.14/0008-UPSTREAM-pidfd-add-polling-support.patch" \
        "pidfd-backport-4.14/0009-BACKPORT-pid-add-pidfd_open.patch" \
        "pidfd-backport-4.14/0010-BACKPORT-arch-wire-up-pidfd_open.patch" \
        "pidfd-backport-4.14/0011-UPSTREAM-pidfd-fix-a-poll-race-when-setting-exit_sta.patch" \
        "pidfd-backport-4.14/0012-BACKPORT-arch-add-pidfd-and-io_uring-syscalls-everyw.patch"; do
        ds_backport_patch "$rel" "pidfd 4.14: ${rel##*/}"
    done
}

ds_backports_414() {
    if ! ds_feature pidfd_open; then
        ds_pidfd_backport_414
    else
        ds_log "pidfd already present, skipping the 4.14 pidfd backport."
    fi

    ds_log "applying the 4.14 systemd backport series..."
    ds_backport_list \
        "kernel-4.14-series/0001-pidfd-add-P_PIDFD-to-waitid.patch|4.14: waitid(P_PIDFD)|waitid_P_PIDFD" \
        "kernel-4.14-series/0002-fork-don-t-check-parent_tidptr-with-CLONE_PIDFD.patch|4.14: parent_tidptr fix|" \
        "kernel-4.14-series/0003-net-introduce-SO_BINDTOIFINDEX-sockopt.patch|4.14: SO_BINDTOIFINDEX|SO_BINDTOIFINDEX" \
        "kernel-4.14-series/0004-statx-add-mount-ID.patch|4.14: statx mount ID|STATX_MNT_ID" \
        "kernel-4.14-series/0005-statx-add-mount_root.patch|4.14: statx mount root|STATX_ATTR_MOUNT_ROOT" \
        "kernel-4.14-series/0006-utimensat-AT_EMPTY_PATH-support.patch|4.14: utimensat AT_EMPTY_PATH|utimensat_AT_EMPTY_PATH"

    ds_backport_faccessat2 \
        "kernel-4.14-series/0007-vfs-add-faccessat2-syscall.patch" "4.14: faccessat2"

    ds_backport_list \
        "kernel-4.14-series/0008-open-add-close_range.patch|4.14: close_range|close_range" \
        "kernel-4.14-series/0009-arch-wire-up-close_range.patch|4.14: close_range wiring|close_range" \
        "kernel-4.14-series/0010-rtnetlink-accept-nexthop-message-types-and-multicast.patch|4.14: nexthop rtnetlink|nexthop_RTNLGRP"

    ds_cgroup_frozen_fix || ds_log "4.14: cgroup.events has no frozen key; login session stops may hang."
}

ds_apply_backports() {
    if [ "$DROIDSPACES_BACKPORTS" != "true" ]; then
        ds_log "systemd backports disabled by DROIDSPACES_BACKPORTS."
        return 0
    fi

    mkdir -p "$DS_BACKPORT_CACHE"
    ds_log "fetching systemd backports from $DS_BACKPORTS_RAW..."
    ds_backports_414
}

# --- main -----------------------------------------------------------------

cd "${KERNEL_DIR:-.}" || ds_die "could not enter the kernel root"

if [ -z "$MAIN_DEFCONFIG" ] || [ ! -f "$MAIN_DEFCONFIG" ]; then
    ds_die "main defconfig not found (MAIN_DEFCONFIG='$MAIN_DEFCONFIG')"
fi

ds_log "kernel ${KERNEL_VERSION:-4.14} (davinci, non-GKI)"

ds_apply_nongki_patches
ds_apply_nongki_configs
ds_apply_backports

# The statx backport and the KernelSU hook both include fs/mount.h; keep one.
ds_dedupe_include fs/stat.c mount.h

ds_log "patches: $DS_PATCH_APPLIED applied, $DS_PATCH_SKIPPED skipped, $DS_PATCH_FAILED not applied."
if [ "$DS_PATCH_FAILED" -gt 0 ]; then
    ds_warn "some optional patches did not apply; see the lines above."
fi

ds_cleanup
