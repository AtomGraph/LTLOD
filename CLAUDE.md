# CLAUDE.md

Lithuanian Linked Open Data: re-runnable ETL pipelines (`etl/`) that regenerate
RDF datasets (`datasets/current/`) from live open-data APIs on every run.

## Commands

```shell
cd etl && make                 # everything: taxonomies → calendar → admin-units → seimas →
                               # officials → declarations → legal-entities → elections → facilities → procurement → vtek
make -C etl/officials          # President, Government, mayors (Wikidata P39) + MEPs (EP API);
                               # reuses persons/{asmens_id}/ for officials who held a seat
make -C etl/<domain> all       # one domain (fetch is always fresh — FORCE prerequisite)
make -C etl/seimas photos      # opt-in: scrape official portraits from lrs.lt
make -C etl/seimas videos      # opt-in: plenary sitting recordings from the Seimas YouTube channel
                               # "Atviras Seimas" (yt-dlp via uvx, no API key, ~2.5 min) -> videos.trig,
                               # an overlay onto the sittings' graphs: eli-dl:recorded_in_a_realization_of
                               # + ldh:Object content blocks (the sitting as rdf:_1, then its players)
make -C etl/seimas votes       # opt-in: plenary roll-call votes, latest term (VOTE_TERMS="9 10"
                               # for more; ~12k requests at VOTE_JOBS=6 concurrency, ~20 min);
                               # votes.trig is gitignored bulk output (~435k quads per term)
make -C etl/seimas bills       # opt-in: bills (+ member initiators) and plenary agenda items
                               # (stage, bills considered, speakers, e-seimas doc), same VOTE_TERMS
                               # scope; shares the votes' eiga/klausimai fetch (+1 agenda request per
                               # sitting, ~1 min per term for initiators); agenda-items.trig gitignored
make -C etl/legal-entities entities   # the full JAR register (~547k entities incl. deregistered;
                               # ~15 min, ~10 of them fetching; graphified in CHUNK_ROWS=25000
                               # chunks, JOBS=3 in parallel); entities.trig is gitignored bulk
                               # output (~14.4M quads, ~1 GB). `all` builds it too;
                               # `make -C etl/legal-entities institutions` = the budget institutions only
make -C etl/elections all      # Seimas election results per constituency (ELECTIONS="2020 2024")
                               # from VRK's public ArcGIS layers, plus campaign finance
                               # (`finance`, CAMPAIGN_TYPES="SEI") from the browser-harvested
                               # data/vrk-*.csv (gitignored; skipped with a notice if absent)
/harvest-vrk                   # after an election's campaign reports: re-harvest VRK campaign
                               # income/expenses + Seimas candidates in the user's Chrome
                               # (atviriduomenys.vrk.lt is Cloudflare-blocked for scripts) ->
                               # etl/elections/data/; procedure: .claude/skills/harvest-vrk/
make -C etl/procurement        # public procurement contracts (VPT CVP IS via get.data.gov.lt
                               # datasets/gov/lsd/vpt/cvpp), windowed: concluded in the last 12
                               # months, >= 10 000 EUR (SINCE=…, MIN_VALUE=…); parties fetched in
                               # dok_id OR-batches (~56k contracts, ~30 min); contracts.trig is
                               # gitignored bulk output (~120 MB); amendments are excluded
make -C etl/taxes              # VMI legal-entity taxes via get.data.gov.lt, by JAR code: the
                               # current arrears snapshot (vmi/ja_nepriemokos, #this) + taxes paid
                               # per year (vmi/ja_mokesciai, #paid-{yyyy}; SINCE_YEAR=…, default 5
                               # years); one qb:Observation cube per taxpayer. Both feeds keyset-
                               # paginated on _id (the plain CSV export truncates). taxpayers.trig
                               # + taxes-paid.trig are gitignored bulk output (~170 MB, ~178k
                               # taxpayers); dataset.trig is committed. In `make all`.
make -C etl/insolvency         # company insolvency proceedings via get.data.gov.lt (AVNT): one
                               # ltlod:InsolvencyProceeding per document (insolvency-cases/
                               # {imones_kodas}-{start}), from bankruptcies (avnt/imoniu_bankrotas,
                               # 2020+) + restructurings (avnt/imoniu_restrukturizavimas, 2020+) +
                               # the intentional-bankruptcy list (avnt/tyciniai_bankrotai, 1994+,
                               # adds the older intentional cases). ltlod-insolvency crosswalks the
                               # AVNT territory code to the AR municipality and emits one tidy CSV;
                               # the lifecycle is a time:Interval on calendar days. Committed output
                               # (~6.4k proceedings). In `make all`.
make -C etl/eu-funds           # 2014-2020 EU structural-funds implementation contracts via
                               # get.data.gov.lt (finmin): one ltlod:EUFundingContract per
                               # document (eu-funds/{_id}), from finmin/sutartys/Contract (~26k,
                               # keyset-paginated) joined to its partners (ConPartner) and
                               # financing sources (ConFinSource) by _id, and to the project
                               # applications (finmin/paraiskos/Project) for the code + decision
                               # amounts. ltlod-eu-funds crosswalks the municipality text to the
                               # AR code. Beneficiary + partners link by bare JAR code. Most are
                               # code-less financial-instrument payouts; ~685 carry a project
                               # code with amounts. Repayments/irregularities are NOT modelled
                               # (their keys are a hash of an unpublished id). contracts.trig is
                               # gitignored bulk output (~29 MB). In `make all`.
make -C etl/public-spending    # opt-in, NOT in `make all`: public-sector invoice totals per
                               # buyer-supplier-year (NBFC nbfc/viesojo_sektoriaus_saskaitos via
                               # get.data.gov.lt). ltlod-public-spending streams ~14.4M invoices
                               # (Saskaitos) + ~32M party rows (SaskaituSalys), keyset-paginated,
                               # into a temporary on-disk SQLite db and aggregates there (the
                               # party rows can't be windowed by invoice year, so the whole table
                               # is read — ~40-90 min fetch). Buyer (Pirkėjas) + supplier
                               # (Tiekėjas) link by bare JAR code; party names are pseudonymised
                               # (from the register). aggregates.trig is gitignored bulk output.
make -C etl land-acquisitions  # NŽT applications to acquire agricultural/forest land (Spinta,
                               # ~140k rows) + JAR names for the code check (547k rows); legal-entity
                               # applications per document (applications.trig, ~430k quads, gitignored),
                               # natural persons counted only (natural-persons.trig, committed);
                               # cache/name-check.csv lists the applications whose name and code disagree
make BASE=https://linkeddata.lt/   # prod base URI (default https://localhost:4443/, see etl/config.mk);
                               # datasets/current/ TriG is base-RELATIVE (no @base) — identical
                               # for any BASE; the base is (re)applied at load/parse/validate time

/harvest-declarations          # yearly (after 1 Oct): re-harvest VMI property declarations in
                               # the user's Chrome (Claude in Chrome) -> etl/declarations/data/,
                               # then make -C etl/declarations; no scripted fetch exists
                               # (Cloudflare + IP block). Procedure: .claude/skills/harvest-declarations/
/harvest-vtek                  # re-harvest VTEK's lobbying register (SKAIDRIS) and politicians'
                               # private-interest declarations (PINREG) in the user's Chrome ->
                               # etl/vtek/data/*.json (gitignored), then make -C etl/vtek. Cloudflare
                               # on both hosts; PINREG search only via the app UI (its reCAPTCHA),
                               # details one per 15 s; stops on any challenge, resumes after it.
                               # Procedure: .claude/skills/harvest-vtek/
/harvest-sodra                 # opt-in, not in `make all`: download Sodra's per-employer
                               # monthly-{yyyy}.csv.zip (atvira.sodra.lt, Cloudflare) in Chrome ->
                               # etl/sodra/data/ (gitignored), then make -C etl/sodra: one
                               # summary observation per employer (latest month + SODRA_MONTHS=12
                               # window aggregates) -> gitignored employment/employers.trig
                               # (~1.9M quads); SODRA_CUBE=1 adds the monthly series as overlay
                               # chunks observations-NNN.trig (~14M quads, SODRA_CHUNK=10000
                               # employers each); dataset.trig is committed.
                               # make -C etl/sodra test = the pipeline over synthetic fixtures

make -C etl/facilities         # ŠVIS education + VASPVT health-care institutions + KVR heritage
                               # (KVR: data.gov.lt XLSX snapshot, no coordinates); heritage.trig
                               # is gitignored bulk output (~43 MB)
                               # goals `institutions` (schools + clinics; what the refresh runs) and
                               # `heritage`: the KVR XLSX was withdrawn from data.gov.lt (404 since
                               # 2026-12; successor dataset 2945 has no resource yet), so `heritage`
                               # fails and the releases carry the last heritage output
queries/run.sh <q.rq>          # SPARQL over ALL datasets, bulk-loaded into a temporary TDB2 store
                               # (~20 s load; arq's in-memory dataset walks every named graph for
                               # an unbound GRAPH ?g, so it is unusable with GRAPH-pattern queries)
python3 queries/render-examples.py   # regenerate queries/EXAMPLES.md result tables
make -C etl/audit sample       # audit the name-based links to persons/ (ltlod:matchMethod): a fixed-seed
                               # sample, stratified by link type and method (PER_STRATUM=50), into
                               # etl/audit/reviews/*.csv with the evidence side by side; a reviewer
                               # fills `verdict` (ok / wrong / unsure). Never overwrites filled files.
make -C etl/audit score        # precision per link type and method, Wilson 95 % interval

# DATA IS NOT IN GIT (since 2026-12-01): datasets/current/ is gitignored ETL output, published as
# GitHub releases data-YYYYMMDD-HHMMSS (every TriG zstd'd + manifest.tsv: graphs, quads, canonical
# hash; newest 7 kept, "latest" = current). Unattended refresh ON THE SERVER (make/refresh-on-server.sh,
# systemd timers from make/install-refresh-timer.sh, in a dedicated clone; target lists in
# make/refresh-targets.sh): nightly the Seimas/officials core, Sundays + the registers and person
# matchers, the 3rd of the month public-spending + Sodra. NOT on GitHub-hosted runners: get.data.gov.lt's
# firewall answers their addresses with a 500 "Web Page Blocked" page, so every Spinta domain failed
# there; .github/workflows/refresh-data.yml is manual-only now. The toolbox is an image
# (make/refresh/Dockerfile) capped at REFRESH_MEM=6g with every Jena JVM at REFRESH_HEAP=4g (JVM_ARGS;
# the domains' `JVM_ARGS ?= -Xmx8g` yields to it) - validate.sh streams its checks with awk, never an
# in-memory arq model, so the 432k-graph public-spending file validates in 4g. A shared flock
# (/run/lock/ltlod-heavy.lock) keeps make/update-data.sh from building a store during a refresh.
# Per target (.github/scripts/refresh.sh): the domain's make
# (validate + SHACL) must pass and no file may lose > 10 % and >= 10 of its graphs (DRIFT_PCT/
# DRIFT_MIN), else it is rolled back to the previous release (a failed target gets a 2nd attempt
# after 5 min, RETRY_PAUSE); a file whose only change is dct:created/quad order is put back as it
# was, and a run with no real change publishes nothing. Deployments pull the release.
make/data-release.sh fetch     # unpack the latest data release into datasets/current/ (~40 s,
                               # ~110 MB; gh CLI) - before queries/run.sh, make load, the audit…
make/data-release.sh publish   # publish datasets/current/ as a new release (by hand: only when
                               # every domain is present locally - a missing file is dropped)
make/update-data.sh            # ON THE SERVER (timer: sudo make/install-update-timer.sh, hourly):
                               # newer data release -> download, build a NEW end-user TDB2 store beside
                               # the live one (release TriG + the live store's acl:owner graphs = the
                               # LDH-written docs: root, containers, UI edits; the ETL never emits
                               # acl:owner), swap (~1 min down), health check, swap back on failure.
                               # Loaded tag in fuseki/end-user.release; previous store end-user.prev
                               # The new store's classes are counted before the swap, so the
                               # class-stats service (~6 min on prod) skips it when fuseki starts
make/harvest-inputs.sh upload <vtek|vrk|sodra>   # after a browser harvest: put its gitignored
                               # inputs on the fixed `harvest-inputs` release so the refresh rebuilds them
make/refresh-on-server.sh <nightly|weekly|monthly|target…>   # ON THE SERVER, in the refresh's own
                               # clone (timers: sudo make/install-refresh-timer.sh); config
                               # /etc/ltlod-refresh.env (GH_TOKEN with contents:write, HARVEST_KEY);
                               # REFRESH_PUBLISH=0 = dry run; log journalctl -u 'ltlod-refresh@*'

uv run --project etl/tools ltlod-reconcile <admin-units|persons> [--base …] --input … --output …

make sef                       # compile the client-side XSLT override (files/client.xsl) to a
                               # Saxon-JS SEF (files/client.xsl.sef.json, COMMITTED like
                               # linkeddatahub.com's — so `git pull` carries it to prod, no `make`
                               # on the VM). Run (and commit the result) after every edit to
                               # files/{client,overrides,calendar-mode}.xsl or an LDH image-pin bump,
                               # then recreate the linkeddatahub container to reload. "Client-side XSLT".
cp .env_sample .env            # once: the deployment's settings; .env is gitignored (LDH's
                               # convention), .env_sample holds the local defaults
make up ARGS=-d                # deploy LinkedDataHub at https://localhost:4443/ (shared
                               # Makefile; bootstraps secrets + server cert, then
                               # docker compose up $(ARGS) — WITHOUT -d it stays attached
                               # to the logs, and stopping it stops the stack)
make install                   # set up the dataspace via LDH CLI: make it public + PUT app/
                               # scaffolding (root + containers + taxonomy schemes) + install
                               # app/ns.ttl (1:N views) into the admin ontologies/namespace/
                               # doc; needs ../LinkedDataHub (LDH_HOME=…).
                               # Interactive, LinkedDataHub-Apps style: prompts for Base URL /
                               # cert / password / proxy, defaults = the local stack (Enter×4
                               # or `printf '\n\n\n\n' | make install`); enter another Base URL
                               # + owner cert to install onto any LDH instance
make load                      # bulk-load datasets/current/*/*.trig into the end-user TDB2 dataset;
                               # resolves the base-relative TriG against BASE_URI (.env) via riot
                               # before tdb2.tdbloader; ends with `make public` (anonymous read)
make down / make drop          # stop stack / wipe LDH runtime state (never datasets/current/)
```

Prerequisites: Docker (only for `atomgraph/csv2rdf`; no docker-compose), Apache Jena
**5.6.0** (`JENA_HOME` — arq 6.x cannot output quad CONSTRUCT results at all:
"No dataset writer for Turtle_pretty", `--results=trig` dropped; see
[apache/jena#4091](https://github.com/apache/jena/issues/4091)), `xsltproc`,
`uv`, `make`, `curl`. The `make
sef` target additionally needs Node/`npx` (`xslt3-he`, the Saxon-JS compiler) and
`xmlstarlet`.

## Architecture

Every domain runs the same four stages (shared scripts in `etl/lib/`):

1. **fetch** — full dump from live API (Spinta UAPI CSV export with `select(...)`
   incl. dereferenced parent keys, e.g. `apskritis.adm_kodas`; Seimas XML). Fails
   loudly on empty results. Cache dirs are gitignored. Child feeds keyed by a parent
   id (Seimas sessions per term, sittings per session) go through
   `etl/lib/fetch-xml-each.sh` (ids read with xmlstarlet, one document per id, merged
   under a wrapper element before `xsltproc`).
2. **normalize** — CSV → CSV2RDF identity transform (docker), XML → XSLT 1.0
   (`xsltproc`), both emit source-shaped RDF with `<{base}#column>` properties.
3. **graphify** — LDH-style quad `CONSTRUCT { GRAPH ?graph {…} }` mapping
   (`mappings/*.rq`, `$base`-parameterized) executed by `arq`; the CONSTRUCT mints
   ABSOLUTE IRIs in-model, then `etl/lib/relativize.sh` rewrites the output to
   base-RELATIVE IRIs with no `@base` → TriG. The `.rq` files are reusable verbatim
   as LinkedDataHub CSV imports. (`ltlod-reconcile`/photos take `--base` as the
   rdflib publicID and are relativized the same way; see the relative-TriG gotcha.)
4. **validate** — `riot --validate` + every graph must have `dct:title` and
   `foaf:primaryTopic` on the graph URI, and every `dh:Item` a `sioc:has_container`
   whose container `app/` installs (`{base}{path}/` ↔ `app/{path}.ttl`; an orphan is
   unreachable by the public-read grant and answers 403) (see `etl/lib/validate.sh`) + SHACL
   shapes per entity type (`etl/shapes/<domain>.ttl`, auto-selected by output
   dir, executed via `etl/lib/shacl.sh`; run per domain by every scheduled refresh, and by
   `.github/workflows/shacl-validation.yml` against the latest data release whenever the
   shapes or validators change). Both `validate.sh` and `shacl.sh`
   take a base to resolve the relative IRIs (validate.sh pre-resolves to N-Quads).

Post-ETL: `ltlod-reconcile` matches entities to Wikidata (closed candidate sets
via WDQS, exact label + parent disambiguation) and writes `owl:sameAs` + images
into per-domain `alignments.trig` (same graph names as the entity docs, so they
merge on load). Unmatched entities go to `cache/unmatched*.csv`, never force-matched.
Emitted image URLs (the coat of arms P94 → `foaf:img`, other photos P18 →
`foaf:depiction`, `schema:logo` from P154; and the lrs.lt portraits from the photos
scraper → `foaf:depiction`) are https-normalized (WDQS returns http:// Commons URIs,
which GitHub/browsers won't render) and HTTP-liveness-checked via `ltlod_etl.images`
— dead images are skipped so they never enter the data (`--no-image-check` disables
the check for offline/CI runs). The liveness check **retries 429/503** with backoff
(Commons rate-limits liveness bursts; a naive check treats the 429 as "dead" and
strips live images en masse). **P94 goes on `foaf:img`, not `foaf:depiction`,
deliberately**: `foaf:img` is `rdfs:subPropertyOf foaf:depiction` ("particularly
representative"), and LDH's `ac:image` thumbnail selector ranks `foaf:img` >
`foaf:logo` > `foaf:depiction`, picking only the first — so grid/card views (e.g.
the frontpage AdminUnit grid) show the coat of arms deterministically, while the
scenery photo stays a plain `foaf:depiction` on the entity page. Persons have no
coat of arms but can still carry several `foaf:depiction` (P18 *and* the scraped
lrs.lt portrait); showcase queries that render one image per row must collapse that
(filter to one source, or `GROUP BY` + `SAMPLE`) — plain `SELECT DISTINCT` won't,
since the rows differ in the image cell.

## Conventions (load-bearing)

- **Entity per named graph**: graph URI = document URI `{base}{container}/{slug}/`,
  entity = `{graph}#this`, secondary entities are `#fragment`s. Slugs are **natural
  keys** from the source registry (AR codes, JAR codes, Seimas `asmens_id`) — any
  pipeline mints cross-links from bare foreign keys. Single source of truth:
  `etl/URI-SCHEME.md` — update it when adding containers.
- **Name-based links record how they were made**: where a source has no shared code with
  `persons/` (VMI declarants, VRK candidates and campaign participants, PINREG declarants,
  lobbied contacts, natural-person lobbyists, officials reused as a Seimas person), the node
  that carries the link gets `ltlod:matchMethod` → `taxonomies/match-methods/{alias|exact-name|
  name-and-office}`. Code joins (JAR, `asmens_id`, AR codes, an aligned Wikidata QID) carry
  none: they are exact by construction. `name-and-office` = the name AND an office the person
  held at the source's date (a Seimas seat in that term/year, the Government, a mayoralty, the
  EP, the Presidency) agree; `exact-name` = a unique name the source's context does not
  confirm — still linked (the office data is incomplete: officials come from Wikidata, and
  people change roles), marked weaker. Namesakes the office cannot separate stay unlinked;
  nothing is fuzzy. VTEK lists every unconfirmed match in `cache/person-matches-to-review.csv`.
  **Lifetime guard**: a person whose `schema:deathDate` (Wikidata P570, carried by
  `seimas/alignments.trig` and loaded by every matcher) precedes the source's date is no
  candidate at all — so a 2020 candidate cannot match a namesake who died in 2011; the living
  namesake, if unique, still resolves. Persons the exact-label reconciliation cannot align
  (LRS and Wikidata spell the name differently, e.g. the Polish "Jaroslaw Narkiewicz" vs
  "Jaroslav Narkevič") are aligned by hand in `etl/seimas/data/wikidata-alignments.csv`
  (asmens_id → QID), so the officials pipeline reuses the Seimas person instead of minting
  a duplicate; the Lithuanian spelling then goes into `etl/declarations/data/aliases.csv`
  (shared by VMI and VTEK) and `etl/elections/data/person-aliases.csv`.
  The SHACL shapes require the method on these links (campaign participants: optional until
  the next VRK harvest rebuilds campaign-finance.trig). Investigative queries that name people
  should filter to `name-and-office` or check the `exact-name` rows by hand. Their precision
  is measured by the audit (`make -C etl/audit sample` / `score`, reviews committed in
  `etl/audit/reviews/`); record the scored table in the Verification section.
- **No blank nodes, ever**: every resource in ETL output is a minted IRI — a
  document, its `#this`, or a `#fragment` (deterministic, from natural keys: e.g.
  `#tenure-{kadencijos_id}-{yyyymmdd}`, a declaration's `#{category}` amount). Blank
  nodes can't be linked to, dereferenced, or updated in place by LDH, and they make
  re-runs non-diffable. `etl/lib/validate.sh` fails any output that has one. CSV2RDF's
  row bnodes are intermediate (`cache/`) and must never reach the CONSTRUCT template.
- **LDH document hierarchy**: ETL outputs are *only* `dh:Item` docs with
  `sioc:has_container <its-container>` — add both triples in any new mapping,
  plus `dct:created ?now` with a top-level `BIND(NOW() AS ?now)` at the end of
  the WHERE (the build timestamp; `make load` bypasses LDH, which would set it).
  Containers and taxonomy scheme docs come from `app/` (one Turtle file per
  container, PUT via LDH CLI by `make install`); each carries an
  `rdf:_1 <#select-children>` → `ldh:Object`/`ldh:ChildrenView` block, without
  which LDH renders no children listing at all. `app/persons.ttl` swaps the stock
  `ldh:ChildrenView` for its own `ldh:View` + `sp:Select` (`ac:GridMode`) so the
  listing gets person filter/sort columns — see the next bullet.
- **Container listings**: keep a children listing only where its first page, in a
  meaningful order, answers something, and its query fits the page's time budget;
  otherwise leave it out and rely on the other ways in (the hierarchy, cross-links,
  calendar days, charts). The stock `ldh:ChildrenView` sorts by title and counts every
  child for paging, so its cost grows with the container: ~17 s + ~5 s for the 547k JAR
  entities, where `persons/` (~1k) takes well under a second. Measure the query, not the
  child count. Current choices: `streets/` has no listing (reached from settlements);
  `admin-units/` lists only the 10 counties (the top of the hierarchy); `calendar/`
  lists the years.
- **1:N entity views**: cross-entity listings (county → municipalities, committee
  → members, party → nominees, Seimas → terms, term → sessions / members, session →
  sittings, activity type → its sittings or sessions, person → terms, sitting → votes,
  person → votes per choice, decision method → votes, calendar day → its sittings / votes /
  procurement contracts / election rounds / campaign donations / expenses, term → its election, election →
  constituency contests / campaign participants, constituency → its contest, person →
  candidacies, party → list results by constituency, person or party → campaign
  accounts, campaign participant → income / expenses, organization → campaign
  donations made / services provided,
  year → months → days, sitting → agenda items, agenda item → votes, bill → agenda items /
  votes, person → bills initiated / items spoken on, stage → items, day → items / bills,
  Government / President / EP / municipality → office holders, legal entity → its procurement
  contracts as buyer / as contractor — two views on `epo:playedBy`, the ePO role's agent; VTEK: lobbyist → declarations, person / institution / draft act /
  area / day → lobbying, legal entity → officials with a declared tie, declaration → ties) are `ldh:inverseView` definitions in `app/ns.ttl`
  (the LDH namespace ontology, northwind-traders style): `<property>
  ldh:inverseView <ldh:View>` + `spin:query` → `sp:Select` with `$about`. LDH
  shows a view on every instance whose `rdf:type` matches the property's declared
  `rdfs:range` — exact type match, no subsumption, so view targeting relies on
  discriminating types in the data (`schema:PoliticalParty` for parties,
  `cv:PublicOrganisation` for the Seimas, `schema:EventSeries` / `schema:Event` for
  sessions / sittings, which are both `eli-dl:Activity`). Views attach **per
  property**: every `ldh:inverseView` of a property shows on every type in its
  `rdfs:range`, so a new link needing its own view needs its own property — never
  reuse one that already carries a view (`dct:isPartOf` carries `:SubUnits`, hence
  session → term is `eli-dl:parliamentary_term`, sitting → session
  `eli-dl:forms_part_of`). Views set `ldh:showWhenEmpty false`, so a view whose query
  finds nothing for a given instance stays hidden. `app/import-ns.sh` (called by `make
  install`) installs it with `ldh admin import ontology --file`, which replaces the
  admin `ontologies/namespace/` document (served at `{base}ns`) and evicts the
  server-side ontology cache.
- **View filter/sort columns**: LDH builds a view's facet pills and its sort
  dropdown from the BGP triples whose **subject is the query's FIRST projected
  variable** and whose **object is a variable** (`ldh:RenderFacets` and
  `$var-predicates` in LDH's `client/block/view.xsl`). Those variables must stay
  **unprojected**: LDH wraps the SELECT into `DESCRIBE *`, so every projected term
  becomes a rendered card/row — hence the "project a single entity type" rule in
  `app/root.ttl`. Consequences for authoring a view query:
  - the focus variable has to be the entity carrying the columns (`?person` =
    `{doc}#this`, never the `dh:Item` document — the attributes hang off `#this`);
  - a column is only a *filter* pill when its predicate is a plain URI (a property
    path still yields a sort option, labelled with the bare variable name);
  - a column triple may sit inside an `OPTIONAL` (LDH collects BGPs at any depth of
    the parsed query), so a column the entities don't all carry needn't filter them
    out — `app/persons.ttl` keeps `foaf:gender`/`ltlod:nominatedBy` optional;
  - column labels come from the `{base}ns` ontology, so every faceted predicate
    needs an `rdfs:label` in `app/ns.ttl`;
  - `ORDER BY` sets the initial sort; a second condition is the tie-breaker. Both
    are re-applied client-side over the (unordered) DESCRIBEd graph;
  - opening a pill makes LDH append a label lookup to the facet-value-count query
    that ARQ cannot index inside a `GRAPH` block (~104 s per pill → 500);
    `files/client.xsl` rewrites it — see the XSLT overrides below. Keep writing
    `GRAPH ?graph` in view queries.
  Person listings — the `persons/` container view and the `:CurrentMembers`,
  `:FormerMembers`, `:NominatedMembers`, `:MembersElectedHere` ontology views —
  therefore project only `?person` and carry `foaf:givenName`/`foaf:familyName`/
  `foaf:gender`/`ltlod:nominatedBy` triples, sorted by family then given name.
- **XSLT overrides** (`files/`): custom Saxon-JS templates that change how LDH
  renders, layered over the stock stylesheets — the linkeddatahub.com pattern.
  Three files mounted over the running image's `ROOT/static` for the
  **end-user app only** (admin untouched), plus one compiled into the SEF only:
  - `files/overrides.xsl` — the **shared** module: suppresses the n-ary
    membership plumbing blocks (`ldh:BlockRow`). Matching is **property-centric via
    `key()`**, never bare `rdf:type`, so a block is hidden only when it is a
    rendered target of the `:Memberships` 1:N view *on this page* — a membership
    whose `org:member` is `key('resources', ac:absolute-path(ldh:request-uri()))`'s
    `foaf:primaryTopic`; an interval/instant that is the object of
    `org:memberDuring` / `time:hasBeginning`|`hasEnd` (`key('predicates-by-object',
    …)`). Imported by **both** client.xsl and layout.xsl so the blocks are omitted
    server-side *and* client-side — server-only would still let CSR re-render them
    (flash); client-only lets the server render them first (flash).
  - `files/client.xsl` — imports `client.xsl` + `overrides.xsl` + `calendar-mode.xsl`.
    It **overrides the stock `ldh:geo-resources-string` global param** (from
    navigation.xsl — the default geo-map modal query) to add
    `FILTER EXISTS { ?resource a cv:AdminUnit ; gsp:asWKT ?wkt }`: the stock query `DESCRIBE *`s
    every `geo:lat/long` resource (~21k, incl. all point-only settlements) → ~21 MB
    → exceeds `MAX_CONTENT_LENGTH` (4 MB) → **502**. The filter keeps only the ~606
    admin units with a WKT boundary → ~3.1 MB (the type is load-bearing: the ~22.5k
    streets carry centreline WKT too, as `dct:Location`). Scoped map
    views (`:SubUnits`, the frontpage counties map) use their own `spin:query` and
    are unaffected, so settlement points stay mappable there. It also adds the
    **client-only** `:Memberships` table tidy (restrict columns to role /
    organization / memberDuring, drop the anchor column, render the `memberDuring`
    cell as the interval's `dct:title` period *text* not a link, and show one image
    per `foaf:depiction` cell). Compiled to the SEF; the view table is
    client-rendered so these needn't run server-side.
    **Two query-rewrite overrides were removed in the 6.3.0 upgrade — LDH shipped
    both.** The `ldh:bgp-value-counts` facet-label lookup (a variable label predicate +
    `FILTER IN`, replacing the alternative path that ARQ scans every graph for inside a
    `GRAPH` block, ~104 s → ~0.1 s per pill) and the `ldh:link-predicates`
    pivot-discovery query (per-direction `GROUP BY` subqueries in a UNION, replacing the
    top-level `DISTINCT` join that walked persons/'s ~4.9M incoming vote quads, 27.7 s →
    8.5 s) are now the stock 6.3.0 queries in `client/query-transforms.xsl`,
    functionally identical (same label predicates; same isliteral/EXISTS outgoing
    filter). Our priority-2 copies both shadowed stock; the pivot one also required a
    `uuid` tunnel param 6.3.0 no longer passes (it self-defaults a `suffix` via
    `ldh:fresh-var-suffix`), which 500'd every view's link-predicate build — seen as
    "The results could not be loaded" with `xsl:param name="uuid" … value is empty` in
    e.g. the geo-map modal. Removing both reverts to stock. After any LDH upgrade, if a
    `make sef` regresses facet pills or pivots, those stock queries are where to look.
  - `files/layout.xsl` — imports base `layout.xsl` + `overrides.xsl`; repoints the
    client bootstrap (`xhtml:Script` → `client-stylesheet`) at our SEF, and
    **replaces the stock `ac:Footer`** with the LTLOD one (own wordmark, dataset
    shortcuts, source attribution, licence; the developer entry points — SPARQL,
    example queries, dataset downloads, `{base}ns` — live there instead of on the
    frontpage). The footer keeps the stock markup contract, since `app.css` styles
    it structurally: `.ldh-footer > .cols` is a `1.4fr repeat(4, 1fr)` grid, so
    exactly one `.brand-col` plus FOUR `.col` children, each a `.ftitle` followed
    by bare `<a>`s, then `.legal` with two space-between spans. Only the wordmark
    `.mark` deviates — restyled inline to the Lithuanian tricolour, class-supplied
    geometry kept. Footer-only because `ac:Footer` is applied ONCE server-side
    (LDH `layout.xsl`) and never re-rendered by client.xsl — so it belongs here,
    not in `overrides.xsl`, and needs no SEF rebuild. Likewise it overrides the
    header wordmark (`ldh:Brand`) with the same tricolour `.mark`; the header text is
    the dataspace `dct:title` in `config/dataspaces*.trig` — keep it `linkeddata.lt`,
    matching the footer wordmark. And it extends `xhtml:Meta` with the **social-preview
    image**: stock LDH emits `og:image` only from the page *document*'s `ac:image`, which
    ETL docs never have, so it falls back to the `foaf:primaryTopic`'s image (Commons
    SVGs get `?width=630` → PNG thumbnail; unfurlers don't render SVG), else the
    `files/og-image.png` card (1200×630, mounted at `static/lt/linkeddata/og-image.png`;
    regenerate from `files/og-image.html`, see its header comment). Mounted at the end-user app's
    `ac:stylesheet` target `static/xsl/layout.xsl`; imports `overrides.xsl` from
    `static/xsl/` (its own dir).
    **Declare `xmlns="http://www.w3.org/1999/xhtml"` on `xsl:stylesheet`** whenever
    this file emits literal result elements: LDH's own layout.xsl declares it, so
    its bare `<div>`s are XHTML; without it ours land in no namespace and the
    serialiser emits a stray `xmlns=""` on the block (HTML parsers ignore it, but
    namespace-sensitive XPath/XSLT matching on `xhtml:*` then misses those nodes).
  - `files/calendar-mode.xsl` — imported by `client.xsl` (client-only, in the SEF,
    not mounted): **`ltlod:CalendarMode`, a generic view layout mode** that draws a
    view's results as Monday-first month grids, each result on the date of the
    view's ORDER BY predicate (else its first `xsd:date`/`dateTime`); one month →
    a full-size grid with items, several → compact year-style grids. Calendar days
    themselves link their cell and show their holidays. It appears in every view's
    mode switcher (`ac:mode ltlod:CalendarMode` makes it a view's default, as on
    `:CalendarDays`, the month/year page view). LDH's mode list is closed, so the
    wiring redeclares `$ldh:class-modes` / `$ldh:mode-icons`, wraps the switcher
    items and the switcher click with `xsl:next-match`, and **copies three named
    templates from the pinned image's `client/block/view.xsl`** — `ldh:ViewModeSwitcher`,
    `ldh:ViewModeChoice`, `ldh:RenderView` — each with one marked `LTLOD:` change
    (in `RenderView`: the request goes out unpaged, ≤ 1000, **in calendar mode only**;
    the cached query keeps its paging). **Re-sync those three on every LDH image
    upgrade** (diff against the image's `view.xsl`, not `../LinkedDataHub` — they
    can differ). Upstreaming plan: `docs/calendar-view-mode.md`.
  Wiring: `make sef` c14n's `client.xsl`+`overrides.xsl`+`calendar-mode.xsl` (`SEF_EXTRA`) and compiles the SEF
  against the pinned image's `static/` tree; `docker-compose.yml` bind-mounts the
  four files (`layout.xsl`, `overrides.xsl` under `static/xsl/`; `client.xsl`,
  `client.xsl.sef.json` under `static/lt/linkeddata/xsl/`). Rebuild the SEF + recreate
  the container after editing any of them — `docker compose restart linkeddatahub`
  does NOT pick up an edited mount (it keeps serving the stylesheet compiled at the
  previous start); `docker compose up -d --force-recreate linkeddatahub` does, and
  then restart `nginx`/varnish per the 502 gotcha below. The `:Memberships` table
  replaces the suppressed blocks; it needs a readable period, so `persons.rq` puts a `dct:title`
  (e.g. `"2024-11-14 – dabar"`) on each `time:Interval` — `ldh:View`/`ac:TableMode`
  is DESCRIBE-based, so date literals can't be view columns; the interval's
  `dct:title` surfaces in the `org:memberDuring` cell via object-label resolution.
- **Data stories** (`app/stories/{slug}.ttl`, one `schema:Article` document each, listed by `stories/`):
  XHTML text with `ldh:ResultSetChart`s whose queries are **pinned** to the period the text describes
  (a reporting year, a term, a contract-date window), so the figures quoted stay true after reloads;
  a source that cannot be pinned (Sodra's `employment/` holds only each employer's latest month, replaced
  on every harvest) is named with its month in the text instead. Stories over opt-in bulk datasets
  (votes/bills, the full JAR, contracts, Sodra) render empty tables where those are not loaded;
  every link in the text is checked to resolve before merging. The frontpage promotes the latest
  story in a hand-written hero block (`<#story-hero>` in `app/root.ttl`, LDH's own `.ldh-hero` /
  `.eyebrow` / `.lede` classes, which the platform CSS themes but no stock template emits; a button
  is the full stock class set `ac-btn in-primary ap-solid sz-md` — the intent and size classes carry
  the fill and padding, so `ac-btn ap-solid` alone renders as plain text) — swap
  its headline, finding and link when a new story lands, and keep the story's lead table as a
  frontpage block only while it is the lead.
- **Vocabulary cascade**: W3C specs first → domain-specific third-party vocabs
  (EU SEMIC, OP authority tables, FOAF) → schema.org as general fallback → custom
  (`http://linkeddata.lt/ns#`) last. Rationale per domain: `etl/ONTOLOGY-NOTES.md`.
- **Change over time**: n-ary `org:Membership` + `org:memberDuring` → `time:Interval`
  (W3C Time). No reification, no RDF-star. Current state = interval without `time:hasEnd`.
- **Docs in Lithuanian** (README, EXAMPLES.md); code, code comments and CLAUDE.md
  in English. Python is uv-managed (`etl/tools/`).
- Outputs live in `datasets/current/`, which is **not in git**: it is published as the data
  release (see Commands; `make/data-release.sh fetch` to get it). Until 2026-12-01 the small
  outputs were committed and only the bulk ones gitignored; per-domain notes elsewhere in this
  file that call an output "committed" or "gitignored bulk" describe that former size split — all
  of them are now release-only. What IS committed are the hand-curated inputs (`etl/*/data/*.csv`,
  `wikidata-alignments.csv`, `holidays.csv`, `vmi-fr0001.json`), mappings, shapes and the app.
- **Temporal relationships link to the calendar (ETL rule)**: every date in ETL
  output is a link to a calendar document *as well as* a literal. Days are
  `calendar/{yyyy}/{mm}/{dd}/#this` (plus month/year docs, `time:intervalIn`),
  generated offline by `etl/calendar/` from 1977-01-01 (the earliest JAR registration) to
  the end of next year.
  When a mapping emits a date:
  - **an event on a day** (sitting, vote): `?entity dct:temporal ?day` on the
    entity itself;
  - **a period** (term, session, membership, any validity span): a
    `time:Interval` (`time:hasTime` / `org:memberDuring`) with `time:hasBeginning` /
    `time:hasEnd` → `time:Instant` (`time:inXSDDate`), and each instant gets
    `?instant dct:temporal ?day` — never link the entity straight to its start/end
    day, which would erase the begin/end distinction. If the source has the period
    only as literals on the entity (ELI-DL `activity_start_date`), add the interval
    beside them (as sessions.rq does);
  - **mint `?day` from the date, no lookup**: `IF(BOUND(?date), uri(concat(str($base),
    "calendar/", REPLACE(STR(?date), "-", "/"), "/#this")), ?undef)`, bound after
    the OPTIONALs, in the same guard as the date;
  - **keep the literal** (`eli-dl:activity_date`, `time:inXSDDate`, …): views sort
    and range queries need it;
  - **make it visible**: add an `ldh:inverseView` on `dct:temporal` in
    `app/ns.ttl` whose query reaches the entity (through the instant for periods;
    `ldh:showWhenEmpty false`) and extend `dct:temporal`'s `rdfs:domain`;
  - **validate**: a `dct:temporal` property shape (IRI, path pattern
    `/calendar/[0-9]{4}/[0-9]{2}/[0-9]{2}/#this$`) in the domain's SHACL, then the
    dangling check against calendar.trig's `foaf:primaryTopic`s (must be 0) and a
    day page in the browser;
  - **dates before the calendar start** (1977-01-01, set by the earliest JAR
    registration 1977-11-11) would dangle: extend the calendar range in
    `calendar.rq` first (start date + the weekday offset), never drop the link.
  Linked now: sittings, votes, agenda items, bill registrations, election rounds, campaign donations and expenses, procurement contracts, lobbying declarations, lobbyist registrations, EU-funding contract starts, land-acquisition applications and NŽT
  decisions (event; a
  contract's expiry date is left out — it reaches 2055, past the calendar); terms,
  sessions, Seimas seats, unit positions, parliamentary groups, public offices —
  `etl/officials/`, legal-entity registration / deregistration, PINREG ties, insolvency proceedings
  (start → end instants); tax arrears
  snapshots (day); declarations, the
  natural-person land totals, taxes paid per year and public-sector invoice aggregates (years). Not yet:
  admin-unit validity. Days that were public holidays carry
  `dct:type` → `taxonomies/holidays/{slug}/#this`, matched in `calendar.rq` from
  `etl/calendar/data/holidays.csv` (rules: fixed date / Easter + offset, Easter
  computed in SPARQL / first Sunday of a month; per-row validity by the acts'
  effective dates — add a row, never edit history away, when the law changes).

## Gotchas

- **LDH's top-level stylesheet params and variables carry the `ldh:` prefix** (6.2):
  an override must use the prefixed name (`ldh:geo-resources-string` in
  `files/client.xsl`, declared in LDH's `client/navigation.xsl`). An override of the
  old unprefixed name still compiles and is **silently ignored** — the stock value wins
  (for the geo-map query that means the 21 MB response and the 502 again). After an
  LDH upgrade, grep `files/*.xsl` for every global `xsl:param` that overrides a stock
  one and check its name against the LDH stylesheets.
- **`$ldt:base` no longer exists in LDH** — use `lds:base()` (`xs:anyURI`, the dataspace base) in
  `files/layout.xsl` and `files/client.xsl`. LinkedDataHub `ffc28c0f4` and Web-Client `d7cac4638`
  (2026-09-12) removed the param with no back-compat shim, so an app stylesheet still referencing it
  fails to compile (`XPST0008` -> "Too many errors") and EVERY end-user page 500s. `xmlns:lds` must
  be declared on the stylesheet. Both stylesheet trees define `lds:base()`, so the same call works
  server-side (`server.xsl`) and client-side (`client/functions.xsl`).
- **BINDs inside OPTIONAL are evaluated bottom-up**: a BIND referencing an outer
  variable (e.g. `?graph`) silently unbinds and drops triples. Keep only triple
  patterns inside OPTIONAL; do URI construction after it, guarded with
  `IF(BOUND(…), …, ?undef)` (see `etl/seimas/mappings/persons.rq`).
- **An exported `JENA_HOME` beats `etl/config.mk`**: it pins 5.6.0 with `?=`, so a
  shell that exports `JENA_HOME` (e.g. a 6.x install) silently overrides it and the
  quad CONSTRUCT fails. Run the ETL with `JENA_HOME=…/apache-jena-5.6.0 make …`.
- **CSV2RDF must run via docker** — the local jar (`../CSV2RDF/target`) NPEs on
  modern JDKs (tested Java 25).
- **Jena `shacl validate` ignores TriG named graphs** (validates the empty
  default graph → trivially conforms) and **always exits 0** — `etl/lib/shacl.sh`
  flattens with `riot --merge` first and parses the `--text` report. Shapes must
  stay host-agnostic (path-suffix `sh:pattern`s, never the base host).
- Quad `CONSTRUCT { GRAPH … }` is an ARQ extension — works in `arq` CLI (its
  default syntax) and LinkedDataHub, not in strict SPARQL 1.1 engines.
- **Cross-graph queries use standard `GRAPH` patterns, never `FROM
  <urn:x-arq:UnionGraph>`** (Fuseki/ARQ-specific). One `GRAPH ?xGraph {…}` block per
  *document*: an entity doc holds `#this` and all its `#fragment`s (a person's
  memberships, intervals, instants, portraits; a declaration's amounts; a term's
  interval), and joins happen across blocks. Consequences:
  - a property path that crosses documents can't sit inside one block — split it into
    hops (`dct:isPartOf+` settlement → county is a UNION of the 2- and 3-hop chains,
    see `app/admin-units.ttl`);
  - a block is evaluated on its own, so a `BIND`/`FILTER EXISTS` inside it can't see a
    variable bound outside it (it silently matches everything) — put such tests after
    the block, with the GRAPH inside the EXISTS (`app/stories/seimo-turtas-2024.ttl`
    votes query);
  - no alternative path (`a|b`) with an unbound subject inside a block (see the
    facet-pill note) — use `?p` + `FILTER(?p IN (…))`.
  App chart and view queries (`app/*.ttl`) and `queries/*.rq` follow this.
- **Avoid per-row `FILTER NOT EXISTS` over the full dataset** in ad-hoc integrity
  checks — quadratic, hangs for ~40 min on ~800k quads. Dump both URI sets with
  two SELECTs and `comm -23` instead.
- **Never recover a value by string-manipulating an IRI** — no
  `REPLACE(STR(?x), …)` / `STRAFTER`/`STRBEFORE`/`SUBSTR(STR(?x), …)` to pull a code or
  label out of a resource URI. The path structure of an IRI is not data; read the value
  from a triple instead: a concept's code is `skos:notation`, its label `skos:prefLabel`
  (filter `lang`), a legal entity's code `dct:identifier`. String ops on genuine *literals*
  (`dct:title`, labels) are fine — the rule is only about IRIs. Matching a *specific known*
  resource base-agnostically with `FILTER(STRENDS(STR(?x), "/…/slug/#this"))` is a separate,
  accepted idiom (the committed TriG is base-relative, so a bare absolute IRI would not match):
  it selects a resource, it does not extract a value from one.
- `arq` CONSTRUCT output ordering is nondeterministic across runs → large git
  diffs with no real changes. Compare with `riot --output=nquads | sort` when in doubt.
- Spinta (get.data.gov.lt) is pre-alpha: model paths can drift; fetch scripts
  fail on unknown properties (HTTP 400) by design. Its `:format/rdf` output is
  nonstandard RDF/XML — always pull CSV instead.
- Seimas API params: `kadencijos_id` (not `p_kade_id`); position rows may reference
  units absent from current feeds (dissolved commissions, the Board) — org-units
  mapping derives those from the members feed.
- **Switching `BASE` auto-invalidates static-CSV taxonomies** via the
  `cache/.base` stamp in `etl/taxonomies/Makefile` (normalize outputs embed
  the base URI; fetched domains are immune — fetch is FORCE'd). Note `make
  clean` alone does NOT force the rebuild: missing `cache/*.nt` are
  intermediate files, which make skips when the `.trig` looks up to date.
- **`make load` bypasses LDH's HTTP API**: it runs `tdb2.tdbloader` directly against
  the end-user TDB2 store via the one-off `tdb-loader` compose service (the
  `atomgraph/fuseki` image bundles the full Jena CLI inside the fuseki-server jar).
  Because the committed TriG is base-relative, the service first resolves it against
  `BASE_URI` (from `.env`, passed as `-e BASE_URI=…`) with `riotcmd.riot --base=…
  --output=nquads`, then loads the N-Quads (tdb2.tdbloader has no `--base`).
  Load is append-only — clean rebuild: `make down && rm -rf fuseki/end-user &&
  make up && make load`. It stops fuseki first — one server now holds both roles, so
  the admin store goes down with it — and removes the stale `tdb.lock` (lock PIDs are
  container-relative), then restarts the Varnish caches.
- **`docker-compose.yml` is a verbatim mirror of `../LinkedDataHub/docker-compose.yml`**
  — a byte-identical copy, so `diff ../LinkedDataHub/docker-compose.yml docker-compose.yml`
  prints nothing. Every LTLOD-specific delta lives in the **committed**
  `docker-compose.override.yml` (compose auto-merges it), the `image:` lines that stand
  in for the base's `build:` included — this repo has no Dockerfile:
  `linkeddatahub` and `sef-compiler` images, `TZ="Europe/Vilnius"`,
  `ENABLE_WEBID_SIGNUP=false`, the `openai_api_key` secret + `OPENAI_API_KEY_FILE` for
  the `web-algebra` assistant (as in LDH's own override), and the
  `tdb-loader` bulk-load service (`profiles: [ load ]`, so `make up` skips it and `make
  load` starts it via `docker compose run`). The assistant is **opt-in** (LDH 6.2.1): the
  base puts `web-algebra` under the `assistant` profile, so it runs only with
  `COMPOSE_PROFILES=assistant` in `.env` (LDH reads the variable too and offers the
  assistant in the UI only then); it then needs a model key in `secrets/anthropic_api_key.txt` or
  `secrets/openai_api_key.txt`, which `make secrets` creates empty (LDH 6.8.0). Re-sync from upstream by re-copying LDH's
  file — no LTLOD edit touches the base. The base's `class-stats` service (LDH 6.7.0: counts each
  changed store's classes for `/.well-known/void` before fuseki opens it, so it also recounts after
  `make load`) runs its script and query from the `fuseki` image (the base mounts nothing
  from the platform's source tree), which the override names. Since LDH 6.8.0 the counts are files:
  one beside each dataset (`fuseki/<dataset>/class-stats.ttl`), published to `./statistics`, which
  the platform reads; `make/update-data.sh` counts a new store before the swap with the same script. The `linkeddatahub`, `sef-compiler`,
  `fuseki` and `class-stats` images are
  **pinned** (`docker-compose.override.yml`, currently `:6.8.0`), so the deployment moves
  between LDH releases deliberately, not on every pull. `make sef` compiles against the
  pinned image's `static/` tree, so when bumping the pin, re-run `make sef`, **commit the
  refreshed `files/client.xsl.sef.json`** (it is committed, so `git pull` ships it to prod)
  and recreate the container — otherwise the client SEF is stale against the new image.
- **Prod layers `docker-compose.prod.yml` on top** (`.env_prod`'s `COMPOSE_FILE`, copied to the host's
  `.env`): the nginx stub behind nginx-shared, memory limits, the prod dataspaces, and **the log level** —
  it remounts `config/prod.log4j.properties` (`rootLogger=ERROR`) over the base's `dev.log4j.properties`
  (`DEBUG`, with Apache HttpClient's `wire` logger echoing every byte of every backend response). Without
  that mount prod ran at DEBUG and one container's json log grew to 108 GB in three weeks, filling the
  host's disk (2026-11-15). The override also caps every service's json-file log (`x-logging`, 5 × 50 MB),
  locally and in prod. The same prod/dev split as the Homepage (linkeddatahub.com) and KGDN deployments.
- **The `Makefile` is LDH's canonical deployment Makefile, byte-identical to
  `../LinkedDataHub/Makefile`** (`up`, `down`, `secrets`, `cert`, `sef`, `public`,
  `load`, `drop`, …) — never edit it; re-sync with `cp ../LinkedDataHub/Makefile .`.
  LTLOD settings live in `make/config.mk` (e.g. `LOAD_STAGING`), its own targets
  (`install`) in `make/local.mk`.
- **The published TriG is base-RELATIVE with no `@base`** (base-agnostic: one dataset
  serves any deployment base). RDF stores only absolute IRIs, so the base must be
  reapplied on EVERY read — always pass `--base` to `riot`/`arq`/`shacl`
  (`riot --base=$BASE …`) or relative IRIs resolve to `file://…` garbage. The write
  path (`etl/lib/relativize.sh`) uses riot's STREAMING trig writer (`--output`, which
  relativizes against a prepended `@base`; `--formatted` does NOT) and strips the base
  header. Only base-internal IRIs relativize; external URIs (Wikidata, Commons, lrs.lt,
  EU tables, schema.org, mailto/tel) stay absolute. Round-trip proof:
  `riot --base=$BASE --output=nquads file.trig | sort` is base-independent.
- **Admin-unit coordinates live in `*-geo.trig`** (`ltlod-geo`, from the AR spatial
  `gra*` models), merged on load like `alignments.trig` — the committed level
  `*.trig` carry no geo. LDH map mode (`ac:MapMode`) plots `geo:lat`+`geo:long`
  (WGS84 point marker) and/or `gsp:asWKT` (GeoSPARQL polygon). **⚠ EPSG:3346 (LKS-94)
  axis order is (Northing, Easting)**: the source WKT stores the ~6·10⁶ northing
  first, ~3–6·10⁵ easting second, so `ltlod-geo` feeds pyproj `(easting, northing)`
  under `always_xy=True` → `(lon, lat)`. Every point is bounds-checked against
  Lithuania's bbox — a swapped axis lands far outside and aborts. Sanity check:
  Vilnius ≈ lat 54.6–54.7, lon 25.2–25.3.
- **Geometries are `gsp:asWKT` on `#this`, simplified, coarse levels + streets**
  (`ltlod-geo --simplify <metres>`, set per level in `admin-units/Makefile`). The WKT
  must be **bare WGS84 lon-lat** (no leading `<crs>` URI — OpenLayers' `ol.format.WKT`
  can't parse one) typed `http://www.opengis.net/ont/geosparql#wktLiteral`; put it
  directly on `#this` (not a `geo:hasGeometry` node) so the map feature id is the unit
  URI. LDH does **no** client-side simplification (raw polygons are ~160 MB), hence
  Douglas–Peucker in ETL. No LTLOD XSL change needed — `map.xsl` ships via the
  imported stock `client.xsl`; the committed coarse `*-geo.trig` hold points + WKT,
  settlements stay point-only. Streets get centreline `LINESTRING`s (gitignored
  `streets-geo.trig`, `ltlod-geo --container streets/`) from `gragatve/GraGatve`,
  whose own `gat_kodas` is a code space disjoint from the register's — no crosswalk is
  published, so `ltlod-streetkeys` re-keys it by joining on (settlement `gyv_kodas`,
  "name abbr.") against current `gatve/Gatve` rows (22 543 of 22 547 match uniquely;
  ambiguous keys are skipped, never guessed). ~⅓ of register streets have no centreline.
- **Fuseki ports are never published to the host** — query via
  `https://localhost:4443/sparql` or from inside the network:
  `docker compose exec linkeddatahub curl http://varnish-end-user/ds/`.
- **LDH strips client-sent `sioc:has_parent`/`sioc:has_container` on PUT** and
  manages the hierarchy itself (re-adds `sioc:has_parent` for `dh:Container`,
  adds `dh:Item` + `sioc:has_container` otherwise, plus `dct:created`/
  `acl:owner`) — never put sioc triples in `app/*.ttl`. `make install` is
  idempotent: PUT replaces the whole named graph.
- **Public read access is hierarchy-based**: both `make public` and `make install` run
  `ldh admin make-public` through LDH's HTTP API, granting `acl:Read` with
  `acl:accessTo` + `acl:default` on the root (plus `nfo:FileDataObject` for uploads).
  `acl:default` reaches a document only through the `sioc:has_container`/`sioc:has_parent`
  in its own graph, so ETL documents are public because their mappings link each one
  to its container, and the containers chain up to the root. A document without
  that containment is reached by no grant and answers 403.
- `COMPOSE_PROJECT_NAME=ltlod` isolates container/volume names from other local
  LDH stacks, but ports 81/4443/5443 still clash — one stack at a time.
- **502 on all public endpoints after restarting backend containers** (fuseki,
  varnish): nginx resolves upstream container IPs at startup — restart nginx
  too. `fuseki` runs with `-XX:+ExitOnOutOfMemoryError` and `restart: on-failure`,
  so a heap-exhausting query (or a Docker OOM kill, exit 137) restarts it within
  seconds — after which nginx needs that restart.
- **External `/sparql` is rate-limited by nginx** (LDH 6.2, `NGINX_SPARQL_RATE`
  default `2r/s` burst 10, `NGINX_SPARQL_CONN_PER_CLIENT` 2,
  `NGINX_SPARQL_CONN_TOTAL` 8; set them in `.env`), answering `429` beyond that.
  Keyed on `$remote_addr`, and RFC 1918 addresses are exempt — LDH's own calls, but
  also every browser request on the local stack (Docker Desktop's gateway address is
  private), so local testing never sees a 429. Bulk querying goes through
  `queries/run.sh` on the TriG, not the endpoint.

## Verification

After changing a mapping: rebuild the domain, check the reported graph count
against source counts (10 counties / 60 municipalities / 584 elderships / 831 persons
who held a Seimas seat since 1990 — 148 in the current term, its sitting members'
term counts matching the feed's `kadencijų_skaičius`),
and the Seimas calendar (10 terms / 131 sessions / 4 771 plenary sittings since 1990,
195 in term 10; 4 scheduled sittings have no date — every dated one carries `dct:temporal`; the calendar: 19 290 documents
for 1977–2027 (51 years / 612 months / 18 627 days), 16 public holidays, 16 holiday days in 2026; opt-in votes for term 10: 5 633 votes —
3 639 open / 1 776 consensus / 191 alternative / 55 secret — with ~336k individual choices; opt-in bills
for term 10 (2026-10-13 feeds): 4 766 agenda items (4 770 listings, grouped items counted once), 2 086
bills of which 799 member-initiated, 9 stages, every agenda/bill/vote link resolving; opt-in videos (2026-10-25 channel listing,
13 005 videos): 1 058 plenary recordings -> 1 047 sittings 2016–2026 (1 036 by day + number, the rest by
the day's only morning/evening sitting), 35 undated titles unlinked; declarations
from the 2026-10-19 VMI harvest: 84 queries / 2 761 published rows -> 2 213 declarations of 455
persons (1 953 of 360 without the officials), 23 asset categories, amounts LTL for reporting years
<= 2014 (1 533) and EUR since (9 649), group-506 unmatched rows only for declarants absent from persons/ plus Mažylis 2025, 548 unmatched rows
in all — 320 of them vice-ministers (group 519, no source); officials: 350 persons (162 reusing a
Seimas person, 188 new) with 492 offices since 1990-03-11 — 7 President, 263 Government, 134 mayor,
88 MEP; elections: 2 elections
(2020, 2024) / 142 constituency contests / 273 contest rounds / 1 719 candidate results, 678 resolved to
persons/ (2 namesakes of dead members refused by the lifetime guard) — every winner, else the build fails — / 2 272 party-list results / 140 boundaries, the diaspora
constituency Nr. 71 has none; campaign finance from the 2026-10-20 VRK harvest, Seimas campaigns: 1 883
participants of 15 campaigns (5 general elections 2008–2024 + by-elections) — 98 → parties/, 1 616 VRK
candidates, 725 → persons/, 485 → election-results/ (the VRK candidate id = the ArcGIS photo id, 1 719/1 719),
1 368 nominating parties; 5 492 legal-person income rows, 25 641 natural-person rows → 3 741 totals;
32 269 legal-person expenses (gitignored campaign-expenses.trig, ~21 MB), 2 818 natural-person rows →
1 008 totals; only legal-entities/ links dangle — 2 491, all but 7 resolved by the full JAR of #59; legal entities (JAR, 2026-10-20): 547 382 = 6 028 institutions (forms 580/680/950) + 541 354
in entities.trig, 314 788 deregistered, 217 987 of 229 645 registered offices resolved
(building or premises → building), 0 dangling links; facilities:
10 032 education institutions (of 10 034 ŠVIS rows — 2 nameless one-week records dropped; 5 767
active, every active one with WGS84 coordinates), 4 130 health-care institutions (one licence row
with an 11-digit code skipped) with 8 332 activity sites, 26 058 KVR heritage objects (only 37
without a municipality); their legal-entity links resolve only for the budget-institution subset
until the full JAR is loaded; procurement for the
12 months to 2026-10-19: 55 663 contracts >= 10 000 EUR (amendments excluded — 12 059 more rows that
restate the whole value), every one with a buyer and a contractor; 2 077 of 2 801 distinct buyers and
98 of 9 325 contractors resolve in legal-entities/ — the rest dangle until the full JAR is loaded;
0 dangling calendar days; VTEK from the
2026-10-21 harvest: 427 lobbyists (422 listed + 5 UNLISTED stubs; 230 with a JAR code, 5 natural ones
-> persons/), 2 271 lobbying declarations (1 833 transparency + 438 influence; 388 cite 181 Seimas bills;
3 103 contacts, 1 076 -> persons/ (1 015 name-and-office, 59 exact-name, 2 alias), 2 509 -> an institution),
PINREG complete: 244 of 244 declarations (229 declarants -> persons/: 223 name-and-office,
5 exact-name, 1 alias), 865 ties incl. workplaces (596 legal-entity ties); 64 VTEK person matches to review;
declarants matched 2 005 name-and-office / 195 exact-name / 13 alias; VRK candidate results
439 / 232 / 7; 13 officials' offices attributed to a Seimas person by exact-name; Seimas persons
aligned to Wikidata: 758 of 831 (73 unmatched in `cache/unmatched-persons.csv`), 148 with a death date; legal-entities/ links dangle until the full JAR
is loaded, bills/ links until `make -C etl/seimas bills`; NŽT land acquisitions
(2026-10-20 feed): 139 711 applications -> 17 842 legal-entity application documents (applicant
checks: 15 387 atitinka / 14 neaisku / 96 neatitinka / 1 370 nepatikrinama / 245 nerasta-registre /
730 be-kodo; 3 dates outside the calendar dropped) and 121 869 natural-person applications counted
into 447 municipality-year-purpose cells (3 117 without municipality or date, 40 in cells under 3
suppressed), every municipality, day and concept link resolving), then run the link-integrity
pattern from `queries/` (referenced `#this` targets
vs `foaf:primaryTopic` set — must be 0 dangling) and eyeball one entity graph.
Sodra (`employment/`, 2026-10-20 harvest, 12 months to 2026-08): employers.trig = 114 316
employer graphs (1.89M quads, 125 MB, ~1.5 min), 104 188 of them with reference month 2026-08;
27 504 `Nenustatyta` rows have no municipality; employment-wage-by-municipality.rq → 60
municipalities, Vilnius city top (2026-08: 2 662 EUR, 12 770 employers, 497 732 insured).
With SODRA_CUBE=1 the overlay adds 12 chunks (1 254 110 monthly observations, ~710 MB, ~5 min). `ltlod:employer` links into `legal-entities/` dangle for every non-budget-institution
employer until the full JAR register is loaded — expected, not an error.
Taxes (`taxes/`, 2026-10-25 feeds, default 5-year window 2022–2026): taxpayers.trig = 178 177
taxpayer graphs (one per legal entity, the union of the two VMI feeds; ~123 MB), of which
30 764 carry the arrears snapshot (30 474 with a published nepriemoka amount, the rest zero);
taxes-paid.trig = 620 689 (entity, year) observations (~45 MB) for 175 198 distinct entities.
Every calendar day/year and municipality link resolves; `ltlod:taxpayer` links into
`legal-entities/` dangle for every non-budget-institution until the full JAR register is loaded
— expected. Only dataset.trig is committed; both bulk files are gitignored.
Insolvency (`insolvency-cases/`, 2026-10-25 AVNT feeds): proceedings.trig = 6 412 proceedings
(6 254 bankruptcy, 158 restructuring; 834 intentional — 211 enriched from the bankruptcy
reports, 624 older intentional bankruptcies added from the tyčiniai list), from 5 937 + 170 +
835 source rows (2 no-code rows skipped, leading-zero `veiklos_kodas` duplicates collapsed). All
6 412 graphs validate, SHACL conforms, no blank nodes; 2 244 distinct calendar days and all 60
municipalities resolve with 0 dangling (9 rows under the defunct Marijampolė-district code 2651
get no refArea). `ltlod:insolvent` links into `legal-entities/` dangle for every
non-budget-institution until the full JAR register is loaded — expected. Committed output.
EU funds (`eu-funds/`, 2026-10-25 finmin feeds): contracts.trig = 25 978 EU-funding contracts
(3 dropped with no beneficiary code), of which 685 carry a formal project code with EU / total /
decided amounts (805 ConFinSource EU-amount rows); 1 820 project-partner links. All 25 978 graphs
validate, SHACL conforms, no blank nodes; 1 650 distinct start days and all 60 municipalities
resolve with 0 dangling. `ltlod:beneficiary`/`ltlod:fundingPartner` links into `legal-entities/`
dangle until the full JAR register is loaded — expected. Gitignored bulk output (~29 MB).
Repayments and irregularities are not modelled: their `project_hash`/`project_hash_id` keys hash
an unpublished internal SFMIS id — tested against every published id (code, `_id`, `project_id`,
`Contract._id`) under md5/sha*/crc/blake, salted, prefix/suffix, 0 matches. 2021-2027 not on Spinta.
Public spending (`public-spending/`, 2026-10-25 NBFC feeds, opt-in): from 14 438 763 invoices
(Saskaitos) ⋈ 32 244 372 party rows (SaskaituSalys), streamed into SQLite and aggregated,
aggregates.trig = 432 570 (buyer, supplier, year) documents at the default MIN_TOTAL=1000 EUR
floor (the full set is ~3.9M; 63 % are zero-total credit-note/VAT pairs). The join is
`SaskaituSalys.sf_id` = `Saskaitos.sf_id` normalized to an `LT` prefix; years restricted to the
calendar's 1977-2027 (28 malformed-date rows dropped). riot validates, 0 blank nodes, 0 dangling
calendar years; `ltlod:spendingBuyer`/`ltlod:spendingSupplier` links into `legal-entities/` dangle
until the full JAR register is loaded — expected. Gitignored bulk output (~418 MB); NOT in `make
all` (the ~46M-row fetch is ~40-90 min). SHACL is not run over all 432k graphs by default (not in
CI, like other bulk outputs).
`python3 queries/render-examples.py` re-runs all example queries end-to-end.
Name-based person links, audited 2026-10-21 (`make -C etl/audit score` over the 400-link sample in
`etl/audit/reviews/`, verdicts filled; 0 wrong in 50 means precision >= 92.9 %; the `links` column is the
population after the fixes below, `reviewed` the sample as drawn before them):

| link type | method | links | reviewed | wrong | unsure | precision | 95 % interval |
|---|---|---:|---:|---:|---:|---:|---|
| lobbying-contacts | exact-name | 59 | 50 | 0 | 0 | 100.0% | 92.9% – 100.0% |
| lobbying-contacts | name-and-office | 1015 | 50 | 0 | 0 | 100.0% | 92.9% – 100.0% |
| lobbyists | exact-name | 5 | 5 | 0 | 1 | 100.0% | 51.0% – 100.0% |
| officials-offices | exact-name | 13 | 19 | 0 | 0 | 100.0% | 83.2% – 100.0% |
| pinreg-declarants | exact-name | 5 | 6 | 0 | 0 | 100.0% | 61.0% – 100.0% |
| pinreg-declarants | name-and-office | 223 | 50 | 0 | 0 | 100.0% | 92.9% – 100.0% |
| vmi-declarants | alias | 13 | 13 | 0 | 0 | 100.0% | 77.2% – 100.0% |
| vmi-declarants | exact-name | 195 | 50 | 0 | 0 | 100.0% | 92.9% – 100.0% |
| vmi-declarants | name-and-office | 2005 | 50 | 0 | 0 | 100.0% | 92.9% – 100.0% |
| vrk-candidates | alias | 7 | 7 | 0 | 0 | 100.0% | 64.6% – 100.0% |
| vrk-candidates | exact-name | 232 | 50 | 1 | 0 | 98.0% | 89.5% – 99.6% |
| vrk-candidates | name-and-office | 439 | 50 | 0 | 0 | 100.0% | 92.9% – 100.0% |

The one wrong link: the 2020 LSDDP candidate "Jonas KUBILIUS" -> `persons/122/`, the mathematician
(Seimas 1992–1996, died 2011) — `exact-name` has no date check against a person's lifetime or last
seat, so a candidate can match a long-dead namesake. The audit also surfaced a duplicate person:
the officials pipeline minted `persons/Q1282407/` "Jaroslav Narkevič" beside the Seimas
`persons/12253/` "Jaroslaw Narkiewicz" (the feed's Polish spelling), so his PINREG declaration and a
lobbying contact link to the duplicate. Both were fixed after the audit (the curated Wikidata alignment + aliases for the Polish
spelling; the lifetime guard above, which also refused a second unsampled link: the Greens' 2020
candidate "Algirdas GRICIUS" -> the member who died in 2013) — the committed review files keep
the links as sampled.
SHACL shapes describe *current* data — if `make` fails the shapes check after a
mapping change, update `etl/shapes/<domain>.ttl` in the same commit.
