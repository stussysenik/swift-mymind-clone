# Spec Delta: data-access

## ADDED Requirements

### Requirement: Generated OpenAPI client
The Swift client SHALL obtain all card, search, and graph data through a `Codable`
model layer and `URLSession` client generated from the `mymind-api` OpenAPI
document (`GET /openapi/json`), not hand-written request/response types. The
repository SHALL contain no bespoke backend and no direct database access.

#### Scenario: Models generated from the contract
- **WHEN** the project is built
- **THEN** the card/search/graph `Codable` types and the HTTP client are produced
  by the OpenAPI generator from the `mymind-api` document, so the Swift surface
  matches the shared contract without manual edits

#### Scenario: No bespoke backend
- **WHEN** the repository is inspected for a data layer
- **THEN** no database handle, credentials, or server implementation exist; the
  only data source is `mymind-api` reached over HTTP

### Requirement: Surreal JWT authentication
Every request to a `/v1` route SHALL carry a native SurrealDB JWT as
`Authorization: Bearer <jwt>`. The token SHALL be stored securely on-device and
the client SHALL never fall back to unauthenticated access.

#### Scenario: Bearer token attached
- **WHEN** the client calls any `/v1` endpoint after sign-in
- **THEN** the request includes `Authorization: Bearer <jwt>` with the stored Surreal token

#### Scenario: Unauthorized response handled
- **WHEN** a `/v1` request returns HTTP 401
- **THEN** the client clears the invalid token and prompts re-authentication
  rather than retrying unauthenticated or showing stale data

### Requirement: Card lifecycle access
The client SHALL list, fetch, create, update, soft-delete, archive, and restore
cards exclusively through the generated client against `mymind-api`.

#### Scenario: List active cards
- **WHEN** an authenticated user opens the card feed
- **THEN** the client calls `GET /v1/cards` and renders the returned cards

#### Scenario: Archive then restore
- **WHEN** the user archives a card via `POST /v1/cards/:id/archive` and later
  calls `POST /v1/cards/:id/restore`
- **THEN** the card leaves and re-enters the active view, reflecting the backend's
  archive/restore state

### Requirement: Search and graph access
The client SHALL reach keyword search and the card graph through the generated
client.

#### Scenario: Keyword search
- **WHEN** the user searches with a query
- **THEN** the client calls `GET /v1/search?q=` and renders the matching cards

#### Scenario: Fetch graph
- **WHEN** the user opens the graph view
- **THEN** the client calls `GET /v1/graph` and renders the returned nodes and edges

### Requirement: Configurable backend base URL
The `mymind-api` base URL SHALL be configuration (`MYMIND_API_BASE_URL`), so a
local self-hosted backend and the cloud deployment differ only by that value.

#### Scenario: Switch environments
- **WHEN** `MYMIND_API_BASE_URL` is set to a local host instead of the cloud URL
- **THEN** the same generated client targets the local `mymind-api` with no code change
