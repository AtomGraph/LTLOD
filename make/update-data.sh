#!/usr/bin/env bash
# Keep a deployment's data current, unattended: when GitHub has a newer data release (published by
# the refresh-data workflow), download it, build a NEW end-user TDB2 store from it beside the live
# one, and swap it in. Run on the server from a timer (make/install-update-timer.sh); it needs only
# docker compose, curl and flock - no make, no Jena, no GitHub credentials (the release is public).
#
# Order of work - the site keeps serving throughout, except for the swap (~1 min):
#   1. latest release tag (the redirect of /releases/latest); stop if it is the one loaded
#   2. download its assets + manifest.tsv, unpack the TriG into .release/staging/
#   3. export from the LIVE store every document written through LinkedDataHub - the graphs
#      carrying acl:owner (the root and containers from `make install`, anything made in the UI);
#      the ETL never emits acl:owner, so these are exactly the graphs the release does not have
#   4. load staging (resolved against this deployment's base) + that export into fuseki/end-user.next
#      and count its classes there, so the class-stats service has nothing to count at the swap
#   5. stop fuseki, end-user -> end-user.prev, end-user.next -> end-user, start fuseki, restart
#      the Varnish caches; then a health check - on failure the previous store is swapped back
# The previous store stays as fuseki/end-user.prev until the next update (a manual rollback is the
# same two renames). Edits made through LinkedDataHub DURING an update (between step 3 and 5) are
# lost - the window is the load time.
#
# Usage: make/update-data.sh [--force]     (--force reloads even when the tag is already loaded)
set -euo pipefail

cd "$(dirname "$0")/.."
REPO="${REPO:-AtomGraph/LTLOD}"
WORK=.release
STATE=fuseki/end-user.release          # the tag of the release loaded into fuseki/end-user
LOADER_MEM="${LOADER_MEM:-4g}"           # the loader container's memory (-Xmx = 3/4 of it)
force=false; [ "${1:-}" = "--force" ] && force=true

log() { echo "$(date -u '+%F %T') $*"; }
die() { log "ERROR: $*" >&2; exit 1; }

[ -f docker-compose.yml ] && [ -f .env ] || die "$(pwd) is not an LTLOD checkout with a .env"
exec 9> "$WORK.lock" && flock -n 9 || die "another update is running"
# a data refresh on this server (make/refresh-on-server.sh) holds the shared lock for hours: skip
# this hour rather than build a store beside it - the next hour after it publishes loads its release
exec 7> "${HEAVY_LOCK:-/run/lock/ltlod-heavy.lock}"
flock -n 7 || { log "a data refresh is running on this server - skipping this hour"; exit 0; }

# the base URI, derived as the Makefile and remote-load.sh do (port omitted when 443)
set -a; . ./.env; set +a
: "${PROTOCOL:?.env has no PROTOCOL}" "${HOST:?.env has no HOST}"
port=""; [ "${HTTPS_PORT:-443}" != 443 ] && port=":${HTTPS_PORT}"
base_uri="${PROTOCOL}://${HOST}${port}/"

fuseki_id="$(docker compose ps -q fuseki)"
[ -n "$fuseki_id" ] || die "fuseki is not running - start the stack first"
image="$(docker inspect -f '{{.Config.Image}}' "$fuseki_id")"

# 1. the latest release
tag="$(curl -fsSI "https://github.com/$REPO/releases/latest" \
    | awk 'tolower($1) == "location:" { n = split($2, p, "/"); print p[n] }' | tr -d '\r')"
case "$tag" in data-*) ;; *) die "cannot tell the latest data release (got '$tag')" ;; esac
loaded="$(cat "$STATE" 2>/dev/null || true)"
if [ "$tag" = "$loaded" ] && ! $force; then
    log "up to date: $tag"; exit 0
fi
log "updating ${loaded:-<none recorded>} -> $tag into $base_uri"

# 2. download + unpack (zstd on the host if present, else in a throwaway container)
unzstd() {
    if command -v zstd >/dev/null; then zstd -dq -c "$1"
    else docker run --rm -i alpine:3.20 sh -c 'apk add -q zstd >/dev/null && zstd -dq -c' < "$1"; fi
}
dl="https://github.com/$REPO/releases/download/$tag"
rm -rf "$WORK/assets" "$WORK/staging"; mkdir -p "$WORK/assets" "$WORK/staging"
curl -fsSL --retry 3 -o "$WORK/assets/manifest.tsv" "$dl/manifest.tsv"
graphs=0
while IFS=$'\t' read -r path g _ _ asset; do
    curl -fsSL --retry 3 -o "$WORK/assets/$asset" "$dl/$asset"
    out="$WORK/staging/${path#datasets/current/}"
    mkdir -p "$(dirname "$out")"
    unzstd "$WORK/assets/$asset" > "$out"
    graphs=$((graphs + g))
done < "$WORK/assets/manifest.tsv"
log "downloaded $(wc -l < "$WORK/assets/manifest.tsv" | tr -d ' ') files ($(du -sh "$WORK/assets" | cut -f1) compressed, ~$graphs graphs)"

# 3. the LinkedDataHub-written documents from the live store (fuseki's own network, no proxy)
owned_query='CONSTRUCT { GRAPH ?g { ?s ?p ?o } } WHERE {
  { SELECT DISTINCT ?g { GRAPH ?g { ?g <http://www.w3.org/ns/auth/acl#owner> ?owner } } }
  GRAPH ?g { ?s ?p ?o } }'
docker compose exec -T linkeddatahub curl -fsS --noproxy '*' -H 'Accept: application/n-quads' \
    --data-urlencode "query=$owned_query" http://fuseki:3030/end-user/ > "$WORK/staging/owned.nq" \
    || die "could not export the LinkedDataHub documents from the live store - not updating"
owned="$(grep -c 'http://www.w3.org/ns/auth/acl#owner' "$WORK/staging/owned.nq" || true)"
[ "${owned:-0}" -gt 0 ] || die "the live store has no LinkedDataHub documents (acl:owner) - not updating"
log "kept $owned LinkedDataHub documents ($(wc -l < "$WORK/staging/owned.nq" | tr -d ' ') quads)"

# 4. the new store, beside the live one
rm -rf fuseki/end-user.next; mkdir -p fuseki/end-user.next
mem_mb=$(( $(echo "$LOADER_MEM" | tr -dc '0-9') * 1024 * 3 / 4 ))
docker run --rm --user root -m "$LOADER_MEM" \
    -v "$PWD/fuseki/end-user.next:/fuseki/databases" -v "$PWD/$WORK/staging:/staging:ro" \
    -e BASE_URI="$base_uri" --entrypoint /bin/sh "$image" -c "
        set -eu
        cp=/fuseki/\${FUSEKI_JAR}
        \"\$JAVA_HOME/bin/java\" -Xmx${mem_mb}m -cp \"\$cp\" riotcmd.riot --quiet --base=\"\$BASE_URI\" \
            --syntax=trig --output=nquads /staging/*/*.trig > /tmp/data.nq
        \"\$JAVA_HOME/bin/java\" -Xmx${mem_mb}m -cp \"\$cp\" tdb2.tdbloader --loc /fuseki/databases/DB2 \
            /tmp/data.nq /staging/owned.nq
        echo \"loaded \$(wc -l < /tmp/data.nq) + \$(wc -l < /staging/owned.nq) quads\"
    " || die "loading the new store failed - the live store is untouched"
log "new store built"

# 4b. count the new store's classes here, beside the live store (LinkedDataHub >= 6.7.0). The stack's
# class-stats service counts every store whose files changed before fuseki opens it - ~6 min for this
# one, all of it downtime at the swap. A store counted here carries its stamp, so the service skips it.
# Best effort: without the count (an older image, a failure) the service counts at the swap as before
docker run --rm --user root -m 1536m -v "$PWD/fuseki/end-user.next:/fuseki/databases" \
    --entrypoint /bin/sh "$image" -c '
        [ -f /class-stats.ru ] || exit 0
        "$JAVA_HOME/bin/java" -Xmx1024m -cp "/fuseki/$FUSEKI_JAR" tdb2.tdbupdate \
            --loc=/fuseki/databases/DB2 --update=/class-stats.ru || exit 1
        rm -f /fuseki/databases/DB2/tdb.lock
        touch /fuseki/databases/class-stats.stamp
    ' && log "new store's classes counted" || log "class count failed - class-stats counts at the swap instead"

# 4c. the new store's search index, beside its DB2, so the swap carries both. tdb2.tdbloader writes past
# the Lucene index config/fuseki/config.ttl declares, and a store swapped in without one answers every
# search with nothing. As `make reindex`: jena.textindexer takes a description with exactly one text
# dataset, so the end-user one is cut out of config.ttl by a DESCRIBE of it and its parts. The folder is
# mounted where config.ttl expects the live one. A config without a text index skips the step; with one,
# a failed index stops the update - search would be empty until the next release otherwise.
if grep -q "text:TextDataset" config/fuseki/config.ttl; then
    docker run --rm --user root -m "$LOADER_MEM" \
        -v "$PWD/fuseki/end-user.next:/fuseki/databases/end-user" \
        -v "$PWD/config/fuseki/config.ttl:/fuseki/config.ttl:ro" --entrypoint /bin/sh "$image" -c "
            set -eu
            cp=/fuseki/\${FUSEKI_JAR}
            printf 'PREFIX text: <http://jena.apache.org/text#>\nDESCRIBE ?part WHERE { <file:///fuseki/config.ttl#end-user-dataset> (text:dataset|text:index|text:entityMap)* ?part }\n' > /tmp/describe.rq
            \"\$JAVA_HOME/bin/java\" -cp \"\$cp\" arq.arq --data=/fuseki/config.ttl --query=/tmp/describe.rq --results=ttl > /tmp/text-dataset.ttl
            grep -q TextDataset /tmp/text-dataset.ttl
            rm -rf /fuseki/databases/end-user/lucene
            \"\$JAVA_HOME/bin/java\" -Xmx${mem_mb}m -cp \"\$cp\" jena.textindexer --desc=/tmp/text-dataset.ttl
            rm -f /fuseki/databases/end-user/DB2/tdb.lock
        " || die "indexing the new store failed - the live store is untouched"
    log "new store indexed ($(du -sh fuseki/end-user.next/lucene | cut -f1))"
fi

# 5. swap, then check; swap back on failure
ask() { # <sparql ASK> -> 0 when the live fuseki answers true
    docker compose exec -T linkeddatahub curl -fsS --noproxy '*' -H 'Accept: application/sparql-results+json' \
        --data-urlencode "query=$1" http://fuseki:3030/end-user/ 2>/dev/null | grep -q '"boolean" *: *true'
}
swap_in() { # <dir to make live> <where the live one goes>
    docker compose stop fuseki
    rm -rf "$2"; mv fuseki/end-user "$2"; mv "$1" fuseki/end-user
    rm -f fuseki/*/DB2/tdb.lock          # a stopped fuseki leaves PID-1 locks (container-relative)
    docker compose up -d fuseki
}
healthy() {
    local i
    for i in $(seq 1 36); do              # up to 3 min for fuseki to open the store
        ask "ASK { GRAPH <$base_uri> { <$base_uri> <http://www.w3.org/ns/auth/acl#owner> ?o } }" &&
        ask 'ASK { GRAPH ?g { ?d <http://xmlns.com/foaf/0.1/primaryTopic> ?t } }' && return 0
        sleep 5
    done
    return 1
}
restart_caches() { docker compose restart varnish-admin varnish-end-user varnish-frontend >/dev/null; }

rm -rf fuseki/end-user.prev
swap_in fuseki/end-user.next fuseki/end-user.prev
if healthy; then
    restart_caches
    echo "$tag" > "$STATE"
    log "live: $tag (previous store kept in fuseki/end-user.prev)"
else
    log "health check failed - restoring the previous store" >&2
    swap_in fuseki/end-user.prev fuseki/end-user.failed
    healthy || log "ERROR: the restored store does not answer either - check fuseki" >&2
    restart_caches
    die "update to $tag failed; previous data restored, failed store in fuseki/end-user.failed"
fi
rm -rf "$WORK/staging"                   # keep the compressed assets, drop the 2 GB of TriG
