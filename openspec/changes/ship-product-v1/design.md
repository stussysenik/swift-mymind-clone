# Design — Ship Product v1

Decisions numbered D1+. Decisions made on the user's behalf are marked
**[DEFAULT — confirm or override]**; everything else is derived from evidence
in the two repos.

## D1. Priority is visibility-per-risk, and re-import goes last

Edges (WS1) are a few hours of script execution against code that already has a
verify gate; they transform the product's most distinctive screen. Guest (WS2)
is the marketing surface. Limits (WS3) make free vs. paid *mean* something.
All three are additive. The corpus rebuild (WS5) is the only workstream that
can destroy data, so it runs last, when the product around it already works.
3D (WS4) is client-only and parallelizable with backend work.

## D2. Edges: execute the deferred pass, don't redesign it

`reembed-live-corpus` (14/14 done) left exactly one thing on the table: Pass C.
Embeddings exist (384-dim, HNSW-indexed) since that migration; the edge writer
and its threshold (`SEMANTIC_EDGE_THRESHOLD=0.62`, `SEMANTIC_EDGE_K=3`) are
live code paths already exercised on new cards. The only open question is
whether 0.62 is right for *this* corpus — so the task is: run
`backfill-verify.ts` (planted-fixture gate), run Pass C, then inspect the edge
distribution. Degenerate outcomes and responses: near-zero edges → lower the
threshold in steps of 0.02 and re-run (the pass deletes-then-relates, so it is
idempotent); a hairball (mean degree > ~6) → raise it. Tune by env var, never
by editing the writer.

## D3. Guest is the showcase user read-only, not an anonymous account

Per mymind-api's `enforce-content-fidelity` design: public routes serve one
curated corpus (`SHOWCASE_USER_ID`), no signup, no writes, no tokens minted.
Client-side, guest is a **third case of the session state machine**
(`unauthenticated | guest | authenticated`), not a fake authenticated session —
a guest holds no token, and every write affordance (capture, weave, tag edit,
moves, theming persistence) is absent *by state*, not disabled by flag. A
persistent banner offers the sign-up door. **[DEFAULT — confirm or override]**:
the showcase corpus is the owner's own corpus until a curated subset exists;
this makes fidelity quarantine (exclude cards whose `image_url` failed audit)
part of WS2's minimum, so the shop window doesn't display the broken stock.

## D4. Limits: server-enforced card cap, typed error, client sheet

`user.plan ∈ {free, unlimited}`, default `free`, owner flipped to `unlimited`
by a one-off system script (system connection is already the only privilege
tier; no admin HTTP surface is added). Enforcement lives in `POST /v1/cards`
and `POST /v1/weave` (weave creates a card): when a free user's non-deleted
card count ≥ cap, return the OpenAPI-declared limit error. The client maps that
error to an upgrade sheet — content honest about there being nothing to buy
yet ("v1: join the waitlist / TestFlight feedback"), swapped for StoreKit in
the follow-up. **[DEFAULT — confirm or override]**: cap = **100 cards** for
free accounts. Rationale: large enough to feel the product, small enough that a
real user hits it; the real mymind's free tier is the same order of magnitude.

## D5. 3D graph: same simulation, third component, SceneKit canvas

The annealed simulation is already pure `(GraphState, dt) -> GraphState` with
determinism and convergence tests. Generalize its vector type over 2/3
components (SIMD3 with z frozen at 0 *is* the 2D case — one code path, both
dimensions) so every existing test keeps passing and 3D inherits annealing,
fixed timestep, and the convergence bound for free. Rendering: `SceneView`
(SceneKit) with unlit sphere nodes colored by card type from the active theme,
edges as line geometry, orbit/pinch camera, hit-test → same card detail
navigation. **Not** RealityKit (visionOS-shaped dependency for no gain here)
and **not** hand-projected Canvas (loses free camera + depth). The 2D screen
keeps its shader substrate and stays the default; 3D is a toggle on the graph
toolbar. Same 500-node bound as 2D — the backend caps `GET /v1/graph` there
anyway.

## D6. Re-import reconciles three eras of data, with a human gate

The live store is: (a) the original Supabase import (~3,252 cards, pinned
`done`, never enriched), plus (b) everything created/edited in the product
since (new cards, weaves, tag edits, archive/trash moves), plus (c) migration
artifacts already healed. A naive re-import keeps (a) fresh and destroys (b).
Plan:

1. **Snapshot** live (`surreal export`) — the rollback object, path recorded.
2. **Inventory report**: count and list cards where `created_at` or
   `updated_at` postdates the original import, plus all weaves and tag edits.
   **HUMAN CHECKPOINT — the user reviews this report before anything writes.**
3. **Staging namespace**: fresh import from Supabase source with
   `enrichment_status='pending'` (NOT pinned `done`), full enrichment +
   embedding + fidelity audit + dedupe runs there.
4. **Delta re-apply**: post-import cards inserted as-is (they were born
   enriched); post-import *edits* to imported cards re-applied by matching
   `dupe_key`/`url` — tags union, moves (archived/deleted timestamps) win over
   fresh state.
5. **Verify**: counts reconcile (source + delta − dupes = staging), planted
   spot-checks pass, Pass C edges present, `/v1/graph`/`/v1/search` sane.
6. **Cutover** by pointing the API at the staging namespace (config swap =
   atomic), old namespace retained ≥ 1 week.

## D7. Cross-repo execution shape

Each backend workstream is scaffolded as its own openspec change in
`mymind-api` (`openspec:proposal` there), sized to land independently:
`materialize-graph-edges` (WS1), `open-guest-door` (WS2 — subset of, and
reconciled with, the existing `enforce-content-fidelity` proposal rather than
duplicating it), `enforce-plan-limits` (WS3), `rebuild-corpus-by-reimport`
(WS5). Client work (WS2 client half, WS3 client half, WS4) is this change.
Every session: repo gates green before handoff (`Scripts/ci.sh` here;
`bun test` + `bun run typecheck` there). Token discipline: one workstream per
session; if a session approaches ~300k tokens, stop and decompose rather than
push through.

## D8. Launch-to-testing critical path (re-review 2026-07-17)

The original D1 ordering optimizes visibility-per-risk; a TestFlight-ASAP goal
re-cuts it. Findings that forced the re-cut:

- **The client cannot reach the live database.** `project.yml` pins
  `MYMIND_API_BASE_URL=localhost:3001` in every scheme, and the app target's
  Info.plist injection (`$(MYMIND_API_BASE_URL)`) resolves to *empty* in a
  plain archive, so `MyMindConfiguration.serverURL` falls back to
  `localDevelopmentURL` — a TestFlight build ships pointed at localhost. The
  live origin is `https://api.178.105.136.131.sslip.io` (verified 2026-07-17:
  `/health` ok, Let's Encrypt cert valid, `401` on unauthenticated `/v1/graph`).
  This is WS0 — one configuration task, and it gates every end-to-end claim
  the other workstreams make.
- **WS1 is execution, not investigation.** mymind-api's
  `materialize-graph-edges` already found the root cause (bare-string owner
  scope in `linkSemantic`), wrote and tested the fix, and snapshotted live;
  what remains is deploy → Pass C → distribution check → client screenshot.
- **WS3 and WS5 do not gate a closed test.** No card cap is needed while every
  install is an invited tester, and the corpus rebuild is the only workstream
  that can lose data — it should run when the product around it is already in
  testers' hands, not before. Both stay in this change as fast-follows.

Critical path: **WS0 → WS1(finish) → WS2 → WS6**. Day-to-day flows a tester
must survive: guest browse → sign-up → capture → search → detail → graph
(2D and 3D) → theming — 6.2's smoke enumerates exactly these.

## Open questions (safe defaults chosen, flag to user)

- OQ1: free-tier cap number (D4 says 100).
- OQ2: guest corpus = owner's corpus with fidelity quarantine (D3), or wait
  for a hand-curated showcase set?
- OQ3: does v1 ship TestFlight-only (recommended — limits without payments) or
  straight to App Store review?
