# Spec Delta: graph-view

## ADDED Requirements

### Requirement: Three-dimensional graph rendering
The graph SHALL offer a 3D mode, toggleable from the 2D view, rendering the
same card-nodes and edges via SceneKit with orbit/pinch camera control and
node hit-testing into card detail. The force simulation SHALL be one
implementation generalized over 2D/3D vectors (2D as the z-frozen case) so
annealing, fixed-timestep integration, and the convergence bound hold in both.

#### Scenario: One simulation, both dimensions
- **WHEN** the simulation test suite runs
- **THEN** determinism and convergence-within-`coolingSteps` are asserted for
  2D and 3D through the same code path

#### Scenario: 3D interaction stays within budget
- **WHEN** a 500-node graph is orbited and zoomed in 3D mode on device
- **THEN** the interaction holds 60fps (measured and recorded in the repo)
