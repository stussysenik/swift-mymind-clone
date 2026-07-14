# Spec Delta: plan-limits

## ADDED Requirements

### Requirement: Free-plan limit surface
The client SHALL treat the backend's typed plan-limit error as a first-class
outcome of capture and weave: the refused draft is preserved, and an upgrade
sheet explains the cap honestly. The cap itself is enforced only by the
server; the client SHALL NOT pre-count cards or gate locally.

#### Scenario: Capture at the cap
- **WHEN** a free user at their card cap submits a capture and the server
  returns the plan-limit error
- **THEN** the upgrade sheet is presented, the draft's text is preserved for
  editing, and no optimistic card remains in the feed

#### Scenario: Owner is unaffected
- **WHEN** an `unlimited`-plan user captures past the free cap
- **THEN** no limit error occurs and no upgrade surface ever appears
