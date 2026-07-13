# Spec Delta: graph-view

## ADDED Requirements

### Requirement: Hand-rolled force-directed graph
The app SHALL render `GET /v1/graph` (nodes + typed edges:
semantic/tag/manual/temporal) as a force-directed graph whose simulation step is
a pure, deterministic Swift function `(GraphState, dt) -> GraphState`, unit
tested for convergence and determinism, rendered with SwiftUI `Canvas` driven by
`TimelineView`. No third-party graph library.

#### Scenario: Simulation is a tested pure function
- **WHEN** the simulation step runs twice from the same state and dt
- **THEN** it produces identical output, and unit tests assert convergence
  (kinetic energy decreasing below a threshold) on a fixture graph

#### Scenario: Graph renders live data
- **WHEN** the user opens the graph view
- **THEN** nodes and typed edges from the backend render, settle, and remain
  interactive (pan, zoom, drag a node with the simulation responding)

### Requirement: Graph-to-card navigation
Tapping a node SHALL navigate to that card's detail view.

#### Scenario: Node opens card
- **WHEN** the user taps a node
- **THEN** the corresponding card detail opens via the standard navigation
  transition
