# Consume mymind-api

## Why
This repo is the native Swift client of the mymind constellation, but it has no
sanctioned data source — every other stack would otherwise re-implement the same
card/search/graph logic against the database, which drifts and can't be reused by
Swift. The shared `mymind-api` service (Elysia on Bun + SurrealDB Cloud) now owns
that surface and presents one contract to every language. Swift should consume it
over that contract rather than grow a bespoke backend.

## What Changes
- **NEW** the Swift client consumes `mymind-api` as its sole data source — no
  local database, no hand-written backend.
- **NEW** Swift `Codable` models and a `URLSession`-based client are generated
  from the `mymind-api` OpenAPI document (`GET /openapi/json`) via
  apple/swift-openapi-generator — no hand-maintained request/response types.
- **NEW** native SurrealDB JWT auth: every `/v1` request sends
  `Authorization: Bearer <jwt>`; tokens are stored securely on-device.
- The card lifecycle (list/get/create/patch/delete/archive/restore), search, and
  graph are reached only through the generated client.

## Impact
- Affected specs: `data-access` (ADDED)
- Depends on `mymind-api` being reachable and publishing its OpenAPI document.
- The OpenAPI URL is configuration (`MYMIND_API_BASE_URL`); local self-host and
  cloud differ only by base URL.
- No database credentials ever live in this repo.
