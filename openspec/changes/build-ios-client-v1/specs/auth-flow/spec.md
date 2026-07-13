# Spec Delta: auth-flow

## ADDED Requirements

### Requirement: Sign-in and session lifecycle
The app SHALL present a sign-in (and sign-up) flow against `POST /v1/auth/signin`
/ `POST /v1/auth/signup`, persist the Surreal JWT in the Keychain via the
actor-isolated token store from `consume-mymind-api`, and restore the session on
cold launch without re-prompting while the token is valid.

#### Scenario: Cold launch with valid token
- **WHEN** the app launches and a stored JWT exists
- **THEN** the feed loads directly with no sign-in screen shown

#### Scenario: Expired session
- **WHEN** any `/v1` request returns 401
- **THEN** the stored token is cleared and the sign-in screen is presented with
  the user's context preserved, never a silent retry or stale data

### Requirement: Honest auth failure states
Sign-in SHALL distinguish and render distinct states for wrong credentials,
unreachable backend, and in-flight submission; the submit control SHALL be
disabled while a request is in flight.

#### Scenario: Backend unreachable
- **WHEN** sign-in fails because `MYMIND_API_BASE_URL` is unreachable
- **THEN** the UI says the server could not be reached (not "wrong password")
  and offers retry
