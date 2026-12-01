#!/usr/bin/env bash
# Unattended data refresh, as run by .github/workflows/refresh-data.yml: rebuild each target and
# guard it. datasets/current/ is not in git - it starts as the previous data release (unpacked by
# `make/data-release.sh fetch`), and that release is also what a failed target is rolled back to,
# so it keeps its previous data and the targets after it build on that.
#
# Usage: refresh.sh <release dir> <target>...
#        target = <domain> or <domain>:<make goal>, e.g. seimas:bills
#        <release dir> = where `make/data-release.sh fetch` put the previous release (empty on the
#        very first run); manifest.next.tsv is written there for the publish step
# Env:   BASE, JENA_HOME (5.6.0), DRIFT_PCT (default 10), DRIFT_MIN (default 10),
#        RETRY_PAUSE (seconds, default 300; 0 = no second attempt)
#
# Guards, per target:
#   1. the domain's own make (fetch -> normalize -> graphify -> validate + SHACL) succeeds;
#   2. drift: no output file disappears, and none loses more than DRIFT_PCT % AND at least
#      DRIFT_MIN of its graphs against the previous release's manifest - so a truncated or
#      half-failed source fetch never replaces good data, while a five-concept taxonomy losing
#      one concept is not mistaken for one.
# Failed targets get a second attempt after RETRY_PAUSE, at the end of the run (in their
# original order): most failures are a source's short outage.
# A file whose only change is the per-run dct:created stamp (or arq's quad order) is put back as
# the previous release had it, so a run without real changes publishes nothing.
# Exit: 0 all passed, 2 some targets failed (the passing ones are kept), 1 usage.
# Writes changed=<n files with real changes> to $GITHUB_OUTPUT when set.
set -uo pipefail

: "${BASE:?BASE not set}" "${JENA_HOME:?JENA_HOME not set}"
RELEASE_DIR="${1:?usage: refresh.sh <release dir> <target>...}"; shift
DRIFT_PCT="${DRIFT_PCT:-10}"
DRIFT_MIN="${DRIFT_MIN:-10}"
RETRY_PAUSE="${RETRY_PAUSE:-300}"
ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
# shellcheck source=../../make/data-lib.sh
. make/data-lib.sh
PREV="$RELEASE_DIR/manifest.tsv"
NEXT="$RELEASE_DIR/manifest.next.tsv"
mkdir -p "$RELEASE_DIR" "$DATA_DIR"
if [ -f "$PREV" ]; then cp "$PREV" "$NEXT"; else : > "$NEXT"; fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
failed=(); real_changes=0

# TriG files the target wrote (newer than the marker) or removed (listed in the manifest)
touched_files() {
    {
        find "$DATA_DIR" -name '*.trig' -type f -newer "$TMP/marker"
        [ -f "$PREV" ] && cut -f1 "$PREV" | while read -r p; do [ -f "$p" ] || echo "$p"; done
    } | LC_ALL=C sort -u
}

# Put one file back as the previous release had it (or remove it if it is new).
restore() {
    local f="$1" asset
    asset="$(manifest_get "$PREV" "$f" 5)"
    if [ -n "$asset" ] && [ -f "$RELEASE_DIR/$asset" ]; then
        mkdir -p "$(dirname "$f")"
        zstd -dqf "$RELEASE_DIR/$asset" -o "$f"
    else
        rm -f "$f"
    fi
}

# Check every touched file of the target; on success decide per file whether it really changed.
# Results go to $TMP/decisions: "<path> <keep|revert> <graphs> <quads> <canon>".
check_target() {
    local rc=0 f old_g old_c g q c
    : > "$TMP/decisions"
    for f in $(touched_files); do
        if [ ! -f "$f" ]; then
            echo "  DRIFT: $f was removed"; rc=1; continue
        fi
        IFS=$'\t' read -r g q c < <(file_stats "$f") || { echo "  ERROR: cannot read $f"; rc=1; continue; }
        old_g="$(manifest_get "$PREV" "$f" 2)"; old_c="$(manifest_get "$PREV" "$f" 4)"
        if [ -n "$old_g" ] && [ $((g * 100)) -lt $((old_g * (100 - DRIFT_PCT))) ] \
           && [ $((old_g - g)) -ge "$DRIFT_MIN" ]; then
            echo "  DRIFT: $f $old_g -> $g graphs (more than ${DRIFT_PCT}% and ${DRIFT_MIN}+ lost)"; rc=1; continue
        fi
        if [ "$c" = "$old_c" ]; then
            echo "  $f: $g graphs, unchanged"
            echo "$f revert $g $q $c" >> "$TMP/decisions"
        else
            echo "  $f: ${old_g:-new} -> $g graphs, changed"
            echo "$f keep $g $q $c" >> "$TMP/decisions"
        fi
    done
    return $rc
}

apply_decisions() {
    local f action g q c
    while read -r f action g q c; do
        if [ "$action" = revert ]; then
            restore "$f"
        else
            manifest_put "$NEXT" "$f" "$g" "$q" "$c"
            real_changes=$((real_changes + 1))
        fi
    done < "$TMP/decisions"
}

{ echo "## Data refresh ($(date -u +%F))"; echo
  echo "Previous release: $(cat "$RELEASE_DIR/TAG" 2>/dev/null || echo none)"; echo
  echo "| target | result | files changed | minutes |"; echo "|---|---|---:|---:|"; } >> "$SUMMARY"

run_target() { # <target> <label> -> 0 when it passed (kept), 1 when rolled back
    local target="$1" label="$2" domain goal start before rc=0
    domain="${target%%:*}"
    goal="all"; [ "$target" != "$domain" ] && goal="${target#*:}"
    echo "::group::$label"
    start=$(date +%s); before=$real_changes
    touch "$TMP/marker"; sleep 1
    if make -C "etl/$domain" "$goal" BASE="$BASE" && check_target; then
        apply_decisions
        result="ok"
    else
        for f in $(touched_files); do restore "$f"; done
        result="FAILED, previous data kept"
        rc=1
    fi
    echo "::endgroup::"
    echo "| $label | $result | $((real_changes - before)) | $(( ($(date +%s) - start + 59) / 60 )) |" >> "$SUMMARY"
    return $rc
}

for target in "$@"; do
    run_target "$target" "$target" || failed+=("$target")
done

if [ "${#failed[@]}" -gt 0 ] && [ "$RETRY_PAUSE" -gt 0 ]; then
    echo "Retrying ${failed[*]} in ${RETRY_PAUSE}s"
    sleep "$RETRY_PAUSE"
    retry=("${failed[@]}"); failed=()
    for target in "${retry[@]}"; do
        run_target "$target" "$target (2nd attempt)" || failed+=("$target")
    done
fi
for target in ${failed[@]+"${failed[@]}"}; do
    echo "::error title=refresh $target::$target failed - its previous data is kept"
done

{ echo; echo "Files with real changes: $real_changes"
  [ "${#failed[@]}" -gt 0 ] && echo "Failed: ${failed[*]}"; } >> "$SUMMARY"
[ -n "${GITHUB_OUTPUT:-}" ] && echo "changed=$real_changes" >> "$GITHUB_OUTPUT"

[ "${#failed[@]}" -eq 0 ] || exit 2
