#!/usr/bin/env bash
# The unattended data refresh, run on a server from systemd timers (make/install-refresh-timer.sh):
# rebuild the targets from their live sources and publish the result as a new data release, which
# the deployment's own timer (make/update-data.sh) then loads.
#
# It runs here, not on GitHub-hosted runners, because get.data.gov.lt's firewall blocks their
# addresses ("Web Page Blocked", served as HTTP 500) - every Spinta-backed domain failed there.
#
# Run from a DEDICATED clone of the repository, not the deployment's checkout: the refresh fills
# datasets/current/ and etl/*/cache/ there (several GB). Each run:
#   1. waits for the shared lock (update-data.sh skips its hourly run while a refresh holds it, so
#      a store rebuild and an ETL build never compete for memory), checks the free disk space;
#   2. moves the clone to origin/master (REFRESH_UPDATE=0 keeps it where it is) and builds the
#      toolbox image (make/refresh/Dockerfile; a cache hit unless it changed);
#   3. in that image, capped at REFRESH_MEM / REFRESH_CPUS: starts from the latest data release and
#      the harvest inputs, runs .github/scripts/refresh.sh (the same guarded rebuild the workflow
#      runs: validation, SHACL, the drift guard; a failed target keeps its previous data), and
#      publishes a release when any file really changed.
#
# Usage: make/refresh-on-server.sh <nightly|weekly|monthly | target...>
# Config: $REFRESH_CONF (default /etc/ltlod-refresh.env, mode 600):
#   GH_TOKEN=…      a token that may create releases on the repository (contents: write)
#   HARVEST_KEY=…   the key of the encrypted harvest inputs (make/harvest-inputs.sh); optional -
#                   without it vtek, vrk and sodra keep their previous data
# Env: REFRESH_UPDATE=0 keeps the checked-out code, REFRESH_PUBLISH=0 builds and checks but
#      publishes nothing (a dry run); REFRESH_MEM (6g, the container's cap), REFRESH_HEAP (4g, every
#      Jena JVM's -Xmx via JVM_ARGS - public spending, the largest file, validates in 4g),
#      REFRESH_CPUS (2), REFRESH_MIN_FREE_GB (40).
# Logs: journalctl -u 'ltlod-refresh@*'; each run's summary table in .refresh/logs/.
# Exit: 0 all targets passed, 2 some failed (what passed is published), 1 setup error.
set -euo pipefail

cd "$(dirname "$0")/.."
DIR="$(pwd)"
CONF="${REFRESH_CONF:-/etc/ltlod-refresh.env}"
LOCK="${HEAVY_LOCK:-/run/lock/ltlod-heavy.lock}"
MEM="${REFRESH_MEM:-6g}"
HEAP="${REFRESH_HEAP:-4g}"
CPUS="${REFRESH_CPUS:-2}"
MIN_FREE_GB="${REFRESH_MIN_FREE_GB:-40}"
BASE="${BASE:-https://linkeddata.lt/}"
IMAGE=ltlod-refresh:local
WORK="$DIR/.refresh"

log() { echo "$(date -u '+%F %T') $*"; }
die() { log "ERROR: $*" >&2; exit 1; }

[ $# -gt 0 ] || die "usage: $0 <nightly|weekly|monthly | target...>"
[ -f "$CONF" ] || die "no $CONF (GH_TOKEN=…, HARVEST_KEY=…)"
set -a; . "$CONF"; set +a
: "${GH_TOKEN:?$CONF has no GH_TOKEN}"
[ -f "$DIR/docker-compose.yml" ] && [ ! -f "$DIR/.env" ] || \
    die "$DIR looks like a deployment checkout (it has a .env) - run the refresh from its own clone"

# 1. one heavy job at a time, and room for it
exec 8> "$LOCK"
flock -w $((12 * 3600)) 8 || die "waited 12 h for $LOCK"
free_gb="$(df -BG --output=avail "$DIR" | tail -1 | tr -dc '0-9')"
[ "$free_gb" -ge "$MIN_FREE_GB" ] || die "only ${free_gb} GB free under $DIR, need $MIN_FREE_GB"

# 2. the code and the toolbox
if [ "${REFRESH_UPDATE:-1}" = 1 ]; then
    git fetch -q origin master
    git checkout -q --detach origin/master
fi
log "code: $(git log -1 --format='%h %s')"
docker build -q -t "$IMAGE" make/refresh >/dev/null

. make/refresh-targets.sh
if targets="$(targets_of "$1")"; then :; else targets="$*"; fi
log "targets: $targets"

# 3. the rebuild, from a clean slate as on a fresh runner: the release is the starting data
stamp="$(date -u +%Y%m%d-%H%M%S)"
rm -rf "$WORK/release" datasets/current etl/*/cache
mkdir -p "$WORK/release" "$WORK/logs"
rc=0
docker run --rm --name ltlod-refresh \
    -m "$MEM" --memory-swap "$MEM" --cpus "$CPUS" \
    -v "$DIR:$DIR" -w "$DIR" \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v ltlod-refresh-cache:/cache \
    -e BASE="$BASE" -e GH_TOKEN -e HARVEST_KEY -e TARGETS="$targets" \
    -e PUBLISH="${REFRESH_PUBLISH:-1}" -e JVM_ARGS="-Xmx$HEAP" \
    -e REL="$WORK/release" \
    -e GITHUB_OUTPUT="$WORK/release/outputs" \
    -e GITHUB_STEP_SUMMARY="$WORK/logs/summary-$stamp.md" \
    "$IMAGE" bash -c '
        set -uo pipefail
        make/data-release.sh fetch "$REL" && make/harvest-inputs.sh fetch || exit 1
        # sources harvested in a browser rebuild only once their inputs were uploaded
        ls etl/vtek/data/*.json >/dev/null 2>&1 || { TARGETS="${TARGETS//vtek/}"; echo "no VTEK harvest uploaded - vtek skipped"; }
        ls etl/sodra/data/*.zip >/dev/null 2>&1 || { TARGETS="${TARGETS//sodra/}"; echo "no Sodra harvest uploaded - sodra skipped"; }
        rc=0
        # shellcheck disable=SC2086
        .github/scripts/refresh.sh "$REL" $TARGETS || rc=$?
        [ "$rc" -le 2 ] || exit "$rc"
        changed="$(sed -n "s/^changed=//p" "$GITHUB_OUTPUT" | tail -1)"
        if [ "${changed:-0}" != 0 ] && [ "$PUBLISH" = 1 ]; then
            make/data-release.sh publish "$REL" || exit 1
        elif [ "${changed:-0}" != 0 ]; then
            echo "$changed file(s) really changed - not published (REFRESH_PUBLISH=0)"
        else
            echo "nothing really changed - no release"
        fi
        exit "$rc"
    ' || rc=$?

cat "$WORK/logs/summary-$stamp.md" 2>/dev/null || true
ls -1t "$WORK/logs"/summary-*.md 2>/dev/null | tail -n +61 | xargs -r rm -f    # keep 60 summaries
case "$rc" in
    0) log "refresh done" ;;
    2) log "refresh done, but some targets failed and kept their previous data" >&2 ;;
    *) log "ERROR: refresh failed (exit $rc)" >&2 ;;
esac
exit "$rc"
