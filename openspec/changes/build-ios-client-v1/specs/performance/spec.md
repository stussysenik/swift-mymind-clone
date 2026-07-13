# Spec Delta: performance

## ADDED Requirements

### Requirement: Numeric performance budgets
The app SHALL meet, measured on a physical device in release configuration:
cold launch ≤400 ms to first frame (lab); scroll hitch time ratio <5 ms/s on
the full-corpus feed; zero hangs >250 ms in normal flows. MetricKit
(`MXAppLaunchMetric`, `MXAnimationMetric.scrollHitchTimeRatio`) SHALL be wired
for field telemetry, and a repeatable Instruments (Animation Hitches + SwiftUI
instrument) procedure SHALL be documented in the repo with recorded baseline
numbers.

#### Scenario: Budgets verified before handoff
- **WHEN** the v1 milestone is declared done
- **THEN** recorded measurements exist in the repo showing launch, hitch ratio,
  and hang numbers within budget, with the device and build configuration named

#### Scenario: Scroll regression gate
- **WHEN** the performance test suite runs
- **THEN** an `XCTOSSignpostMetric.scrollDecelerationMetric`-based test scrolls
  the feed fixture and fails on hitch regression beyond baseline

### Requirement: Progressive image pipeline
Feed images SHALL be downsampled to display size before decode, cached in
memory and on disk, prefetched ahead of scroll with cancel-on-scroll-away, and
SHALL never decode a full-resolution original for a grid cell. Every image slot
SHALL show a placeholder within one frame: a card-colored gradient shimmer on
first-ever load, upgraded to an on-device-computed ThumbHash cached after first
decode.

#### Scenario: No full-size decodes in the grid
- **WHEN** the feed is profiled while scrolling
- **THEN** decoded image buffers match cell display size (at scale), not source
  dimensions

#### Scenario: Instant placeholders on revisit
- **WHEN** the user scrolls to previously seen cards after app restart
- **THEN** cached ThumbHash placeholders render within one frame before the
  cached full thumbnail appears
