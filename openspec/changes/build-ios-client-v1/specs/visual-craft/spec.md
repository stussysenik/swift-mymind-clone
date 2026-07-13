# Spec Delta: visual-craft

## ADDED Requirements

### Requirement: Interruptible spring motion
All animations SHALL use the iOS 17+ spring API (`.spring(duration:bounce:)` or
presets) and remain interruptible and redirectable mid-flight per WWDC18 Fluid
Interfaces; gesture-driven transitions SHALL inherit gesture velocity. UI
animations SHALL complete within ~300 ms unless physically driven.

#### Scenario: Mid-flight interruption
- **WHEN** the user interrupts a running transition (e.g. grabs a dismissing
  detail view)
- **THEN** the element responds immediately from its current position and
  velocity with no jump or completion lock-out

### Requirement: Metal-shader polish layer
The app SHALL include purposeful GPU-backed visual effects using the SwiftUI
shader API and `MeshGradient` — at minimum an animated mesh-gradient enrichment
shimmer on pending cards and a `colorEffect`/`layerEffect` treatment in one
hero surface (graph or detail) — driven by `TimelineView` timestamps, escalating
colorEffect → distortionEffect → layerEffect only as needed.

#### Scenario: Enriching card shimmer
- **WHEN** a card is in `pending` enrichment
- **THEN** it shows the animated mesh-gradient shimmer, which cross-fades to
  content when enrichment lands

#### Scenario: Effects respect the frame budget
- **WHEN** shader-bearing views are profiled while scrolling on a 120 Hz device
- **THEN** the hitch budget in the `performance` capability still holds
