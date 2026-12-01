#!/usr/bin/env bash
# The data release: every TriG file under datasets/current/ (committed and gitignored bulk
# alike), zstd-compressed, plus manifest.tsv (see make/data-lib.sh), published as a GitHub release
# tagged data-YYYYMMDD-HHMMSS and marked latest. It is how the unattended refresh carries the bulk
# files from run to run (they are not in git) and what a deployment loads.
#
#   data-release.sh fetch <dir>     download the latest data release into <dir> and unpack its
#                                   GITIGNORED files into datasets/current/ (committed files come
#                                   from git); <dir> keeps the .zst assets for rollback
#   data-release.sh publish <dir>   publish datasets/current/ as a new release; reuses
#                                   <dir>/manifest.next.tsv rows (refresh.sh keeps them current),
#                                   computes the missing ones; keeps the newest $KEEP releases
#
# The first publish (the seed) runs from a workstation that has every bulk file built:
#     BASE=https://linkeddata.lt/ JENA_HOME=… make/data-release.sh publish /tmp/ltlod-release
# Needs: gh (authenticated, or GH_TOKEN), zstd, Jena riot.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
: "${BASE:?BASE not set}" "${JENA_HOME:?JENA_HOME not set}"
# shellcheck source=data-lib.sh
. make/data-lib.sh
KEEP="${KEEP:-7}"

latest_tag() {
    gh release list --limit 50 --json tagName,isLatest \
        --jq '[.[] | select(.tagName | startswith("data-"))] | (map(select(.isLatest)) + .)[0].tagName // empty'
}

cmd="${1:-}"; dir="${2:-}"
[ -n "$cmd" ] && [ -n "$dir" ] || { echo "usage: $0 fetch|publish <dir>" >&2; exit 1; }
mkdir -p "$dir"

case "$cmd" in
fetch)
    tag="$(latest_tag)"
    if [ -z "$tag" ]; then
        echo "No data release yet - starting from git only"; exit 0
    fi
    echo "Fetching data release $tag"
    gh release download "$tag" --dir "$dir" --clobber
    echo "$tag" > "$dir/TAG"
    while IFS=$'\t' read -r path _ _ _ asset; do
        git ls-files --error-unmatch -- "$path" >/dev/null 2>&1 && continue   # committed: git wins
        mkdir -p "$(dirname "$path")"
        zstd -dqf "$dir/$asset" -o "$path"
    done < "$dir/manifest.tsv"
    ;;
publish)
    next="$dir/manifest.next.tsv"
    [ -f "$next" ] || { [ -f "$dir/manifest.tsv" ] && cp "$dir/manifest.tsv" "$next"; } || touch "$next"
    pack="$dir/pack"; rm -rf "$pack"; mkdir -p "$pack"
    files=$(find "$DATA_DIR" -name '*.trig' -type f | LC_ALL=C sort)
    # rows for files that no longer exist go; rows missing for existing files are computed
    for p in $(cut -f1 "$next"); do [ -f "$p" ] || manifest_drop "$next" "$p"; done
    for f in $files; do
        if [ -z "$(manifest_get "$next" "$f" 4)" ]; then
            echo "stats: $f"
            IFS=$'\t' read -r g q c < <(file_stats "$f")
            manifest_put "$next" "$f" "$g" "$q" "$c"
        fi
        zstd -q -10 -T0 -f "$f" -o "$pack/$(asset_name "$f")"
    done
    cp "$next" "$pack/manifest.tsv"
    tag="data-$(date -u +%Y%m%d-%H%M%S)"
    sha="$(git rev-parse HEAD)"
    {
        echo "LTLOD datasets as of $(date -u +%F), built from $sha."
        echo
        echo "Every TriG file under datasets/current/, zstd-compressed (\`a--b.trig.zst\` = \`datasets/current/a/b.trig\`),"
        echo "base-relative like the committed files. manifest.tsv: path, graphs, quads, canonical hash, asset."
        echo
        echo '| file | graphs | quads |'
        echo '|---|---:|---:|'
        awk -F'\t' '{ printf "| %s | %d | %d |\n", $1, $2, $3 }' "$next"
    } > "$dir/notes.md"
    gh release create "$tag" --title "Data $(date -u +%F)" --notes-file "$dir/notes.md" \
        --target "$sha" --latest "$pack"/*
    echo "Published $tag ($(du -sh "$pack" | cut -f1))"
    # prune: keep the newest $KEEP data releases (and delete their tags)
    gh release list --limit 100 --json tagName,createdAt \
        --jq '[.[] | select(.tagName | startswith("data-"))] | sort_by(.createdAt) | reverse | .['"$KEEP"':][] | .tagName' \
        | while read -r old; do gh release delete "$old" --yes --cleanup-tag; done
    ;;
*)
    echo "usage: $0 fetch|publish <dir>" >&2; exit 1 ;;
esac
