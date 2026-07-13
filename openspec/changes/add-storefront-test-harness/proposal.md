# Add Storefront Test Harness

## Why
`build-ios-client-v1` names tests per feature, but the repo has no testing
capability of its own — and FlowDeck discovery proves the gap: only the four
package schemes are shared (`flowdeck project schemes` cannot see `MyMind`;
`ci.sh` works only because Xcode auto-created a local user scheme), there is no
UI test target, and no test plan exists for `flowdeck test` to run. Worse, every
storefront surface (feed, capture, search, graph, archive) sits behind sign-in,
so any UI test today would have to drive the auth flow first — slow, flaky, and
redundant with the exhaustive TestStore coverage `auth-flow` already owns.

## What Changes
- **NEW** `testing` capability with two tiers and a hard boundary between them:
  - **Package tier** (exists, made contractual): exhaustive `TestStore` reducer
    tests via `swift test` — no simulator, no network, deterministic.
  - **Storefront tier** (new): a `MyMindUITests` XCUITest target + shared
    `MyMind` scheme + test plan, discoverable and runnable through
    `flowdeck test`, covering the core user journeys end-to-end against a
    seeded local `mymind-api`.
- **NEW** test-session seam: a DEBUG-only launch-environment path that signs in
  programmatically with fixture credentials and lands the app in
  `.authenticated` — UI tests never touch the sign-in screen. The seam bypasses
  the auth *UI*, never the backend's auth (every request still carries a real
  JWT; record permissions stay enforced).
- **NEW** deterministic fixture corpus: a seed script that provisions the test
  user and a known card set on the local backend, so journeys assert against
  stable data.
- **MODIFIED** `Scripts/ci.sh` grows a storefront-tier step (`flowdeck test`)
  after the existing package-tests + zero-warnings gates.

## Impact
- Affected specs: `testing` (ADDED).
- Affected code (apply stage): `project.yml` (shared scheme, UI test target,
  test plan), `App/MyMindApp.swift` (seam hook at the composition root),
  `Scripts/` (seed script, `ci.sh`), new `UITests/` sources.
- Depends on `build-ios-client-v1` only per-journey: the seam, scheme, test
  plan, and first journey (auth-bypassed launch → shell renders) can land now;
  feed/capture/search/graph journeys land with their features (tasks 3–7 there).
- Auth behaviour itself stays owned by the `auth-flow` spec — this change
  explicitly does not re-test sign-in through the UI.
