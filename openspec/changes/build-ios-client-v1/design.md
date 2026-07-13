# Design — build-ios-client-v1

Decisions resolved by grilling + web research (July 2026). Each is closed unless
reopened explicitly.

## D1. Native Swift first; KMP deferred to act two
Nine attempts across stacks; the constraint is finishing, not framework reach.
KMP re-enters only with a real payload — an offline-first sync engine shared
with a future Android/Compose client — never as an HTTP-wrapper module (the
backend already owns search/enrichment/graph/dedupe; wrapping it in Kotlin buys
nothing and taxes Swift ergonomics). Expo/Flutter rejected: both erase the
SwiftUI craft signal this portfolio exists to demonstrate.

## D2. TCA 1.x (real library, not TCA-style)
`@Reducer` + `@ObservableState` + `TestStore` + `@Dependency`. Rationale:
unidirectional immutable state (`UI = f(state)`) as executable architecture,
exhaustive `TestStore` as the strongest iOS testing showcase, and the generated
OpenAPI client slots behind one `@Dependency` seam so every reducer tests
without the network. Homegrown reinvention rejected as worse and less legible
to reviewers.

## D3. iOS 18.0 minimum
Dev device is iOS 18.0. This grants `MeshGradient`, `.navigationTransition(.zoom)`,
SwiftUI Metal shaders (iOS 17+), iOS 17 spring API. It excludes Apple Foundation
Models (iOS 26 + Apple Intelligence hardware) — recorded as a roadmap item, not
built now.

## D4. Inference is server-brokered, always
The AI story runs through `mymind-api`'s existing chain (Cerebras strict
json_schema → NVIDIA NIM → deterministic heuristic) and endpoints: `/v1/weave`,
`/v1/cards/:id/similar`, enrichment status on cards. Calling Cerebras directly
from the app was rejected: keys inside an iOS binary are extractable, and the
repo's data-access spec forbids credentials here. The client's showcase is the
*surface*: optimistic UX over async enrichment, honest failure states (weave
502s deliberately — no fake fallback), similar-cards as a first-class detail
section.

## D5. Graph is a hand-rolled pure function
Force-directed simulation implemented as a pure, deterministic, testable Swift
function `(GraphState, dt) -> GraphState` (velocity Verlet + Barnes-Hut only if
measurement demands), rendered via SwiftUI `Canvas` inside `TimelineView`.
No graph library: the simulation IS the DAG/algorithms interview artifact.
`GET /v1/graph` supplies nodes + typed edges (semantic/tag/manual/temporal).

## D6. Visual craft stack (research-verified)
mymind's own iOS Metal pipeline is undocumented publicly; their observable
polish (60fps.design captures) is reproducible with: animated `MeshGradient`,
small `colorEffect`/`layerEffect` shaders driven by `TimelineView` timestamps
(escalate colorEffect → distortionEffect → layerEffect only as needed; tight
`maxSampleOffset`; `drawingGroup()` only on measured problems), and
interruptible springs per WWDC18 Fluid Interfaces. References: WWDC24 10151,
WWDC26 322, Inferno (twostraws).

## D7. Performance budgets (research-verified numbers)
- Cold launch ≤400 ms to first frame, lab (WWDC19; Apple launch-time doc).
- Scroll hitch time ratio <5 ms/s (Apple tech talk 10855); frame budget 8.33 ms
  on 120 Hz ProMotion.
- Zero hangs >250 ms (Apple responsiveness doc).
- Field telemetry via MetricKit (`MXAppLaunchMetric`,
  `MXAnimationMetric.scrollHitchTimeRatio`); lab via Instruments Animation
  Hitches + SwiftUI instrument; CI regression via
  `XCTOSSignpostMetric.scrollDecelerationMetric`.
- Images: downsample-to-cell-size before decode, memory+disk cache, prefetch
  with cancel-on-scroll-away (Nuke sanctioned as the one image dependency);
  placeholder = card-colored gradient shimmer, upgraded to on-device-computed
  ThumbHash cached after first decode (backend sends no hash; computing on
  first load keeps this client-only).

## D8. Scope guards
~3k-card personal corpus; no pagination heroics beyond what `/v1/cards` offers.
Single dependency budget: TCA, swift-openapi-generator/runtime, Nuke. Anything
else must displace one of these in review.
