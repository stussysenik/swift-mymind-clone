# Build iOS Client v1

## Why
The repo has a sanctioned data contract (`consume-mymind-api`) but no app. Nine
prior frontend attempts prove the six-feature core gets rebuilt every time and
abandoned before polish; this change locks the native iOS v1 to that proven core
and makes senior-level craft (motion, shaders, numeric performance budgets) and
AI surface (server-brokered inference) explicit, testable requirements instead of
aspirations. The deliverable doubles as a staff-level UI/mobile portfolio piece.

## What Changes
- **NEW** SwiftUI app targeting iOS 18.0+, Swift 6 strict concurrency, built on
  TCA 1.x (`@Reducer`, `@ObservableState`, `TestStore`), consuming `mymind-api`
  exclusively through the generated OpenAPI client from `consume-mymind-api`.
- **NEW** six core features: auth flow, masonry card feed with detail view,
  capture with optimistic create + enrichment polling, hybrid search,
  archive/trash lifecycle, force-directed knowledge graph.
- **NEW** intelligence surface over existing backend endpoints only: weave
  (`POST /v1/weave`), similar cards (`GET /v1/cards/:id/similar`), and live
  enrichment status. All LLM inference (Cerebras/NVIDIA chain) stays
  server-side; no inference API keys ever ship in the app.
- **NEW** visual craft layer: SwiftUI Metal shaders (`colorEffect`/`layerEffect`),
  animated `MeshGradient`, interruptible spring motion, zoom navigation
  transitions.
- **NEW** user-authored theming: the user creates and edits themes with real color
  pickers (visual + exact hex) over semantic color roles, forks the shipped presets,
  and those roles feed the craft layer (mesh gradient, shader uniforms) — the app is
  a tool the user owns the look of, not a fixed skin. Contrast is measured and warned
  on so customization can't quietly make the app illegible.
- **NEW** numeric performance budgets as acceptance criteria: ≤400 ms cold
  launch to first frame (lab), <5 ms/s scroll hitch ratio, zero hangs >250 ms,
  progressive image pipeline with downsample-before-decode.

## Impact
- Affected specs (all ADDED): `app-architecture`, `auth-flow`, `card-feed`,
  `capture`, `search`, `graph-view`, `intelligence`, `visual-craft`, `theming`,
  `performance`.
- Depends on `consume-mymind-api` (generated client, JWT auth, base-URL config)
  being implemented first; its tasks are prerequisites, not duplicated here.
- No backend changes required — v1 uses only endpoints `mymind-api` serves today.
- Deferred by decision (recorded in `design.md`): KMP/Android/web, offline-first
  sync, Apple Foundation Models (requires iOS 26 + Apple Intelligence hardware;
  dev device is iOS 18.0), spaces/serendipity (no backend routes yet).
