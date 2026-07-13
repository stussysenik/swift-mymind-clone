Note: GenUI is just for organization. I think what I'm sort of realizing that the ML/AI part is mostly just for like the core organization... since this is mostly about the data-first properly having the data model and then like visually rendering and such I'd say okay!

# swift-mymind-clone

The native Swift (SwiftUI) client of the mymind constellation — one product
re-implemented across five stacks (Next, Nuxt, Redwood, Swift, Laravel).

## Data backend

This client owns no data logic and no database. All cards, search, and graph data
come from the shared backend **`mymind-api`**
([github.com/stussysenik/mymind-api](https://github.com/stussysenik/mymind-api)) —
Elysia on Bun + SurrealDB Cloud, the single data source for every stack repo.

Swift consumes it over `mymind-api`'s **OpenAPI contract**: `Codable` models and a
`URLSession` client are generated from the document at `GET /openapi/json` (via
[apple/swift-openapi-generator](https://github.com/apple/swift-openapi-generator)),
so the Swift surface stays in lockstep with the shared API and there is no bespoke
backend in this repo.

Auth is native SurrealDB JWT: every `/v1` request sends
`Authorization: Bearer <jwt>`. The backend's record permissions enforce scoping.

The backend base URL is configuration (`MYMIND_API_BASE_URL`); a local self-hosted
`mymind-api` and the cloud deployment differ only by that value.

See `openspec/changes/consume-mymind-api/` for the design of this integration.
