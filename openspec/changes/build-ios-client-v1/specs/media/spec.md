# Spec Delta: media

The product is a data project rendered well. What the user saves is *media*, and the app is
judged on how faithfully it shows that media and how it feels to touch it. Cropping media to a
uniform box, or making it wait behind a grey rectangle, is not a cosmetic shortfall here — it is
the app failing at the one thing it does.

## ADDED Requirements

### Requirement: Media keeps its original format
The app SHALL render media at the aspect ratio of the original. It SHALL NOT crop, letterbox, or
otherwise normalise media into a uniform tile shape.

A photograph's proportions are part of what was saved. A wall of identically-shaped rectangles is
a filing cabinet; a wall of things at their own size is a mind.

The contract carries no image dimensions (`Card` has `image_url` and nothing else), so the true
shape is not knowable before the first decode. The app SHALL therefore learn it on first decode
and keep it, rather than choosing a shape on the media's behalf.

#### Scenario: A portrait photograph is portrait
- **WHEN** a card whose media is 1200×1600 is rendered in the feed
- **THEN** its tile is 4:3 *tall*, not the feed's default shape, and no part of the image is
  cropped away

#### Scenario: A panorama is not a square
- **WHEN** a card whose media is 1600×900 is rendered
- **THEN** its tile is short and wide, and the masonry column packs the cards below it against
  that real height

### Requirement: Media memory
The app SHALL persist, per card, what it learned the first time it decoded that card's media: the
media's true aspect, and a thumbnail small enough to be free (≤32px on the long edge).

This memory is data, not view state. The layout reads it; no view owns it.

Notably this is **not** ThumbHash. ThumbHash exists to be tiny *over the wire* — bytes a server
sends so a client can paint a blur before the image downloads. This contract has no such field,
so any hash would be computed here, from an image already downloaded in full — meaning its
compactness, the entire reason it exists, buys nothing a small cached thumbnail does not. The
right home for a transmitted hash is the backend's enrichment step, where one computation would
serve every client before the first byte of media; that is a contract change and is out of scope
for this client.

#### Scenario: A card seen once is never a grey box again
- **WHEN** a card whose media has been decoded before appears again — on a later scroll, after a
  memory-cache eviction, or on a subsequent launch
- **THEN** its remembered thumbnail is shown, blurred, immediately, and resolves into the full
  media when it decodes

#### Scenario: Layout does not reflow for media it has seen
- **WHEN** a card whose media has been decoded before is laid out
- **THEN** its tile is given the media's true height *before* the media is drawn, and the column
  below it does not shift when the pixels arrive

#### Scenario: The one honest guess
- **WHEN** a card whose media has never been decoded is laid out
- **THEN** the feed reserves a default shape, corrects it once when the media lands, and never
  guesses that card's shape again

### Requirement: Total visual observability of a medium
Any medium SHALL be openable into a viewer that shows it whole and lets the user examine it
completely: pinch-to-zoom with pan, double-tap to zoom, and zoom past fit into the media's real
resolution.

Reaching the viewer SHALL use a zoom navigation transition from the tile itself
(`.navigationTransition(.zoom)` / `.matchedTransitionSource`), so the medium the user touched is
visibly the medium that opens — the thing grows out of the wall rather than being replaced by a
new screen.

#### Scenario: Examine a medium
- **WHEN** the user taps a card's media
- **THEN** it zooms from its tile into a viewer, where pinch and pan explore it at full
  resolution, and dismissing it returns it to the tile it came from

#### Scenario: Dismiss by dragging the medium away
- **WHEN** the user drags the medium downward in the viewer
- **THEN** it follows the finger with rubber-banding, dims its surroundings proportionally, and
  either settles back or flies home to its tile depending on the gesture's velocity — the
  gesture is interruptible and reversible at any point

### Requirement: Visual indicative trails
Every interactive surface SHALL indicate itself. The app SHALL render distinct hover, focus, and
pressed states — the affordance trail carried over from the web (Redwood/Next.js) surface of this
product, adapted to touch, pointer, and keyboard.

- **Pressed:** a scale/opacity response with haptic feedback, tracking the touch rather than
  firing after it.
- **Hover:** on pointer devices (iPadOS, Catalyst, Vision) a card lifts and its media scales
  fractionally within its own frame.
- **Focus:** keyboard/Full Keyboard Access focus draws a visible ring on the same geometry as the
  card, never a system default rectangle mismatched to the tile's corners.

#### Scenario: A card says it can be touched
- **WHEN** the user presses a card
- **THEN** it responds under the finger immediately (scale + haptic), and releasing outside the
  card returns it to rest without activating

#### Scenario: A card says where you are
- **WHEN** the user moves a pointer over a card, or focuses it with a keyboard
- **THEN** the card renders its hover/focus state on the card's own rounded geometry

### Requirement: Motion physics
Transitions and gestural responses SHALL use spring physics with velocity handed in from the
gesture, and SHALL be interruptible mid-flight — a medium being dismissed can be caught and
thrown back. Motion SHALL be suppressed (not merely slowed) under Reduce Motion.

#### Scenario: A gesture is caught mid-flight
- **WHEN** the user flicks a medium toward dismissal and grabs it again before it lands
- **THEN** the animation is redirected from its current position and velocity, with no snap or
  restart
