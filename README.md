# MyMind (Swift)

Constellation cards render from a shared contract; this app owns no database.

**Reviewed 2026-11-27** · 2026-07-01 → 2026-07-17 · 27 commits

- **What it is** — SwiftUI client for the mymind constellation, one of five stacks around one API.
- **Focus** — Search, graph and theming against `mymind-api` (Elysia on Bun, SurrealDB Cloud).
- **Learning outcome** — Browse cards, follow semantic edges and edit the palette you are wearing.
- **Innovation** — Logic lives in the `MyMind` Swift package with a five-dependency budget; the Xcode target is a shell, so `swift test` covers reducers without a simulator.
- **Build** — 16-day build, 27 commits

## Screenshots / evidence

No captured visual surface — SwiftUI journeys are gated through `Scripts/ci.sh`, and no simulator shot is committed.

## Run

```sh
swift test
xcodegen generate
open MyMind.xcodeproj
./Scripts/ci.sh
```

## Details

- `Codable` models and the `URLSession` client are generated from `GET /openapi/json`.
- Each `/v1` call sends a SurrealDB bearer JWT; record permissions enforce scope.
- Release archives pin the API origin in `project.yml` rather than falling back to localhost.
