# Production deployment

> **Status: living document**, validated end-to-end on 2026-10-26 (a clean-slate rebuild
> onto LinkedDataHub 6.3.0 with regenerated certs). It describes the generic procedure,
> server-agnostic (no hostnames, addresses, paths or certificate locations — those live
> outside the repo). The "Confirmed on the first full run" section at the end records what
> the real deployment settled.

Two procedures:

- **[A. LinkedDataHub version bump](#a-linkeddatahub-version-bump)** — move the
  deployment to a new LinkedDataHub release, keeping the data.
- **[B. Clean-slate rebuild](#b-clean-slate-rebuild)** — reset the deployment:
  fresh certificates, empty stores, app scaffolding reinstalled, the full datasets
  reloaded. (Destructive; opens a no-data window.)

## Model (shared assumptions)

- The **server** runs the stack with `docker compose` directly, from a checkout of
  this repo that carries its own `.env`. `make` is not assumed on the server.
- The **workstation** has `make`, Docker, Apache Jena, `uv`, the built datasets, and
  the owner certificate (kept outside the repo), plus ssh access to the server.
- **The client SEF (`files/client.xsl.sef.json`) is committed**, so `git pull` ships
  it to the server — the server never compiles it. Rebuild it with `make sef` on the
  workstation (and commit it) after editing any `files/*.xsl` or bumping the image pin.
- **Images are pinned** in `docker-compose.override.yml`; a version change is a
  deliberate pin bump, not a floating `:latest`.
- **Data** is shipped and loaded from the workstation with `make remote-load`; the
  **app scaffolding** is installed with `make install`. Both target any base over
  HTTPS/ssh (`make install` prompts for the base URL, owner cert, password and proxy).
- **Client-certificate handshake (LinkedDataHub ≥ 6.3.0).** The platform accepts a
  forwarded `Client-Cert` only on a request that also carries the deployment's
  `PROXY_SECRET`. The stack's own nginx sets both. If a **shared front proxy**
  terminates TLS in front of the stack, that proxy must forward `Proxy-Secret`
  (matching the deployment's `PROXY_SECRET`) alongside `Client-Cert`, or every
  authenticated operation is rejected (anonymous read still works).

## Prerequisites (both procedures)

- The datasets are under `datasets/current/` — not in git: `make/data-release.sh fetch`
  unpacks the latest data release (every domain, as the scheduled refresh built it), or
  `make -C etl …` builds them (see CLAUDE.md "Commands"). `make remote-load` rsyncs
  **exactly the local file set** (`--delete`), so an incomplete local set ships an
  incomplete dataset.
- The image pin and the committed SEF are current: after any `files/*.xsl` edit or pin
  bump, `make sef` and commit `files/client.xsl.sef.json`.
- The change is on the branch the server pulls (merge first).

## A. LinkedDataHub version bump

**Workstation**

1. Bump the `linkeddatahub` and `sef-compiler` image pins in
   `docker-compose.override.yml` to the new version. Re-sync `docker-compose.yml`
   from the LinkedDataHub release if it changed (it is a verbatim mirror; LTLOD
   deltas live only in the override — see CLAUDE.md).
2. Check the XSLT overrides against the new image: re-sync any stock templates the
   overrides copy (CLAUDE.md "XSLT overrides"), then `make sef` and **commit the
   refreshed `files/client.xsl.sef.json`**.
3. If a shared front proxy mirrors LinkedDataHub's own nginx config, review the
   release's nginx changes and mirror the relevant ones into that proxy (e.g. a new
   auth-header handshake, rate-limit retuning). Coordinate any new secret on both
   sides (see the handshake note above).
4. Merge to the deployed branch.

**Server**

5. `git pull` — brings the new compose and the committed SEF. Then check that the
   server's `.env` sets every secret the new compose requires (a
   `${VAR:?…}` reference). From LinkedDataHub 6.6.0 that includes
   **`FUSEKI_ADMIN_PASSWORD`**, the password of Fuseki's admin API. If it is missing, append one
   with `echo "FUSEKI_ADMIN_PASSWORD=$(openssl rand -hex 32)" >> .env`; `.env_prod`
   carries only the commented template line, never the value.
6. `docker compose pull` — fetches the pinned images.
7. `docker compose up -d` — recreates what changed.
   From LinkedDataHub 6.7.0 the first start counts every store's classes before Fuseki
   opens it (`class-stats`): ~6 min of downtime for a 13 GB end-user store, once.
8. Restart the caches after backends are recreated (the Varnishes; and the stack's
   own nginx if present — they resolve upstreams at start). A front proxy that
   resolves upstreams per request needs no restart.

**Verify**: anonymous read of the base URL and a few pages; if the release changed
auth, one authenticated operation.

## B. Clean-slate rebuild

Use when starting a deployment, or resetting it to the current datasets. This also
**regenerates the certificates and reseeds the admin store**.

> ⚠ **Destructive, with a no-data window.** Dropping the stores empties the site
> until the reload finishes; there is no staging-swap.

**Additional prerequisites**

- The **full** datasets are built locally (every opt-in bulk that should be live).
- `PROXY_SECRET` is set in the deployment's `.env`, and mirrored to the front proxy
  if one terminates TLS.
- `FUSEKI_ADMIN_PASSWORD` is set in the deployment's `.env` (LinkedDataHub ≥ 6.6.0;
  server-only, nothing mirrors it).

**Steps**

1. If also bumping LinkedDataHub, do A.1–A.4 first.
2. **Server — drop.** Stop the stack, remove the runtime state (the TDB2 stores, the
   TLS/cert material, uploads), keep or (re)create the secrets (the owner-cert
   password, `PROXY_SECRET` and `FUSEKI_ADMIN_PASSWORD` among them), then bring the stack up. First boot
   **regenerates the server / owner / secretary certificates and seeds the admin
   store for the new owner.**
3. **Retrieve the new owner certificate + its password** from the server to the
   workstation's owner-cert location. A new owner cert means a new owner WebID; the
   freshly seeded admin store recognizes it, so this cert — not the previous one —
   is what authenticates the next step.
4. **Workstation — `make install`** (owner cert, base URL, proxy): makes the
   dataspace public, PUTs the app scaffolding (root, containers, taxonomy schemes),
   and installs the namespace ontology (`ns.ttl`, the 1:N entity views). Idempotent.
5. **Workstation — `make remote-load REMOTE=<ssh target>`**: rsyncs
   `datasets/current/` to the server and bulk-loads it into the empty end-user store
   (append-only), then restarts the caches.
6. Restart the edge/caches as needed; **verify** graph counts against CLAUDE.md
   "Verification" and spot-check pages in a browser (a calendar month, an entity
   page, a legal entity's cross-views).

## C. Data updates (automatic)

The data is not deployed by hand: a refresh rebuilds the domains from their live sources and
publishes each rebuild as a GitHub data release, and the deployment pulls it.

### The refresh (builds the data)

It runs on a server, not on GitHub-hosted runners: get.data.gov.lt's firewall blocks their
addresses (an HTTP 500 "Web Page Blocked" page), and most domains read it. Check that the server can
reach it first — this must print `200`:

```shell
curl -s -o /dev/null -w '%{http_code}\n' 'https://get.data.gov.lt/datasets/gov/rc/ar/savivaldybe/Savivaldybe/:format/csv?select(sav_kodas,pavadinimas)'
```

It needs only Docker: the tools (Jena 5.6.0, uv, xmlstarlet, …) are an image built from
`make/refresh/Dockerfile`. Use a **dedicated clone**, not the deployment's checkout — the refresh
fills its `datasets/current/` and `etl/*/cache/` (several GB) and moves it to `origin/master` on
every run. As root:

```shell
git clone https://github.com/AtomGraph/LTLOD.git <refresh dir>
install -m 600 /dev/null /etc/ltlod-refresh.env
#   GH_TOKEN=…     a fine-grained token for the repository with Contents: read and write (releases)
#   HARVEST_KEY=…  the harvest-inputs key (optional; without it VTEK/VRK/Sodra keep their data)
cd <refresh dir>
REFRESH_PUBLISH=0 make/refresh-on-server.sh weekly     # dry run: builds + checks, publishes nothing
make/install-refresh-timer.sh                         # nightly / weekly / monthly timers (UTC)
systemctl start ltlod-refresh@weekly                  # run one now; log: journalctl -u 'ltlod-refresh@*'
```

A run is capped at `REFRESH_MEM` (6 GB) and `REFRESH_CPUS` (2), and stops early when less than
`REFRESH_MIN_FREE_GB` (40) is free. While it runs, the hourly data update below skips (a shared
lock), so a store rebuild and a data build never compete for memory. A failed target keeps its
previous data and the run exits 2 (`systemctl --failed`); each run's summary is in
`<refresh dir>/.refresh/logs/`.

### The update (loads the data)

Install the timer once, as root, in the deployment's checkout:

```shell
sudo make/install-update-timer.sh     # hourly: make/update-data.sh
systemctl start ltlod-update-data     # update now; log: journalctl -u ltlod-update-data
```

To run it by hand over ssh without the timer, detach it fully — with stdin still on the ssh
channel, ssh waits for the whole update before returning:

```shell
ssh <server> 'cd <checkout> && nohup make/update-data.sh > update-data.log 2>&1 < /dev/null & echo started'
```

First run on prod (2026-12-01): ~35M quads loaded in ~10 min beside the live store; fuseki was
down ~12 s for the swap.

`make/update-data.sh` downloads a newer release, builds a new end-user store beside the live one
(the release + the live store's LinkedDataHub-written documents, i.e. the graphs with
`acl:owner`), counts its classes (LinkedDataHub ≥ 6.7.0; otherwise the `class-stats` service counts
them at the swap, ~6 min of downtime on a 13 GB store), swaps it in (fuseki is down ~1 min; the admin store with it), restarts the Varnish
caches and checks the result, swapping the previous store back if the check fails. It needs
docker compose, curl and flock on the server, nothing else. The previous store stays in
`fuseki/end-user.prev` until the next update — a manual rollback is the same two renames with
fuseki stopped. Disk: two end-user stores plus the downloaded release at peak. A clean-slate
rebuild (B) no longer needs `make remote-load`: after `make install`, run
`make/update-data.sh --force`.

## Notes / gotchas (generic)

- **Committed SEF**: the server never runs `make sef`; the workstation builds and
  commits it, and `git pull` ships it. A stale SEF (pin bumped but SEF not rebuilt)
  renders the old client behaviour.
- **PROXY_SECRET handshake (≥ 6.3.0)**: the deployment's `.env` and the front proxy
  need the **same** value, or authenticated operations return 403 while anonymous
  read keeps working.
- **Load is append-only**: a clean data state requires the end-user store to be
  wiped first — that is why B drops it; A never touches data.
- **Cache restart after recreating backends**: the Varnishes (and a stack-local
  nginx) resolve upstream addresses at start, so they need restarting after a
  backend is recreated; a front proxy that resolves per request does not.

## Confirmed on the first full run (clean-slate + 6.3.0, 2026-10-26)

- **Cert generation.** `bin/server-cert-gen.sh <env> <proxy_host> ssl` makes only the
  **server** cert (`ssl/server/`); the **owner and secretary** WebID keystores
  (`ssl/owner/keystore.p12`, `ssl/secretary/`) are generated by the **LDH container
  entrypoint on fresh boot**, using the passwords in `secrets/*_password.txt`. So the
  clean-slate wipes `ssl/` but **keeps `secrets/`**, regenerates the server cert, then the
  fresh boot regenerates the WebID certs. `proxy_host` is whatever the old server cert's
  SAN shows (read it with `openssl x509 -ext subjectAltName`); it was `nginx`.
- **Fresh-boot command.** `LOAD_DATASETS= docker compose up -d` — `LOAD_DATASETS` set to
  the empty string (not `false`) makes the entrypoint seed the dataspace + generate the
  WebID certs once. The LDH container became healthy and `ssl/owner/keystore.p12` appeared
  within ~1 minute.
- **Retrieve the cert.** `scp` the regenerated `ssl/owner/keystore.p12` **and**
  `secrets/owner_cert_password.txt` to the workstation's owner-cert location. Verify it
  opens with `openssl pkcs12 -passin file:<password-file>` (a bare `pass:` fails on the
  file's trailing newline).
- **`PROXY_SECRET`.** Not written to the tracked `.env_prod` (keep only a `# PROXY_SECRET=`
  template line). Generate `openssl rand -hex 32` into the server's gitignored `.env`, and
  put the **same value** in the front proxy's `nginx-shared/.env` as `LTLOD_PROXY_SECRET`.
- **`FUSEKI_ADMIN_PASSWORD` (≥ 6.6.0).** The same rule: `.env_prod` keeps only a
  `# FUSEKI_ADMIN_PASSWORD=` template line, and `openssl rand -hex 32` goes into the
  server's gitignored `.env`. Unlike `PROXY_SECRET`, the front proxy doesn't need it.
- **Admin store.** A clean slate wipes `fuseki/` entirely (admin + end-user), so the fresh
  boot reseeds the admin store for the new owner WebID — a fresh owner cert and a fresh
  admin store go together. `make install` then PUTs the app scaffolding as that new owner.
- **No `make` on the server.** Run `docker compose` directly; the server pulls both repos
  with **`ssh -A`** (agent forwarding) — the private front-proxy repo needs the forwarded
  key.
- **Timings (this host, ~34.6M quads / 2.2 GB).** `make remote-load` ≈ 22–23 min of
  tdb-load (~25,600 quads/s) after the rsync; the clean-slate no-data window is roughly
  that plus the rsync and `make install`.
