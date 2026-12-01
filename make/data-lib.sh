# Shared helpers for the data release (make/data-release.sh) and the unattended refresh
# (.github/scripts/refresh.sh). Source it; needs BASE and JENA_HOME (riot).
#
# The manifest (manifest.tsv, one row per TriG file under datasets/current/) is what lets a run
# tell a real change from a rebuild: every rebuild restamps each document's dct:created (and arq
# reorders quads), so files are compared by `canon` - the SHA-256 of their sorted N-Quads without
# the dct:created stamps - never by their bytes.
#   path<TAB>graphs<TAB>quads<TAB>canon<TAB>asset

DATA_DIR="${DATA_DIR:-datasets/current}"

# datasets/current/a/b.trig -> a--b.trig.zst (release asset names cannot hold a slash)
asset_name() {
    local rel="${1#"$DATA_DIR"/}"
    printf '%s.zst\n' "${rel//\//--}"
}

# <trig file> -> "graphs<TAB>quads<TAB>canon". Streams: the 1 GB register file is never held in
# memory, only sorted on disk. The graph count reads the N-Quads graph term (the token before the
# final "."); ETL output has no default-graph triples, validate.sh enforces that.
file_stats() {
    local f="$1" counts
    counts="$(mktemp)"
    local canon
    canon=$("$JENA_HOME/bin/riot" --base="$BASE" --output=nquads "$f" \
        | awk -v out="$counts" 'index($0, "<http://purl.org/dc/terms/created>") == 0 {
              g[$(NF-1)] = 1; n++; print
          } END { printf "%d\t%d\n", length(g), n > out }' \
        | LC_ALL=C sort | shasum -a 256 | cut -c1-64) || { rm -f "$counts"; return 1; }
    printf '%s\t%s\n' "$(cat "$counts")" "$canon"
    rm -f "$counts"
}

# <manifest> <path> <column 2..5> -> that field, empty when the path is not listed
manifest_get() {
    [ -f "$1" ] || return 0
    awk -F'\t' -v p="$2" -v c="$3" '$1 == p { print $c; exit }' "$1"
}

# <manifest> <path> <graphs> <quads> <canon> -> the manifest with that row replaced
manifest_put() {
    local m="$1" p="$2"
    touch "$m"
    awk -F'\t' -v p="$p" '$1 != p' "$m" > "$m.tmp"
    printf '%s\t%s\t%s\t%s\t%s\n' "$p" "$3" "$4" "$5" "$(asset_name "$p")" >> "$m.tmp"
    LC_ALL=C sort -o "$m" "$m.tmp" && rm -f "$m.tmp"
}

manifest_drop() {
    [ -f "$1" ] || return 0
    awk -F'\t' -v p="$2" '$1 != p' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}
