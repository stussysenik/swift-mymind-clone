# Spec Delta: graph-view

## ADDED Requirements

### Requirement: Hand-rolled force-directed graph
The app SHALL render the cards it holds as a force-directed graph whose simulation
step is a pure, deterministic Swift function `(GraphState, dt) -> GraphState`, unit
tested for convergence and determinism, rendered with SwiftUI `Canvas` driven by
`TimelineView`. No third-party graph library.

The simulation SHALL be integrated at a **fixed timestep** — the renderer accumulates
real elapsed time and spends it in whole steps — so that the same corpus settles into
the same layout on any refresh rate, and a dropped frame costs the layout nothing.

The forces SHALL be **annealed** on a schedule, so that the layout is frozen within a
bounded number of steps for any graph. Convergence is therefore a guarantee with a
number attached rather than an outcome that happened to be observed.

#### Scenario: Simulation is a tested pure function
- **WHEN** the simulation step runs twice from the same state and dt
- **THEN** it produces identical output, and unit tests assert convergence
  (kinetic energy at rest below a threshold) within the annealing bound on a fixture
  graph — and assert that the bound holds whatever the shape of the graph

#### Scenario: Graph renders live data
- **WHEN** the user opens the graph view
- **THEN** the cards of the shelf and the edges between them render, settle, and remain
  interactive (pan, zoom, drag a node with the simulation responding to it)

### Requirement: An edge is a fact the card already carries
Every edge the client draws SHALL be a fact already present on a card — never a
similarity computed or guessed client-side (D4: inference is server-brokered, always).

The client SHALL derive:
- **tag** edges, between cards sharing a tag, weighted by the rarity of that tag
  (`log(N/df)`), so that a tag carried by every card contributes zero and joins nothing;
- **manual** edges, from a woven card's `metadata.sources`, which names the cards the
  user asked to be woven together.

The client SHALL NOT derive **semantic** edges. It SHALL request the backend's edges
from `GET /v1/graph` whenever the graph is opened and merge any it receives, so that
semantic edges appear with no client change on the day the backend emits them.

The client SHALL NOT derive **temporal** edges: proximity in capture time is not a claim
that two cards are about each other.

#### Scenario: A tag everything carries connects nothing
- **WHEN** a tag is present on every card in the corpus
- **THEN** no edge is drawn from it, and the graph does not degenerate into a complete
  graph in which every card is joined to every other

#### Scenario: The backend's edges are merged, not replaced
- **WHEN** `GET /v1/graph` returns edges naming cards the client holds
- **THEN** they are rendered as the kind the server calls them, taking precedence over
  the client's own reading of the same pair

#### Scenario: The backend's silence is not a failure
- **WHEN** `GET /v1/graph` returns no edges, or cannot be reached at all
- **THEN** the graph still renders the connections the cards themselves describe, and no
  failure state is shown — the server's edges are additive

#### Scenario: A mind with nothing in common says so
- **WHEN** the cards on the shelf share no connection
- **THEN** the nodes still render, and the app says that nothing connects them yet —
  which is neither an error nor an empty graph

### Requirement: Graph-to-card navigation
The nodes SHALL be the cards the app holds, so that a node *is* a card rather than a
copy of one. Tapping a node SHALL open that card's detail view, and an edit made there
SHALL be an edit to the card the shelf holds.

Because a `Canvas` has no accessibility children of its own, each node SHALL be exposed
as a real accessibility element, labelled with the card it stands for.

#### Scenario: Node opens card
- **WHEN** the user taps a node
- **THEN** the corresponding card detail opens via the standard navigation transition

#### Scenario: A node is reachable without sight
- **WHEN** VoiceOver (or a UI test) traverses the graph
- **THEN** every node is an element that can be found by the card it stands for, and
  activated to open that card
