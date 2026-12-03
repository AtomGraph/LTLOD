#!/usr/bin/env bash
# Validate a TriG output file: syntax + LDH named-graph invariants
# (every graph must carry dct:title and foaf:primaryTopic on the graph/document
# URI — ETL outputs are dh:Item documents only; containers come from app/).
# Committed TriG carries base-RELATIVE IRIs with no @base; the base is supplied
# here so validation resolves them to real absolute URIs (not file://). arq's
# --base is the *query* base, not the data-parse base, so pre-resolve once to
# N-Quads and run every check (and SHACL) against that.
# Usage: validate.sh <file.trig> <base-uri> [expected-graph-count]
set -euo pipefail

f="$1"
base="$2"
expected="${3:-}"
jena="${JENA_HOME:?JENA_HOME not set}/bin"

"$jena/riot" --validate --base="$base" "$f"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
nq="$tmp/data.nq"
"$jena/riot" --base="$base" --syntax=trig --output=nquads "$f" > "$nq"

# Every check below is one streaming pass over the N-Quads (awk keeps only per-graph flags), never
# an in-memory model: the bulk files (public spending, taxes, the full register) run to millions of
# quads, and arq's in-memory dataset needs several GB of heap for them. N-Quads puts each statement
# on one line with the graph term second to last, and validate.sh's input never has default-graph
# triples (the ETL writes named graphs only), so $(NF-1) is the graph. Literals are never the
# subject, and the objects tested here (rdf:type, sioc:has_container) are IRIs, so $3 is whole.
stats="$tmp/stats"
awk -v out="$stats" '
    BEGIN {
        TITLE = "<http://purl.org/dc/terms/title>"
        TOPIC = "<http://xmlns.com/foaf/0.1/primaryTopic>"
        TYPE  = "<http://www.w3.org/1999/02/22-rdf-syntax-ns#type>"
        ITEM  = "<https://w3id.org/atomgraph/linkeddatahub/document-hierarchy#Item>"
        HAS_C = "<http://rdfs.org/sioc/ns#has_container>"
    }
    {
        g = $(NF - 1); graphs[g] = 1
        if ($1 ~ /^_:/ || $3 ~ /^_:/) bnodes++
        if ($1 == g) {
            if ($2 == TITLE) titled[g] = 1
            else if ($2 == TOPIC) topic[g] = 1
            else if ($2 == TYPE && $3 == ITEM) item[g] = 1
            else if ($2 == HAS_C) { contained[g] = 1; containers[substr($3, 2, length($3) - 2)] = 1 }
        }
    }
    END {
        n = 0; bad = 0; orphans = 0
        for (g in graphs) { n++; if (!(g in titled) || !(g in topic)) bad++ }
        for (g in item) if (!(g in contained)) orphans++
        printf "graphs %d\nbad %d\norphans %d\nbnodes %d\n", n, bad, orphans, bnodes + 0 > out
        for (c in containers) print "container " c > out
    }' "$nq"
stat_of() { awk -v k="$1" '$1 == k { print $2 }' "$stats"; }
graphs=$(stat_of graphs)
bad=$(stat_of bad)

if [ "$bad" != "0" ]; then
    echo "ERROR: $f has $bad graph(s) missing dct:title/foaf:primaryTopic" >&2
    exit 1
fi

# Every dh:Item document names its container, and that container is one app/ installs
# (app/{path}.ttl -> {base}{path}/). LDH grants public read through the container chain
# (acl:default), so a document without it - or under a container nothing installs -
# is an orphan that answers 403 once bulk-loaded.
orphans=$(stat_of orphans)

if [ "$orphans" != "0" ]; then
    echo "ERROR: $f has $orphans dh:Item graph(s) without sioc:has_container — bind ?container in the mapping" >&2
    exit 1
fi

app="$(dirname "$0")/../../app"
while IFS= read -r c; do
    path="${c#"$base"}"
    if [ "$path" = "$c" ] || [ ! -f "$app/${path%/}.ttl" ]; then
        echo "ERROR: $f has documents in container <$c>, which app/ does not install (no app/${path%/}.ttl)" >&2
        exit 1
    fi
done < <(awk '$1 == "container" { print $2 }' "$stats")

# No blank nodes in ETL output, ever: every resource is a minted IRI (a document, its
# #this, or a #fragment), so any pipeline or LDH page can link to and update it.
# Intermediate CSV2RDF row bnodes never survive graphify.
bnodes=$(stat_of bnodes)

if [ "$bnodes" != "0" ]; then
    echo "ERROR: $f has $bnodes triple(s) with a blank node — mint a #fragment IRI instead" >&2
    exit 1
fi

if [ -n "$expected" ] && [ "$graphs" != "$expected" ]; then
    echo "ERROR: $f has $graphs graphs, expected $expected" >&2
    exit 1
fi

# SHACL shapes: resolved by output directory name (datasets/current/<domain>/).
# Hand shacl the already-absolute N-Quads so it needs no base.
shapes="$(dirname "$0")/../shapes/$(basename "$(dirname "$f")").ttl"
if [ -f "$shapes" ]; then
    "$(dirname "$0")/shacl.sh" "$shapes" "$nq"
fi

echo "valid: $f ($graphs graphs)" >&2
