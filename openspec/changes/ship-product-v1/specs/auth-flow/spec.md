# Spec Delta: auth-flow

## ADDED Requirements

### Requirement: Guest session
The app SHALL offer a "Browse as guest" entry on the sign-in screen that opens
a read-only session against the backend's public showcase routes, holding no
token and writing nothing to the keychain. Guest SHALL be a distinct case of
the session state machine, not an authenticated session with writes disabled.

#### Scenario: Guest cannot write by construction
- **WHEN** a guest session is exercised in a `TestStore` across feed, search,
  and card detail
- **THEN** no action that produces a write effect (capture, weave, tag edit,
  archive/restore/delete, theme persistence) is reachable from guest state

#### Scenario: Guest converts to a user
- **WHEN** a guest taps the persistent sign-up affordance and completes signup
- **THEN** the session transitions guest → authenticated and the feed reloads
  as the new user's own (empty) corpus
