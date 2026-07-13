# Design: Storefront Test Harness

## Decision 1 — Bypass the sign-in *flow*, not the backend's auth

UI tests need to start on the storefront, but `project.md` locks the client to
"never assumes ambient access": every `/v1` request carries a Surreal JWT and
record permissions do the scoping. So the seam must produce a *real* session
cheaply, not fake one.

**Chosen:** a DEBUG-only launch-environment pair
(`MYMIND_TEST_EMAIL` / `MYMIND_TEST_PASSWORD`). When present, the composition
root (`MyMindApp`) performs a programmatic `POST /v1/auth/signin` against the
configured local backend before the store renders, so `AppReducer` restores
straight into `.authenticated` through its existing `sessionRestored` path — no
new session state, no test-only reducer cases. Wrapped in `#if DEBUG`; Release
binaries contain no seam.

**Rejected:**
- *Drive sign-in through the UI in every test* — slow, flaky, and redundant:
  `auth-flow` already owns sign-in exhaustively via `TestStore`.
- *In-app mock transport / canned responses* — this repo's entire value is the
  live generated-client seam; a mock transport drifts from the OpenAPI contract
  and tests a client that doesn't ship.
- *Preloaded static JWT via launch env* — tokens expire; a baked token makes
  the suite rot on a timer. Programmatic sign-in mints a fresh one per run.

## Decision 2 — Two tiers, one boundary

- **Package tier** (`swift test`): reducers proven exhaustively with
  `TestStore`, injected dependencies, `TestClock`. No simulator, no network.
  This is where *logic* correctness lives — cancellation ordering, optimistic
  rollback, session machine.
- **Storefront tier** (`flowdeck test` → XCUITest): one test per user journey,
  against the real app + seeded local backend. This is where *integration*
  correctness lives — the generated client, real HTTP, real rendering.

The boundary: if a behaviour is provable in a `TestStore`, it is not repeated
as a UI test. UI tests assert journeys, not logic branches.

## Decision 3 — FlowDeck is the runner and the discovery surface

Discovery during planning (`flowdeck project schemes`, `flowdeck test plans`)
showed the `MyMind` scheme is an Xcode-local user scheme — invisible to any
automation. So the harness makes the project contract explicit in `project.yml`
(xcodegen): shared `MyMind` scheme, `MyMindUITests` target, and a
`Storefront.xctestplan` referenced by the scheme. Result: `flowdeck test`
runs the plan against the saved config (`MyMind` / iPhone 17 Pro Max, matching
`ci.sh`), `flowdeck test discover` lists journeys, and agent dev-loops can
verify interactively via `flowdeck ui simulator` sessions on top of the same
seam.

One flag is not optional, and it is the same one the build already carries:
`-skipPackagePluginValidation`. The OpenAPI generator is a build-tool plugin,
and Xcode wants a plugin trusted *interactively* — which no gate, and no agent,
can do. So `ci.sh` passes it to `flowdeck test` exactly as it passes it to
`flowdeck build`, and the invocation is not quite bare.

## Decision 4 — Deterministic data by seeding, not by stubbing

A `Scripts/seed-test-data.sh` provisions the fixture user (sign-up if absent)
and a small known corpus (cards across types/tags, one archived, one trashed)
through the public `/v1` API. Journeys assert on that corpus. Reset = re-run
the script; it is idempotent. This keeps the client repo free of data logic
(per `project.md`) — the seed speaks only the public contract.
