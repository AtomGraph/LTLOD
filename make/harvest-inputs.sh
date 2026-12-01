#!/usr/bin/env bash
# The browser-harvested source files, which are gitignored, kept where the unattended refresh can
# read them: one asset per source on the fixed GitHub release `harvest-inputs` (never "latest").
# The harvest skills upload after each harvest; the refresh workflow fetches before it rebuilds the
# domains that read them. Re-uploading a source replaces its asset.
#
# ENCRYPTED (AES-256, PBKDF2): the raw harvests hold more than the pipelines publish - officials'
# e-mail addresses (SKAIDRIS), individual natural-person donors that the elections domain only
# publishes as totals (VRK) - and the release is public. The key is HARVEST_KEY (env), else the file
# HARVEST_KEY_FILE (default ../LTLOD-prod/harvest-key, outside the repo); the workflow gets it from
# the repo secret of the same name. Without a key, fetch skips and upload refuses.
#
#   harvest-inputs.sh upload <vtek|vrk|sodra>   pack the source's files and replace its asset
#   harvest-inputs.sh fetch                     unpack every uploaded source into its etl/*/data/
# Needs: gh (authenticated, or GH_TOKEN), zstd, tar.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
TAG=harvest-inputs
HARVEST_KEY_FILE="${HARVEST_KEY_FILE:-../LTLOD-prod/harvest-key}"
if [ -z "${HARVEST_KEY:-}" ] && [ -f "$HARVEST_KEY_FILE" ]; then HARVEST_KEY="$(cat "$HARVEST_KEY_FILE")"; fi
export HARVEST_KEY="${HARVEST_KEY:-}"
CIPHER=(-aes-256-cbc -pbkdf2 -iter 200000 -pass env:HARVEST_KEY)

files_of() {
    case "$1" in
        vtek)  ls etl/vtek/data/*.json ;;
        vrk)   ls etl/elections/data/vrk-*.csv ;;
        sodra) ls etl/sodra/data/monthly-*.csv.zip ;;
        *) echo "unknown source: $1 (vtek|vrk|sodra)" >&2; return 1 ;;
    esac
}

case "${1:-}" in
upload)
    src="${2:?usage: $0 upload <vtek|vrk|sodra>}"
    [ -n "$HARVEST_KEY" ] || { echo "ERROR: no HARVEST_KEY (env or $HARVEST_KEY_FILE) - refusing to upload unencrypted" >&2; exit 1; }
    list=$(files_of "$src" 2>/dev/null) || { echo "ERROR: no $src files to upload - harvest first" >&2; exit 1; }
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    # shellcheck disable=SC2086
    tar -cf - $list | zstd -q -19 -T0 | openssl enc -salt "${CIPHER[@]}" -out "$tmp/$src.tar.zst.enc"
    gh release view "$TAG" >/dev/null 2>&1 || \
        gh release create "$TAG" --title "Harvest inputs" --latest=false \
            --notes "Encrypted browser-harvested source files (VTEK, VRK, Sodra) for the unattended refresh - see make/harvest-inputs.sh. One asset per source, replaced on each harvest. Not usable without the key: the published data is in the data-* releases."
    gh release upload "$TAG" "$tmp/$src.tar.zst.enc" --clobber
    echo "Uploaded $src: $(echo "$list" | wc -l | tr -d ' ') files"
    ;;
fetch)
    if [ -z "$HARVEST_KEY" ]; then
        echo "No HARVEST_KEY - harvest inputs not fetched"; exit 0
    fi
    if ! gh release view "$TAG" >/dev/null 2>&1; then
        echo "No harvest inputs uploaded yet"; exit 0
    fi
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    gh release download "$TAG" --dir "$tmp" --pattern '*.tar.zst.enc'
    for a in "$tmp"/*.tar.zst.enc; do
        [ -f "$a" ] || continue
        openssl enc -d "${CIPHER[@]}" -in "$a" | zstd -dq | tar -xf -
        echo "Unpacked $(basename "$a" .tar.zst.enc)"
    done
    ;;
*)
    echo "usage: $0 upload <vtek|vrk|sodra> | fetch" >&2; exit 1 ;;
esac
