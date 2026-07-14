# Tasks

Executor notes (read first):
- Backend tasks run in `/Users/s3nik/Desktop/mymind-api`; client tasks here.
- **Guardrail**: any task that mutates the live store starts with a fresh
  `surreal export` snapshot; record its path in the task checkbox line.
- Gates: `Scripts/ci.sh` (this repo) / `bun test && bun run typecheck`
  (mymind-api) green before every commit. Binary truth — no checkbox without
  terminal-verified proof.
- One workstream per agent session; scaffold the mymind-api openspec change
  named in each section before its first code task.

## 1. WS1 — Materialize graph edges (backend; verify: `GET /v1/graph` returns edges, client graph draws them unchanged)
- [ ] 1.1 Scaffold `materialize-graph-edges` change in mymind-api; snapshot live store
- [ ] 1.2 Run `scripts/backfill-verify.ts` planted-fixture gate against staging/local — green before touching live
- [ ] 1.3 Run Pass C via `scripts/backfill-http.ts` against live; record edge count
- [ ] 1.4 Inspect edge distribution (degree histogram via one SurrealQL query); if near-zero or hairball, tune `SEMANTIC_EDGE_THRESHOLD` per design D2 and re-run (idempotent)
- [ ] 1.5 Verify from the client with no client changes: open graph, edges render; record a screenshot in the change

## 2. WS2 — Guest door (backend + client; verify: fresh install → browse showcase, zero writes possible)
- [ ] 2.1 Backend: scaffold `open-guest-door` in mymind-api reconciled with `enforce-content-fidelity` (implement its public-routes subset: `GET /v1/public/feed|search|cards/:id` scoped to `SHOWCASE_USER_ID`, plus minimum fidelity quarantine so audited-bad images are excluded)
- [ ] 2.2 Backend: rate-limit public routes (they are the only unauthenticated data surface); tests for scoping — a public route can never leak another user's cards
- [ ] 2.3 Client: third session case `guest` in `AppReducer` state machine; "Browse as guest" on `AuthView`; no token, no keychain write
- [ ] 2.4 Client: guest feed/search/detail read the public endpoints; capture, weave, moves, tag edit, theming persistence absent by state (TestStore proves a guest session cannot emit a write action)
- [ ] 2.5 Client: persistent sign-up banner; guest → sign-up → authenticated handoff (TestStore + journey)

## 3. WS3 — Plans and limits (backend + client; verify: 101st card refused for free user, owner unaffected)
- [ ] 3.1 Backend: scaffold `enforce-plan-limits`; `user.plan` field (`free` default, schema + OpenAPI); one-off system script flips owner to `unlimited`
- [ ] 3.2 Backend: enforce cap (design D4, default 100) in `POST /v1/cards` + `POST /v1/weave`; typed limit error in the OpenAPI document; tests: free-at-cap refused, unlimited passes, deleted cards don't count
- [ ] 3.3 Client: regenerate OpenAPI client; map limit error to upgrade sheet (honest v1 copy per D4); TestStore: capture-at-cap shows sheet, draft preserved
- [ ] 3.4 Record follow-up change stub: StoreKit 2 subscription + server entitlement — out of scope here, not forgotten

## 4. WS4 — 3D graph (client; verify: simulation tests green in both dimensions, 3D interactive on device)
- [ ] 4.1 Generalize simulation vectors to SIMD3 with z-frozen 2D case (design D5); all existing determinism/convergence tests pass unchanged; add same tests for 3D
- [ ] 4.2 `SceneView` renderer: theme-colored nodes by card type, edge lines, orbit/pinch camera, hit-test → card detail; 2D remains default, 3D a toolbar toggle
- [ ] 4.3 Perf: 500-node 3D scene holds 60fps on device; record measurement

## 5. WS5 — Corpus rebuild by re-import (backend; verify: counts reconcile, spot-checks pass, rollback path proven)
- [ ] 5.1 Scaffold `rebuild-corpus-by-reimport`; snapshot live; build the **inventory report** of post-import creations/edits/weaves/moves (design D6 step 2)
- [ ] 5.2 **HUMAN CHECKPOINT — STOP: user reviews inventory report and approves before any staging write**
- [ ] 5.3 Staging namespace: fresh Supabase import with `enrichment_status='pending'`; full enrichment + embedding + fidelity + dedupe runs to completion; record counts
- [ ] 5.4 Delta re-apply per D6 step 4 (post-import cards inserted; edits matched by `dupe_key`/`url`; tags union; moves win)
- [ ] 5.5 Verify gate: count reconciliation, planted spot-checks, Pass C edges present, `/v1/search` + `/v1/graph` sane from the client
- [ ] 5.6 Cutover by config swap; old namespace retained ≥ 1 week; record rollback command in the change

## 6. WS6 — Ship close-out (verify: TestFlight build installable by a non-owner)
- [ ] 6.1 Client `build-ios-client-v1` §10: MetricKit subscriber, scroll signpost test, device measurements recorded
- [ ] 6.2 Client §11: full smoke on device against live backend (guest AND authenticated paths); no inference keys in binary; `openspec validate --strict` both changes
- [ ] 6.3 Backend: minimal CI workflow (`bun test` + typecheck) in mymind-api
- [ ] 6.4 TestFlight: signing, privacy nutrition labels, build upload; a non-owner account installs, browses as guest, signs up, hits nothing broken
