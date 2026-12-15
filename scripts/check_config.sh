#!/bin/bash
# check_config.sh: after olddefconfig, compare every option the build scripts
# asked for (lines they added to the defconfig and fragments, plus
# scripts/config-expect.txt) with the final out/.config.
#   Any option that did not stick fails the build (CONFIG_CHECK_STRICT=1,
#   the default), unless config-expect.txt has an IGNORE line for it (all
#   ROMs, or the ROMs listed). CONFIG_CHECK_STRICT=0 turns failures into
#   warnings, except REQUIRED options, which always fail.
#   Options no Kconfig of the tree defines are notes only.
# Usage: scripts/check_config.sh <defconfig> <out/.config>   (from the kernel root)

set -u
DEFCONFIG="$1"
DOTCONFIG="$2"
EXPECT="${NEBULA_SCRIPTS:-scripts}/config-expect.txt"
REPORT="${NEBULA_LOG_DIR:-out}/config-check.txt"

[ -f "$DOTCONFIG" ] || { echo "-- Fatal: $DOTCONFIG not found"; exit 1; }

# What the scripts asked for: lines added to the defconfig since the clone.
requests=$(mktemp)
if git rev-parse --verify -q HEAD > /dev/null && git cat-file -e "HEAD:$DEFCONFIG" 2> /dev/null; then
    diff <(git show "HEAD:$DEFCONFIG") "$DEFCONFIG" | sed -n 's/^> //p' > "$requests"
else
    cp "$DEFCONFIG" "$requests"
fi
# Extra expectations and the REQUIRED/IGNORE lists.
required=" "
ignored=" "
STRICT="${CONFIG_CHECK_STRICT:-1}"
ROM="${ROM_IMPORT:-}"
if [ -f "$EXPECT" ]; then
    while read -r kind line; do
        case "$kind" in
            REQUIRED) echo "$line" >> "$requests"; required+="${line%%=*} " ;;
            WANTED)   echo "$line" >> "$requests" ;;
            IGNORE)   # IGNORE CONFIG_X [rom,rom]  # reason
                      set -- $line
                      if [ -z "${2:-}" ] || [ "${2#\#}" != "$2" ] || [[ ",$2," == *",$ROM,"* ]]; then
                          ignored+="$1 "
                      fi ;;
        esac
    done < <(grep -vE '^[[:space:]]*(#|$)' "$EXPECT")
fi

# The last request for an option wins, like Kconfig.
declare -A want
while IFS= read -r l; do
    if [[ "$l" =~ ^(CONFIG_[A-Za-z0-9_]+)=(.*)$ ]]; then
        want[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"
    elif [[ "$l" =~ ^#\ (CONFIG_[A-Za-z0-9_]+)\ is\ not\ set ]]; then
        want[${BASH_REMATCH[1]}]="n"
    fi
done < "$requests"
rm -f "$requests"

fail=0
bad=0
: > "$REPORT"
for opt in $(printf '%s\n' "${!want[@]}" | sort); do
    w="${want[$opt]}"
    [[ "$ignored" == *" $opt "* ]] && continue
    got=$(grep -m1 -E "^${opt}=" "$DOTCONFIG" | cut -d= -f2-)
    [ -z "$got" ] && got="n"
    [ "$w" = "n" ] && [ "$got" = "n" ] && continue
    [ "$w" = "$got" ] && continue
    msg="$opt: wanted $w, got $got"
    # An option no Kconfig defines is a request for another kernel version.
    if ! grep -rqsE --include='Kconfig*' --exclude-dir=out --exclude-dir=clang --exclude-dir=.git "^[[:space:]]*(menu)?config[[:space:]]+${opt#CONFIG_}[[:space:]]*$" . ; then
        echo "$msg (no such symbol in this tree)" >> "$REPORT"
        echo "-- Config note: $opt does not exist in this tree"
        continue
    fi
    echo "$msg" >> "$REPORT"
    bad=$((bad + 1))
    if [[ "$required" == *" $opt "* ]] || [ "$STRICT" = "1" ]; then
        echo "-- Config option did not stick: $msg"
        [ -n "${GITHUB_ACTIONS:-}" ] && echo "::error::config $msg"
        fail=1
    else
        if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::config $msg"; else echo "-- Config warning: $msg"; fi
    fi
done
echo "-- Config check: ${#want[@]} options checked, $bad differ (report: $REPORT)"
exit "$fail"
