# Spec Delta: intelligence

## ADDED Requirements

### Requirement: Server-brokered inference only
All LLM/embedding intelligence SHALL be consumed through `mymind-api` endpoints
(`/v1/weave`, `/v1/cards/:id/similar`, card `enrichment_status`). The app SHALL
contain no inference provider keys and make no direct calls to Cerebras, NVIDIA,
or any model API.

#### Scenario: No provider credentials on device
- **WHEN** the app binary and repo are inspected
- **THEN** no inference API keys or provider endpoints exist; the only AI
  transport is authenticated `mymind-api` calls

### Requirement: Weave
The app SHALL let the user select 2–12 cards and synthesize them into a new
note card via `POST /v1/weave`, showing the synthesized card on success and an
honest failure state on 502 (the backend deliberately has no fallback).

#### Scenario: Weave succeeds
- **WHEN** the user selects three cards and confirms weave
- **THEN** the new note card appears in the feed and opens in detail

#### Scenario: Weave fails honestly
- **WHEN** the backend returns 502
- **THEN** the UI states synthesis failed and offers retry — no fake local
  synthesis, no silent drop

### Requirement: Similar cards
Card detail SHALL show a "similar" section fed by `GET /v1/cards/:id/similar`
(vector KNN), navigable to each neighbour.

#### Scenario: Similar section renders
- **WHEN** the user opens a card that has semantic neighbours
- **THEN** similar cards render in the detail view and tapping one navigates to
  its detail
