#!/usr/bin/env bash
# Unattended data refresh, as run by .github/workflows/refresh-data.yml: rebuild each target and
# guard it. A target that passes has its committed files staged and its bulk (gitignored) files
# kept; a target that fails is rolled back - committed files from git, bulk files from the
# previous data release - so it keeps its previous data, and the targets after it build on that.
#
# Usage: refresh.sh <release dir> <target>...
#        target = <domain> or <domain>:<make goal>, e.g. seimas:bills
#        <release dir> = where `make/data-release.sh fetch` put the previous release (may be
#        empty on the first run); manifest.next.tsv is written there for the publish step
# Env:   BASE, JENA_HOME (5.6.0), DRIFT_PCT (default 10)
#
# Guards, per target:
#   1. the domain's own make (fetch -> normalize -> graphify -> validate + SHACL) succeeds;
#   2. drift: no output file disappears, and none loses more than DRIFT_PCT % of its graphs -
#      against HEAD for committed files, the previous release's manifest for bulk files - so a
#      truncated or half-failed source fetch never replaces good data.
# A file whose only change is the per-run dct:created stamp (or arq's quad order) is put back as
# it was, so a run without real changes commits and publishes nothing.
# Exit: 0 all passed, 2 some targets failed (the passing ones are staged/kept), 1 usage.
# Writes CHANGED=<n files with real changes> to $GITHUB_OUTPUT when set.
set -uo pipefail

: "${BASE:?BASE not set}" "${JENA_HOME:?JENA_HOME not set}"
RELEASE_DIR="${1:?usage: refresh.sh <release dir> <target>...}"; shift
DRIFT_PCT="${DRIFT_PCT:-10}"
ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
# shellcheck source=../../make/data-lib.sh
. make/data-lib.sh
PREV="$RELEASE_DIR/manifest.tsv"
NEXT="$RELEASE_DIR/manifest.next.tsv"
mkdir -p "$RELEASE_DIR"
if [ -f "$PREV" ]; then cp "$PREV" "$NEXT"; else : > "$NEXT"; fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
failed=(); real_changes=0

# in HEAD = restored from git on rollback/revert; otherwise from the previous release
tracked() { git cat-file -e "HEAD:$1" 2>/dev/null; }

# TriG files the target wrote (newer than the marker) or removed (committed, or in the manifest)
touched_files() {
    {
        find "$DATA_DIR" -name '*.trig' -type f -newer "$TMP/marker"
        git ls-files --deleted -- "$DATA_DIR"
        [ -f "$PREV" ] && cut -f1 "$PREV" | while read -r p; do [ -f "$p" ] || echo "$p"; done
    } | LC_ALL=C sort -u
}

# Put one bulk file back as the previous release had it (or remove it if it is new).
restore_bulk() {
    local f="$1" asset
    asset="$(manifest_get "$PREV" "$f" 5)"
    if [ -n "$asset" ] && [ -f "$RELEASE_DIR/$asset" ]; then
        zstd -dqf "$RELEASE_DIR/$asset" -o "$f"
    else
        rm -f "$f"
    fi
}

rollback() {
    git checkout -- "$DATA_DIR"
    git clean -fdq -- "$DATA_DIR"
    local f
    for f in $(touched_files); do tracked "$f" || restore_bulk "$f"; done
}

# Check every touched file of the target; on success decide per file whether it really changed.
# Results go to $TMP/decisions: "<path> <keep|revert> <graphs> <quads> <canon>".
check_target() {
    local rc=0 f old_g g q c old_c
    : > "$TMP/decisions"
    for f in $(touched_files); do
        if [ ! -f "$f" ]; then
            echo "  DRIFT: $f was removed"; rc=1; continue
        fi
        IFS=$'\t' read -r g q c < <(file_stats "$f") || { echo "  ERROR: cannot read $f"; rc=1; continue; }
        if tracked "$f"; then
            git show "HEAD:$f" > "$TMP/old.trig"
            IFS=$'\t' read -r old_g _ old_c < <(file_stats "$TMP/old.trig")
        else
            old_g="$(manifest_get "$PREV" "$f" 2)"; old_c="$(manifest_get "$PREV" "$f" 4)"
        fi
        if [ -n "$old_g" ] && [ $((g * 100)) -lt $((old_g * (100 - DRIFT_PCT))) ]; then
            echo "  DRIFT: $f $old_g -> $g graphs (more than ${DRIFT_PCT}% lost)"; rc=1; continue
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
            if tracked "$f"; then git checkout -- "$f"; else restore_bulk "$f"; fi
        else
            git check-ignore -q -- "$f" || git add -- "$f"     # committed (or newly committable)
            manifest_put "$NEXT" "$f" "$g" "$q" "$c"
            real_changes=$((real_changes + 1))
        fi
    done < "$TMP/decisions"
}

{ echo "## Data refresh ($(date -u +%F))"; echo
  echo "Previous release: $(cat "$RELEASE_DIR/TAG" 2>/dev/null || echo none)"; echo
  echo "| target | result | files changed | minutes |"; echo "|---|---|---:|---:|"; } >> "$SUMMARY"

for target in "$@"; do
    domain="${target%%:*}"
    goal="all"; [ "$target" != "$domain" ] && goal="${target#*:}"
    echo "::group::$target"
    start=$(date +%s); before=$real_changes
    touch "$TMP/marker"; sleep 1
    if make -C "etl/$domain" "$goal" BASE="$BASE" && check_target; then
        apply_decisions
        result="ok"
    else
        rollback
        result="FAILED, previous data kept"
        failed+=("$target")
        echo "::error title=refresh $target::$target failed - its previous data is kept"
    fi
    echo "::endgroup::"
    echo "| $target | $result | $((real_changes - before)) | $(( ($(date +%s) - start + 59) / 60 )) |" >> "$SUMMARY"
done

{ echo; echo "Files with real changes: $real_changes"
  [ "${#failed[@]}" -gt 0 ] && echo "Failed: ${failed[*]}"; } >> "$SUMMARY"
[ -n "${GITHUB_OUTPUT:-}" ] && echo "changed=$real_changes" >> "$GITHUB_OUTPUT"

[ "${#failed[@]}" -eq 0 ] || exit 2
