# Spec Delta: capture

## ADDED Requirements

### Requirement: Optimistic capture with enrichment polling
The app SHALL provide a capture flow (note text or URL) that creates the card
via `POST /v1/cards`, inserts it into the feed optimistically before the
response, and then polls the card's `enrichment_status` until it leaves
`pending`, updating the card in place as enrichment lands (title, tags,
summary, image).

#### Scenario: Save a URL
- **WHEN** the user saves a URL
- **THEN** a placeholder card appears in the feed immediately, shows a visible
  enriching state, and gains its scraped title/image/tags in place when the
  backend finishes — without a manual refresh

#### Scenario: Create fails
- **WHEN** the `POST /v1/cards` request fails
- **THEN** the optimistic card is removed and an error surface offers retry
  with the input preserved

#### Scenario: Enrichment fails
- **WHEN** enrichment ends in `failed`
- **THEN** the card remains usable with the user's original input and shows a
  quiet failed-enrichment indicator, never a broken or vanishing card
