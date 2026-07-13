# Spec Delta: card-feed

## ADDED Requirements

### Requirement: Masonry feed of the real corpus
The app SHALL render the authenticated user's cards from `GET /v1/cards` as a
two-column masonry grid in a lazy container with stable card identities,
supporting the backend's view filters (active/archived/deleted) and type/tag
filters, at the full ~3k-card corpus scale.

#### Scenario: Feed renders the corpus
- **WHEN** an authenticated user opens the feed
- **THEN** active cards render in masonry layout and scrolling the entire corpus
  stays within the performance budgets defined in the `performance` capability

#### Scenario: Granular invalidation
- **WHEN** one card's state mutates (e.g. tag edit, archive)
- **THEN** only that card's view body re-evaluates, not the whole grid

### Requirement: Card detail
Tapping a card SHALL open a detail view via zoom navigation transition
(`.navigationTransition(.zoom)`), showing full content, image, tags, url, and
type-specific metadata, with inline tag editing persisted through
`PATCH /v1/cards/:id`.

#### Scenario: Open and edit
- **WHEN** the user opens a card and edits its tags
- **THEN** the change is optimistically shown, PATCHed to the backend, and
  rolled back with an error surface if the request fails

#### Scenario: A write the user has already typed past
- **WHEN** an edit fails after a later edit to the same card has replaced it
- **THEN** the failure changes nothing: it is news about a set the card has
  moved past, and the edit that superseded it reports its own fate. A rollback
  SHALL return the card to the tags the backend last *confirmed*, never to an
  optimistic value the backend has never seen

### Requirement: Archive and trash lifecycle
The feed SHALL support archive (`POST /v1/cards/:id/archive`), restore
(`POST /v1/cards/:id/restore`), and soft delete (`DELETE /v1/cards/:id`) via
swipe/context actions, with dedicated Archived and Trash views scoped by the
backend's view parameter.

#### Scenario: Archive then restore
- **WHEN** the user archives a card and later restores it from the Archived view
- **THEN** the card leaves and re-enters the active feed, matching backend state
  after refresh
