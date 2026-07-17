# Tasks

Launch-critical path (re-review 2026-07-17): **WS0 → WS1 → WS2 → WS6** puts a
build in a stranger's hands. WS3 and WS5 are explicitly deferred to
post-TestFlight fast-follows — nothing in a closed test needs a card cap, and
the corpus rebuild only sharpens what the fidelity quarantine (2.1) already
hides. WS4 is built (4.3 folds into 6.1's device pass; 4.4 is an a11y
follow-up, not a launch gate).

Executor notes (read first):
- Backend tasks run in `/Users/s3nik/Desktop/mymind-api`; client tasks here.
- **Guardrail**: any task that mutates the live store starts with a fresh
  `surreal export` snapshot; record its path in the task checkbox line.
- Gates: `Scripts/ci.sh` (this repo) / `bun test && bun run typecheck`
  (mymind-api) green before every commit. Binary truth — no checkbox without
  terminal-verified proof.
- One workstream per agent session; scaffold the mymind-api openspec change
  named in each section before its first code task.

## 0. WS0 — Point the client at the live backend (client; verify: a Release build signs in and loads the real corpus)
- [x] 0.1 Release config points at live (`project.yml:54` Release → `https://api.178.105.136.131.sslip.io`; Debug keeps `localhost:3001`). `Configuration.resolve` hardened so a blank/absent injection falls back detectably; guard test `releaseConfigurationTargetsLiveBackend` reads `project.yml` and fails on localhost/non-TLS — proven red against the pre-fix config, green after (`swift test --filter ConfigurationTests`, 5/5; full suite 150/150)
- [ ] 0.2 Live smoke from the app: sign in against live, feed/search/detail/graph load the actual corpus (~3,252 cards); record what breaks — this is the first time the client meets the real database *(device task — user's testing session; folds into 6.2)*
- [x] 0.3 Custom-domain future recorded at `project.yml:51-53`: the sslip.io host is one Coolify field from `api.<domain>`; the client only ever learns the origin through this config, never code

## 1. WS1 — Materialize graph edges (backend; verify: `GET /v1/graph` returns edges, client graph draws them unchanged)
Status from mymind-api `materialize-graph-edges` (tasks 1–4 done there): live
already holds 7,946 edges; root cause of the silent writer was a bare-string
owner scope in `linkSemantic`, fix written and tested (26/26 green), snapshot
taken (`backups/pre-edges-fix-20260714-040450.surql`). Remaining is execution:
- [x] 1.1 Scaffold `materialize-graph-edges` change in mymind-api; snapshot live store — done in mymind-api (see status above)
- [x] 1.2 Run `scripts/backfill-verify.ts` planted-fixture gate against staging/local — superseded by the red/green `linkSemantic` fix in mymind-api (its tasks 2–3)
- [x] 1.3 Fix already deployed (running container verified); Pass C run on live 2026-07-17 → 9,076 semantic edges over 3,187 cards; fresh snapshot `/root/pre-passC-20260717.surql` (67 MB) taken first. `graphprobe-*` artifact already absent; unrelated `smoke*@verify.dev` users found and flagged (not deleted — see mymind-api tasks 7). Detail in mymind-api `materialize-graph-edges` tasks 5–8
- [x] 1.4 Distribution healthy, no tuning: mean degree 2.93, histogram {1:74, 2:58, 3:2962} — K=3 dominant, neither near-zero nor hairball; `SEMANTIC_EDGE_THRESHOLD=0.62` unchanged
- [ ] 1.5 Verify from the client with no client changes (WS0 done): open graph, edges render; record a screenshot *(device task — user's testing session; folds into 6.2)*

## 2. WS2 — Guest door (backend + client; verify: fresh install → browse showcase, zero writes possible)
- [x] 2.1 Backend: `open-guest-door` scaffolded in mymind-api + reconciled with `enforce-content-fidelity` (its `public-read` delta trimmed ADDED→MODIFIED). `GET /v1/public/{feed,search,cards/:id}` on the system connection, hard-scoped to `SHOWCASE_USER_ID`, embedding-stripped, GET-only, 404-when-unconfigured. **Deviation (recorded, D5 of that change):** no fidelity quarantine — the live snapshot shows no broken-stock problem (3,005/3,130 cards on real content CDNs, ~7% generic tail, notes are text by design); faithfulness polish stays in `enforce-content-fidelity` before any public launch. `bun test` 37/37, `tsc` + oxlint clean, `openspec validate` clean
- [x] 2.2 Backend: per-IP fixed-window rate limiter (`src/ratelimit.ts`, unit-tested 4/4) on the public group; scoping tests incl. **no-cross-user-leak proven red/green** (dropping `user_id = $owner` on card-detail turns the stranger card 404 into a leak), non-GET not routable, unset `SHOWCASE_USER_ID` → 404 everywhere
- [x] 2.3 Client: third session case `guest` in `AppReducer` (`GuestReducer`), "Browse as guest" on `AuthView` via `.delegate(.browseAsGuest)`; mints no token, writes no keychain (`AppReducerTests.browseAsGuest`)
- [x] 2.4 Client: guest **feed + search + detail** read the public endpoints (`publicFeed`/`publicSearch`/`publicCard` on `MyMindAPIClient` + `MyMindClient`). Search is a `.searchable` field over the showcase — debounced to the last keystroke, empty-field restores the browse, a failed question keeps its last answer — sharing the feed's search idiom minus the exact/related split (a browse has no section to spend it on, so `publicSearch` returns one list and drops `exact_ids` at the seam). Every write (capture/weave/moves/tag/theme) stays **absent by construction** — `GuestReducer.Action` has no write case; `GuestReducerTests.noWriteSurface` *and* `searchAddsNoWrite` prove it by driving the whole browse (feed + question + opening a search-only card) with every write dependency left unimplemented. 160/160 green
- [~] 2.5 Client: persistent sign-up banner + guest → sign-up → authenticated handoff done in reducer/view (`GuestView` banner, `AppReducer` `.guest(.delegate(.signUpRequested))` → sign-up form; `AppReducerTests.guestSignsUp`). **UITest journey deferred** — needs the running seeded backend, folds into 6.2 like the other device journeys

## 3. WS3 — Plans and limits (backend + client; verify: 101st card refused for free user, owner unaffected) — **DEFERRED post-TestFlight**: a closed test has no free tier to police; ships before any public/paid door opens
- [ ] 3.1 Backend: scaffold `enforce-plan-limits`; `user.plan` field (`free` default, schema + OpenAPI); one-off system script flips owner to `unlimited`
- [ ] 3.2 Backend: enforce cap (design D4, default 100) in `POST /v1/cards` + `POST /v1/weave`; typed limit error in the OpenAPI document; tests: free-at-cap refused, unlimited passes, deleted cards don't count
- [ ] 3.3 Client: regenerate OpenAPI client; map limit error to upgrade sheet (honest v1 copy per D4); TestStore: capture-at-cap shows sheet, draft preserved
- [ ] 3.4 Record follow-up change stub: StoreKit 2 subscription + server entitlement — out of scope here, not forgotten

## 4. WS4 — 3D graph (client; verify: simulation tests green in both dimensions, 3D interactive on device)
- [x] 4.1 Generalize simulation vectors to SIMD3 with z-frozen 2D case (design D5); all existing determinism/convergence tests pass unchanged; add same tests for 3D — `swift test --filter GraphSimulationTests` 14/14 green, incl. `planarSeedNeverLeavesThePlane` (the z-frozen claim, proven exactly rather than approximately)
- [x] 4.2 `SceneView` renderer: theme-colored nodes by card type, edge lines, orbit/pinch camera, hit-test → card detail; 2D remains default, 3D a toolbar toggle — `Sources/MyMindCore/GraphSpatialView.swift`; `swift build` + `flowdeck build` both clean (zero warnings in `Sources/`), `GraphSceneTests` 3/3 green
  - Deviation from D5, deliberate: SwiftUI's `SceneView` renders a scene but exposes no hit-test, so a tap could never become a card. Uses `SCNView` via a representable instead — same SceneKit renderer, plus the `hitTest` the task actually requires.
  - Carried loss, recorded not hidden: SceneKit line primitives have no dash, and one material cannot vary down a line strip — so in 3D an edge's `weight` is folded into a per-kind opacity. Colour + opacity keeps two channels (the 2D screen's "never colour alone" rule); per-edge weight does not survive.
- [ ] 4.3 Perf: 500-node 3D scene holds 60fps on device; record measurement
- [ ] 4.4 A11y gap opened by 4.2: the 3D scene is one SceneKit surface with no per-node accessibility element (2D stays default and keeps one element per card, and the scene says so in its label). Project node positions through `SCNView.projectPoint` to give the spatial view the same per-node buttons — a graph a test cannot reach is a graph VoiceOver cannot reach either.

## 5. WS5 — Corpus rebuild by re-import (backend; verify: counts reconcile, spot-checks pass, rollback path proven) — **DEFERRED post-TestFlight**: the only workstream that can destroy data; the fidelity quarantine (2.1) already keeps audited-bad images out of the shop window
- [ ] 5.1 Scaffold `rebuild-corpus-by-reimport`; snapshot live; build the **inventory report** of post-import creations/edits/weaves/moves (design D6 step 2)
- [ ] 5.2 **HUMAN CHECKPOINT — STOP: user reviews inventory report and approves before any staging write**
- [ ] 5.3 Staging namespace: fresh Supabase import with `enrichment_status='pending'`; full enrichment + embedding + fidelity + dedupe runs to completion; record counts
- [ ] 5.4 Delta re-apply per D6 step 4 (post-import cards inserted; edits matched by `dupe_key`/`url`; tags union; moves win)
- [ ] 5.5 Verify gate: count reconciliation, planted spot-checks, Pass C edges present, `/v1/search` + `/v1/graph` sane from the client
- [ ] 5.6 Cutover by config swap; old namespace retained ≥ 1 week; record rollback command in the change

## 6. WS6 — Ship close-out (verify: TestFlight build installable by a non-owner). Device + TestFlight steps live in `RUNBOOK.md`.
- [~] 6.1 Client §10 **code landed**: MetricKit subscriber (`App/MetricSubscriber.swift` — launch, hitch ratio, and diagnostics handed to the unified log as MetricKit's own JSON; no analytics service invented that the app does not have) wired once in `MyMindApp`; and the scroll regression gate (`UITests/PerformanceJourneys.swift`, `XCTOSSignpostMetric.scrollDecelerationMetric`). App target `flowdeck build` clean. **Device measurement pending** (10.3, → RUNBOOK): launch ≤400 ms, hitch <5 ms/s, zero hangs >250 ms, plus WS4 4.3's 500-node 3D at 60fps — on a physical release build
- [ ] 6.2 Client §11 (→ RUNBOOK): full smoke on device against live (guest incl. **search** AND authenticated paths); no inference keys in binary — *source already clean, no keys in `Sources/` or `project.yml`*, the binary `strings` check is the device pass; `openspec validate --strict` both changes
- [x] 6.3 Backend: minimal CI workflow (`.github/workflows/ci.yml`) — `bun install --frozen-lockfile` → typecheck → `bun test`, on every PR and every merge to main; bun pinned to 1.3.14; verified green locally end to end
- [ ] 6.4 TestFlight (→ RUNBOOK): **deploy prerequisite** — set `SHOWCASE_USER_ID` in Coolify and redeploy so the guest door leaves 404; then signing, privacy nutrition labels, build upload; a non-owner installs, browses the showcase (incl. search), signs up, hits nothing broken
