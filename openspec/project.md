# Project: swift-mymind-clone

The native Swift client of the mymind constellation — one product re-implemented
across five stacks (Next, Nuxt, Redwood, Swift, Laravel). This repo is the Apple
platform showcase; it owns no data logic and no database handle. All cards,
search, and graph data come from the shared backend `mymind-api`.

## Stack (locked)
- **UI**: SwiftUI (iOS / macOS native client)
- **Networking**: URLSession
- **Data contract**: generated Swift `Codable` client from the `mymind-api`
  OpenAPI document (`GET /openapi/json`), via apple/swift-openapi-generator
- **Auth**: native SurrealDB JWT, sent as `Authorization: Bearer <jwt>`
- **Backend**: shared `mymind-api` (Elysia on Bun + SurrealDB Cloud) — the single
  data source for every stack repo

## Conventions
- This repo is a thin client: no bespoke backend, no direct database access.
- Models and the HTTP client are generated from the OpenAPI contract, not
  hand-written, so the Swift surface stays in lockstep with the shared API.
- Every `/v1` request carries a Surreal JWT; the backend's record permissions
  enforce scoping — the client never assumes ambient access.
