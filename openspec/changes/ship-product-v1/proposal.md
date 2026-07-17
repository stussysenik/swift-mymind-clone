# Ship Product v1

## Why

The client is feature-complete through craft and theming (`build-ios-client-v1`
§1–9) and the backend runs live on Hetzner — yet the product is not shippable to
anyone but its author. Four gaps stand between "works on my phone" and "a thing
strangers can use and pay for": the graph draws no edges (a data gap, not a code
gap), there is no way in without an account, nothing distinguishes a free user
from the owner, and half the corpus carries images that are not the content they
claim to be. This change closes those gaps in the order that pays fastest, and
it is written to be executed by an agent (Opus 4.8) across two repos.

## What Changes

Two repos. Backend work lands in `/Users/s3nik/Desktop/mymind-api` (as its own
openspec changes, scaffolded per workstream); client work lands here.

- **WS0 — Point the client at the live backend** (client, added by the
  2026-07-17 re-review): carry the live origin
  (`https://api.178.105.136.131.sslip.io`) into the Release/TestFlight
  configuration. Today every scheme pins localhost and an archive falls back
  to `localDevelopmentURL` — no build that leaves this machine can load the
  actual database. Gates everything below.
- **WS1 — Materialize graph edges** (backend, execute-only): run the Pass C
  semantic-edge backfill that `reembed-live-corpus` explicitly deferred. The
  writer (`src/semantic.ts:refreshSemanticEdges`) and the driver
  (`scripts/backfill-http.ts`) already exist. Zero client changes — the graph
  seam already merges edges on every open.
- **WS2 — Guest door** (backend + client): implement the public read-only
  routes already specced in mymind-api's `enforce-content-fidelity`
  (`/v1/public/feed|search|cards/:id`, scoped to a showcase user), and give the
  client sign-in screen a "Browse as guest" entry into a read-only session.
- **WS3 — Plans and limits** (backend + client): a `plan` field on `user`
  (`free` | `unlimited`), the owner's record set `unlimited`, a server-enforced
  card cap for free accounts returning a typed limit error, and a client
  upgrade sheet when the cap is hit. Payments (StoreKit 2) are deliberately a
  follow-up change — the gate ships before the till.
- **WS4 — 3D graph** (client): generalize the annealed force simulation from
  2D to 3D vectors and render the same card-graph in SceneKit, toggleable from
  the existing 2D view, same node-to-card navigation.
- **WS5 — Corpus rebuild by re-import** (backend, last and most careful):
  fresh import from the Supabase source into a staging namespace with the
  enrichment pipeline ON (the original import pinned `enrichment_status='done'`,
  which is why the corpus was never enriched), fidelity audit, dedupe, then
  re-apply everything created or edited *since* the original import, verify,
  and cut over atomically with a rollback path. Re-import, not in-place
  transformation — but the post-import delta merge is the part that can lose
  user data and gets an explicit human checkpoint.
- **WS6 — Ship close-out**: client §10 performance gate + §11 smoke (device
  required), backend CI workflow, TestFlight submission mechanics.

## Impact

- Affected specs (this repo): `auth-flow` (guest session), `graph-view` (3D),
  new `plan-limits`.
- Affected code (this repo): `AppReducer` session machine, `AuthView`,
  `GraphView` + simulation, capture error surface.
- Affected backend: `mymind-api` routes (`public`, `cards`, `weave`), schema
  (`user.plan`), scripts (backfill, import, copy), live SurrealDB data.
- **Prod-data guardrail**: no workstream mutates the live store without a fresh
  `surreal export` snapshot taken first and its path recorded in the task log.

## Out of Scope

- StoreKit 2 / payment processing (follow-up change once limits exist).
- Surreal Cloud cutover (blocked on user login — user action, not agent work).
- Android/web clients; the media-acquisition ladder beyond what the guest
  showcase minimally needs.
