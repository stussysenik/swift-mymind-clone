# Spec Delta: testing

## ADDED Requirements

### Requirement: Test-session seam (auth bypassed, never faked)
The app SHALL provide a DEBUG-only launch-environment seam
(`MYMIND_TEST_EMAIL` / `MYMIND_TEST_PASSWORD`) that signs in programmatically
against the configured backend and lands the app in the authenticated session
state without presenting the sign-in screen. The seam SHALL bypass only the
auth UI: every subsequent request still carries the real JWT it minted, and no
part of the seam SHALL be compiled into Release builds. Sign-in behaviour
itself remains owned by the `auth-flow` spec and SHALL NOT be re-tested
through the UI tier.

#### Scenario: UI test launch
- **WHEN** the app launches under XCUITest with the seam variables set
- **THEN** the first rendered screen is the authenticated storefront, with no
  sign-in form shown at any point

#### Scenario: Release build
- **WHEN** a Release binary launches with the seam variables set
- **THEN** the variables have no effect and the normal session-restore path
  runs (the seam code is absent, not merely disabled)

### Requirement: Package tier — exhaustive reducer coverage
Every feature reducer SHALL have `TestStore` coverage runnable via
`swift test` with no simulator and no network: dependencies injected,
time driven by `TestClock`, effects asserted exhaustively. Behaviour provable
at this tier SHALL NOT be duplicated as a UI test.

#### Scenario: Offline determinism
- **WHEN** `swift test` runs with networking unavailable
- **THEN** the package tier passes identically to a networked run

### Requirement: Storefront tier — journeys via FlowDeck
The project SHALL expose a shared `MyMind` scheme, a `MyMindUITests` XCUITest
target, and a `Storefront` test plan in generated project configuration
(`project.yml`), such that `flowdeck test` runs the plan with the saved config
and `flowdeck test discover` lists its tests. The plan SHALL cover each core
storefront journey end-to-end against a seeded local `mymind-api` as the
corresponding feature lands: feed scroll + card detail, capture with
enrichment, search, graph, and archive/trash lifecycle.

#### Scenario: Discovery
- **WHEN** `flowdeck test discover` runs in a fresh checkout after
  `xcodegen generate`
- **THEN** the storefront journey tests are listed under the shared scheme

#### Scenario: Capture journey
- **WHEN** the capture journey runs against the seeded local backend
- **THEN** it saves a URL, observes the optimistic card appear, and observes
  the enriching → enriched transition in place, asserting through
  accessibility identifiers only

### Requirement: Deterministic fixture corpus
UI tests SHALL run against a fixture user and corpus provisioned through the
public `/v1` API by an idempotent seed script; tests SHALL NOT depend on
production data or on state left by prior runs.

#### Scenario: Repeatability
- **WHEN** the seed script and the storefront tier run twice in a row
- **THEN** both runs pass with identical assertions

### Requirement: CI gate includes both tiers
The repository gate (`Scripts/ci.sh`) SHALL run the package tier, the
zero-warnings build, and the storefront tier via `flowdeck test`, and SHALL
fail on any journey regression.

#### Scenario: Broken journey blocks the gate
- **WHEN** a change breaks a storefront journey but still compiles warning-free
- **THEN** `ci.sh` exits non-zero at the storefront step
