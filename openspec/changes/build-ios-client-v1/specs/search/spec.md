# Spec Delta: search

## ADDED Requirements

### Requirement: Hybrid search surface
The app SHALL provide search over `GET /v1/search?q=` with debounced
search-as-you-type, rendering the backend's hybrid results (exact matches
pinned above semantic neighbours) in the same masonry card presentation as the
feed, with in-flight request cancellation on every keystroke.

#### Scenario: Search as you type
- **WHEN** the user types a query
- **THEN** results update per debounced keystroke, superseded requests are
  cancelled, and results never arrive out of order

#### Scenario: Empty and no-result states
- **WHEN** the query is empty or matches nothing
- **THEN** the UI shows a designed empty state (not a blank grid or spinner)
