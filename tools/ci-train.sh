#!/usr/bin/env bash
# ci-train.sh: push an integration branch to the fork as ci/<name>, dispatch the
# Testing Kernel Build (test.yml) on it and report the result with gh.
# Reads only job states and check annotations (::warning::/::error:: lines from
# the build scripts: patch fuzz, config drops); no artifacts are downloaded.
#
#   tools/ci-train.sh [options] <local-branch> [<name>]
#     -r ROMS      comma list (default lineageos,pixelos,derpfest,crdroid)
#     -b VARIANT   bore_variant input: hybrid (default) or 510
#     -s           selinux_develop=true (only if the workflow has the input)
#     -l           on failure also fetch the failed steps' logs (last 200 lines
#                  per job; costs a few MB of download)
#     -n           dry run: print the commands, run nothing
#     -w           do not wait: dispatch and print the run URL
# Needs: git with push access to origin, gh logged in (repo + workflow scopes).
set -euo pipefail

ROMS="lineageos,pixelos,derpfest,crdroid"
VARIANT="hybrid"
SELINUX=""
LOGS=0
DRY=0
WAIT=1
while getopts "r:b:slnw" o; do
    case "$o" in
        r) ROMS="$OPTARG" ;;
        b) VARIANT="$OPTARG" ;;
        s) SELINUX=1 ;;
        l) LOGS=1 ;;
        n) DRY=1 ;;
        w) WAIT=0 ;;
        *) sed -n '2,17p' "$0"; exit 1 ;;
    esac
done
shift $((OPTIND - 1))
[ $# -ge 1 ] || { sed -n '2,17p' "$0"; exit 1; }
SRC="$1"
NAME="${2:-${SRC##*/}}"
REF="ci/$NAME"
WF="test.yml"

GH="${GH:-gh}"
command -v "$GH" > /dev/null 2>&1 || GH="/c/Program Files/GitHub CLI/gh.exe"
[ -x "$GH" ] || command -v "$GH" > /dev/null 2>&1 || { echo "gh not found (set GH=...)"; exit 1; }

run() {
    if [ "$DRY" = 1 ]; then printf '+'; printf ' %q' "$@"; echo; else "$@"; fi
}

SHA=$(git rev-parse --verify "$SRC^{commit}")
echo "- $SRC = $SHA -> origin/$REF"
run git push --force-with-lease origin "$SHA:refs/heads/$REF"

args=(-f "bore_variant=$VARIANT")
for r in lineageos pixelos derpfest crdroid; do
    if [[ ",$ROMS," == *",$r,"* ]]; then args+=(-f "build_$r=true"); else args+=(-f "build_$r=false"); fi
done
[ -n "$SELINUX" ] && args+=(-f "selinux_develop=true")
echo "- dispatch $WF on $REF: ${args[*]}"
run "$GH" workflow run "$WF" --ref "$REF" "${args[@]}"
[ "$DRY" = 1 ] && exit 0

# Find the run for this commit (dispatch returns no id).
ID=""
for _ in $(seq 1 30); do
    ID=$("$GH" run list --workflow "$WF" --branch "$REF" --event workflow_dispatch --limit 5 \
            --json databaseId,headSha --jq ".[] | select(.headSha == \"$SHA\") | .databaseId" | head -n1)
    [ -n "$ID" ] && break
    sleep 5
done
[ -n "$ID" ] || { echo "run for $SHA not found; see: $GH run list --workflow $WF --branch $REF"; exit 1; }
URL=$("$GH" run view "$ID" --json url --jq .url)
echo "- run $ID: $URL"
[ "$WAIT" = 1 ] || exit 0

rc=0
"$GH" run watch "$ID" --interval 60 --exit-status > /dev/null || rc=$?

echo "- jobs:"
"$GH" run view "$ID" --json jobs --jq '.jobs[] | "  \(.conclusion // .status)\t\(.name)"'

# Annotations of each job: our ::warning::/::error:: lines (fuzz, config).
REPO=$("$GH" repo view --json nameWithOwner --jq .nameWithOwner)
for job in $("$GH" run view "$ID" --json jobs --jq '.jobs[].databaseId'); do
    name=$("$GH" api "repos/$REPO/actions/jobs/$job" --jq .name)
    notes=$("$GH" api "repos/$REPO/check-runs/$job/annotations" \
              --jq '.[] | "    \(.annotation_level): \(.message)"' 2>/dev/null || true)
    [ -n "$notes" ] && printf '  %s\n%s\n' "$name" "$notes"
done

if [ "$rc" != 0 ] && [ "$LOGS" = 1 ]; then
    echo "- failed steps (last 200 lines per job):"
    "$GH" run view "$ID" --log-failed | awk -F'\t' '{ k = $1; n[k]++; l[k, n[k]] = $0 }
        END { for (k in n) { s = (n[k] > 200) ? n[k] - 199 : 1; for (i = s; i <= n[k]; i++) print l[k, i] } }'
fi
echo "- result: $([ "$rc" = 0 ] && echo success || echo "failure (rc $rc)") $URL"
exit "$rc"
