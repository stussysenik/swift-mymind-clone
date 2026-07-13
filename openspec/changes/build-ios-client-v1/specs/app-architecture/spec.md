# Spec Delta: app-architecture

## ADDED Requirements

### Requirement: TCA unidirectional architecture
The app SHALL be built on The Composable Architecture 1.x: one `@Reducer` per
feature with `@ObservableState`, all side effects expressed as `Effect` values,
and all external services (generated API client, keychain, clock, image loader)
injected via `@Dependency` so no reducer touches a live service in tests.

#### Scenario: Feature logic is exhaustively testable
- **WHEN** any feature reducer is exercised in a `TestStore` with mocked
  dependencies
- **THEN** every state mutation and effect is asserted exhaustively and the test
  runs without network, keychain, or disk access

#### Scenario: API access goes through one seam
- **WHEN** the code is inspected for calls to the generated OpenAPI client
- **THEN** they occur only inside a single `@Dependency`-registered client
  wrapper, never directly from reducers or views

### Requirement: Swift 6 strict concurrency
The target SHALL compile in Swift 6 language mode with strict concurrency
checking enabled and zero warnings; shared mutable state (e.g. the token store)
SHALL be actor-isolated.

#### Scenario: Clean strict build
- **WHEN** the project builds in CI
- **THEN** Swift 6 strict concurrency produces zero errors and zero warnings
