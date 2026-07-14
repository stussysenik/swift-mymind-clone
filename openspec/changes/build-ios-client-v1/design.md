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
  placeholder = gradient shimmer on first sight, remembered thumbnail thereafter
  (see D9).

## D8. Scope guards
~3k-card personal corpus; no pagination heroics beyond what `/v1/cards` offers.
Single dependency budget: TCA, swift-openapi-generator/runtime, Nuke. Anything
else must displace one of these in review.

## D9. Media memory, not ThumbHash (supersedes the ThumbHash line in D7)
ThumbHash exists to be tiny **over the wire**: 25 bytes a server sends so a
client can paint a blur before the media downloads. Our contract has no such
field — `Card` carries `image_url` and nothing else — so a hash would have to be
computed here, from media we have by then already downloaded in full. Its
compactness, the entire reason it exists, buys nothing that a small cached
thumbnail does not; what it would cost is ~250 lines of hand-rolled DCT.

So the client keeps a **media memory** instead: on first decode, per card, the
media's true aspect and a ≤32px thumbnail, persisted in Caches (regenerable, so
the OS may reclaim it). Built on ImageIO — no new dependency, no new math.

This is not a downgrade of the ThumbHash idea; it is the same idea sized to what
this app can actually know. The aspect is the half that matters most, and
ThumbHash never carried it at all. The correct home for a *transmitted* hash is
the backend's enrichment step, where one computation serves every client before
the first byte of media — a contract change, deliberately out of scope here and
recorded as the follow-up.

## D10. Media fidelity over layout uniformity
This is a data project with a rendering surface, and the media *is* the data.
Media renders at the original's aspect ratio, never cropped to a uniform tile —
the proportions of a saved thing are part of the thing. The layout consequence
(the feed cannot know a card's height until it has seen the media once) is paid
for by D9's memory rather than avoided by cropping: guess once, correct once,
never guess that card again.

## D11. Interaction is the product surface
The Redwood/Next.js version of this product carried **visual indicative trails** —
hover, focus and active affordances that show what is interactive and where you
are — and the native app owes the same, adapted to touch, pointer and keyboard.
Per-medium zoom with total visual observability (pinch/pan to real resolution,
zoom navigation transition from the very tile touched, interruptible
drag-to-dismiss with velocity handed in) is a **requirement**, not a polish pass
deferred to §8. See `specs/media/spec.md`.

## D12. The card is the surface; the medium is within it
Tapping a tile opens the **card**, not its picture. Before the detail existed the
tile opened the media viewer directly, which was defensible while media was all
there was — but it left text-only cards dead to the touch, and it put the medium
where the card belongs. The nesting is now the honest one: the tile grows into the
card (zoom transition from the tile), and the medium inside the card grows into the
viewer (zoom transition from the medium). Both surfaces keep their transition, every
card is openable, and the medium opens from the thing it is actually part of.

## D13. Optimistic writes anchor on the server's last word
An optimistic edit puts the user's truth on screen immediately and tells the server
afterwards. Two rules make that honest rather than merely fast:

1. **A rollback returns the card to what the backend last *confirmed*** — not to
   whatever the card showed a moment ago, which may itself be an optimistic guess
   the backend never saw. The anchor starts as the card the shelf handed us (already
   server truth) and moves forward only on a confirmed write.
2. **A settlement carries the set it is about.** A failure that arrives after the
   user has typed past it is news about a set the card has already moved on from,
   and it changes nothing — the edit that superseded it reports its own fate.
   Cancellation is a request to stop, not a guarantee of silence, so the guard is in
   the reducer rather than in the effect's lifetime.

What remains genuinely unknowable: a cancelled request may already have landed
server-side, leaving the anchor one step staler than the truth. That self-corrects on
the next load of the shelf, and no amount of client-side bookkeeping can do better
without a re-read the contract does not make worth its round trip.

## D14. A masonry tile is not a list row
The spec asks for archive/restore/delete by "swipe/context actions", and SwiftUI's
`.swipeActions` exists **only inside a `List`**. The feed is two `LazyVStack`s, because
a masonry wall is the whole point of it (§3.1) — so there is no row to slide, and a tile
sliding sideways in a two-column wall slides over its neighbour.

The moves therefore live in a **context menu** on the tile — the long press Photos and
Files answer to, which is what the platform gives a *grid* cell — and in the open card's
own menu, because the card is the surface (D12) and a card you are holding should not be
harder to archive than one you are merely looking at. Both are the same view over the
same `Lifecycle.moves`, so neither surface knows the rules. VoiceOver reads a context
menu as the card's available actions, so the affordance costs nothing to get right.

Which moves a shelf offers is data on the shelf, not a switch in a view:
active offers archive and trash, archived offers restore and trash, and **the trash
offers only restore** — the contract has no purge, `DELETE` is what *puts* a card there,
so "delete forever" is a promise this client cannot keep. Recorded as task 3.4a rather
than faked.

## D15. A card leaves on the user's word; the shelf says so on the server's
A move is optimistic in the half that is the user's truth and honest in the half that is
the server's:

1. **The card leaves the shelf the instant they say so**, and the app remembers *where it
   stood*. A refusal puts it back at that index — a card that fails to archive and
   reappears at the bottom of the feed has been moved twice, and only one of those moves
   was the user's.
2. **The "Archived · Undo" toast appears only once the server has agreed.** It is a claim
   about what the server now holds, and offering to undo a write that may never have
   happened is the exact incoherence D13 was written about — undoing an in-flight write
   would mean cancelling it, and cancellation is a request to stop, not a guarantee of
   silence.
3. **Undo is not the inverse of the move; it is the shelf's homecoming.** `restore` clears
   *both* the archived and deleted marks, so it does not put a card back where it came
   from — it puts it in the feed. Returning a card to the archive therefore takes two
   words (`restore`, then `archive`), and the shelf is what knows which words those are.
   The move that was made does not come into it.

Two guards keep the departure honest against the page walk and the shelf switcher:
a page still carrying a card the user has already archived does not put it back (the walk
does not get to overrule them), and a refusal that arrives after they have left the shelf
changes nothing — there is no longer a shelf to put the card back onto, and the next load
of that shelf is where they will learn the card is still on it.

## D16. A draft is not a card with a made-up id
Capture is optimistic: the thing you saved is on the wall before the server has heard of
it. The obvious way to do that is to mint a client-side id, build a `Card`, and swap it
for the real one when the POST answers. That is wrong, and the reason is worth stating.

**A card is a thing the backend holds.** Every sentence the app can say about one —
archive it, tag it, open it, ask what became of its enrichment — is addressed to the
backend *by the id the backend gave it*. A placeholder wearing an invented id is a card
you can archive into a 404, tag into a 404, and whose identity changes under the user's
thumb the moment the real one arrives (a `matchedTransitionSource`, an open detail sheet,
and a `LazyVStack`'s diff all key on that identity).

So the placeholder is a **`Draft`**: its own type, its own `UUID`, held in `drafts` rather
than in `cards`. It cannot be opened, moved or tagged — not because those are unimplemented
but because there is nothing to address them to. It renders at the head of the first column,
which is exactly where the masonry puts the newest card, so it is standing where the thing
it stands for is about to be. When the server names the card, the draft goes and the `Card`
takes its place with a **stable** identity — which is what lets enrichment land *in place*
under an open detail sheet without closing it.

Three consequences:

1. **The client never guesses a card's type.** A capture is a link or a note, because those
   are the only two things a client can honestly tell apart. That a link is a video, a
   product, a book is read off the page — and reading pages is the backend's job (D4). A
   bare `example.com` is therefore a *note*: prepending `https://` would be the app quietly
   saving something the user did not type.
2. **A refused save gives the words back.** The draft goes (it never was), the compose sheet
   returns holding exactly what the user typed, and Save is one tap away. A capture that
   eats what you wrote is worse than one that fails.
3. **The poll is a read, and a read never overrules a write.** Enrichment landing on a card
   the user has archived does not resurrect it, and enrichment landing on a card whose tag
   is still in flight does not un-type the tag — the unconfirmed edit stands and settles on
   its own terms (D13).

## D17. The first page alone; the rest of the shelf at once
The page walk used to be strictly serial: ask, paint, ask, paint. A 3k corpus is fifteen
pages, and fifteen round trips one after another is a feed the user *watches arrive*.

The first page still goes out alone, because it is the only page anybody is waiting on and
nothing else deserves a round trip until it has painted. After that the shelf is a fixed
corpus and the only thing between the user and all of it is latency, so the rest go out
`pageWindow` (5) at a time — three windows instead of fifteen trips. Five, not more,
because `URLSession`'s default per-host limit is six: asking for more would queue them
behind each other while looking like it hadn't.

Two things this pays for. Pages are handed on **in order**, whatever order they come back
in — the shelf is newest-first and the wall is packed in that order, so a page appended out
of turn would arrange the corpus in a way the backend never said. And the window asks
**past the end** of the shelf: pages beyond the last come back empty rather than wrong, and
an empty page is the cheapest answer the backend can give — cheaper than a round trip spent
asking whether to ask.

## D18. A search is not a shelf
`GET /v1/search` takes no `view`. That is the contract saying something, not forgetting
something: a search reaches the **whole mind**, and its answer can carry a card from
anywhere — the archive, the trash, a page the walk has not reached. The seeded backend
proves it: searching the feed returns an archived card among the neighbours.

Three things follow, and each is a rule rather than a workaround.

**1. A card has one home.** The shelf holds the cards of the shelf; a search holds only
the cards the shelf has *not* got. Every read and every write resolves shelf-first, so a
card that turns up in both is one card — read once, written once, rendered once. The
alternative (search keeps its own copies) is two cards: tag one from a search result,
close the search, and the tag is missing from the feed. Not a bug to be fixed by
remembering to update two arrays — a bug made *impossible* by there only being one.

**2. A search offers no moves.** A move is a sentence about a shelf — "take this off the
feed" — and a search is a question about the whole mind. Its answers are not standing on
any shelf, so offering to archive one would be the app guessing which shelf the card is on.
A card with no moves gets **no context menu at all**, not an empty one. Its *tags* are still
its own: a tag is a fact about the card, a move is a sentence about a shelf. (The contract
does in fact say — `archived_at`, `deleted_at` — and reading it onto `Card` is what would
let a search move cards. Recorded as 5.3, not faked.)

**3. Stepping onto a shelf ends the question.** The answer was resolved against a shelf
that a shelf-switch tears down; half of it would quietly stop resolving and vanish.

**The debounce and the cancellation are one mechanism.** The pause and the request live in
the same effect under the same cancellation id, `cancelInFlight`. A keystroke arriving mid-
flight kills the sleep and the request together — so there is only ever *one* question out,
and it is the last one asked. The results cannot arrive out of order because there is
nothing to arrive out of order with. What survives is D13's residue: cancellation is a
request to stop, not a guarantee of silence, so an answer already on its way home still
lands — which is why the answer **carries the question it is about**, and an answer to
anything but the question on screen is not an answer at all.

**Four screens, not one.** Nothing asked, nothing answered *yet*, answered with nothing,
answered with something. A search that could not reach the server has an empty answer too,
and rendering *that* as "nothing matches" would blame the corpus for the network — so a
failed search does not move `asked`, does not take away the last answer, and says which of
the two it is.

**The exact/related split is shown, not merged.** The backend returns one list plus the ids
of the cards the words are literally *in*. Merging them into one wall would leave the user
staring at a card with none of their words on it, unable to tell whether the search is clever
or broken. Two headed sections; each keeps the backend's own ranking within it.

## D19. The backend declares edges and writes none, so an edge is a fact the card carries
`GET /v1/graph` returns nodes and typed edges (semantic/tag/manual/temporal). Verified
against a live, seeded backend: it returns **21 nodes and zero edges** — none on card
creation, none after enrichment, none after a weave. The edge table has the right shape
in the contract and nothing writing to it. `POST /v1/weave` does not create an edge at
all; it creates a *card*, tagged `woven`, whose `metadata.sources` names its parents.

A force-directed graph with no edges is a repulsion cloud: it has no structure to reveal,
and shipping one would be a facade. So the rule, which is D18's rule one level up:

**Every edge is a fact already on the card.** Never a similarity this client guessed.

- **tag** — two cards sharing a tag, weighted `log(N/df)`. A tag on *every* card scores
  `log(1) = 0` and joins nothing, which is the correct answer arrived at by arithmetic
  rather than by a threshold somebody tuned. This is not decoration: on the seeded corpus
  `fixture` sits on all six cards, and counted naively it produces a complete graph — 15 of
  15 possible edges, all equal, a hairball that says precisely nothing. IDF deletes it and
  leaves the one real connection standing.
- **manual** — a woven card's `metadata.sources`, read off a field this client dropped on
  the floor until now (the same move as 5.3's `archived_at`). The least deniable connection
  in the system: a person asked for it. Weighted `log(N/2)` — the score a tag would earn if
  it sat on exactly these two cards and nothing else — because that is precisely what a
  weave *is*. Which means **one currency for every kind**: weight is *how surprising the
  connection is*, and no kind needs its own stiffness knob.
- **semantic** — the server's, and it has never yet had one to give. Asked for on every
  open, merged when it arrives, changing nothing above the seam. Not faked (task 6.3).
- **temporal** — refused. Two cards saved the same afternoon are not thereby about each
  other, and an edge that says so would be this client guessing.

**The nodes are the cards, not the contract's nodes.** A graph node carries an id, a title
and a type — no tags — so it can be neither connected to anything nor opened. A dot you
cannot join and cannot tap is not a node; it is a smudge. Which means the graph is drawn
over the shelf, and a node **is** the card: tapping one opens the card the shelf already
holds, and a tag edited there is edited there (D18's one-home rule, for free).

**The simulation is annealed, and that is what makes convergence a claim.** Forces scale by
an `alpha` that cools every step, so the layout is frozen after `coolingSteps` — 240, four
seconds — *whatever the graph*. Measured without it, the same fixture wandered through a
saddle and was still visibly drifting 1,600 steps in. Annealing turns "it converged when we
ran it" into a bound the test asserts. Picking up a node reheats it.

**The simulation is integrated at a fixed timestep, and does not know what a frame is.** A
120 Hz iPad, a 60 Hz phone and a dropped frame each hand you a different `dt`; integrating
against that would settle the same mind into a *different picture* on each, and no test
could pin it. The renderer accumulates real time and spends it in whole `1/60` steps.

**It lives in the view, not the store.** Where a node has drifted to is not a fact about the
user's mind — it is a fact about a picture of it, changing sixty times a second. In TCA it
would diff the entire feed every frame to animate something no other screen can see.

**O(n²), measured rather than assumed** (D5 said Barnes–Hut only if measurement demands).
Release: **0.49 ms** for 500 nodes against a 16 ms frame. The cost is quadratic, so: ~2 ms
at 1k, ~8 ms at 2k, ~17 ms at 3k — *over* budget on the corpus the performance spec names.
The measurement has come back and it says a quadtree is owed at around two thousand cards
(task 6.3). It is not owed today.

## D20. A card is held once: the shelf, and the pen

Written down late — §5 and §7 were built on it and cited it, and it belonged here from the first
of them.

A search reaches the whole mind (D18) and so does a neighbourhood: both hand back cards the shelf
is not holding — archived ones, trashed ones, cards on pages the walk has not reached yet. Those
cards have to live somewhere. The obvious somewhere is *in the question* — the search owns its
results, the open card owns its neighbours — and it is wrong, for a reason that only shows up one
step later: the neighbours of an open card are themselves openable, and *their* neighbours after
that. A pen belonging to the question would evict the card the user was standing on the moment they
stepped to the next one.

So there is **one** pen (`State.found`), it outlives any single question, and a card enters it once
and is never overwritten. Lookup is the shelf first, then the pen (`State.card(_:)`), and the
shelf's copy always wins — so a card that turns up in both is still *one* card: read once, written
once, rendered once. That is what makes a tag typed on a card the search found, and the same card
sitting on the feed underneath, the same tag on the same card rather than two views drifting apart.

## D21. A move is a fact about where the card is, not about the wall it is drawn on

Which shelf a card can be sent to is a question about *that card* — is it on the feed, is it
archived, is it in the trash. It is not a question about the screen it happens to be drawn on. So
`moves(for:)` is asked per card, and every wall in the app asks it: the feed, the search results,
the neighbours under an open card.

The whole of the app's move logic then falls out of that one sentence rather than being decided
screen by screen. A card the shelf is not holding (D20) is on no shelf this client can name, so it
is offered no moves and its open card grows no menu — not as a special case for search, but because
`moves(for:)` truthfully answers "nowhere to send it *from*". Its tags stay editable, because a tag
is a fact about the card and a move is a sentence about a shelf.

And it is what makes the bottom of the feed unambiguous. The undo toast is an offer about a move;
the weave bar exists only while the user is choosing — and choosing is a **mode** in which no move
can be made. So the two can never want the same place at the same time. That is not a layout rule
enforced by a z-order; it is a thing that cannot happen, which is why nothing in the code checks
for it.

## D22. Motion is a vocabulary, not eight numbers

Before the craft pass there were eight springs across five files — `response: 0.35`, `0.3`,
`0.28`, `0.25`, `0.4`, `0.5` — each tuned where it stood, on a different day, by nobody in
particular. Which meant a press on a card and a press on a node moved differently for no reason
anyone had *decided*. And every one of them repeated `reduceMotion ? nil : …`, so the accessibility
promise was re-made at each call site and could be forgotten at exactly one.

`Motion` is five named animations — `press`, `reveal`, `settle`, `survey`, `fade` — written in the
duration/bounce API the spec names, because those are the two questions a designer actually asks:
how long, and how much does it overshoot. A call site now says *what kind of motion this is*
instead of guessing at constants. Reduce Motion is honoured once, inside a `.motion(_:value:)`
modifier, so it cannot be forgotten in the sixth place.

The springs are the point, not the styling: a spring is redirectable mid-flight — retarget it and
SwiftUI carries the current velocity into the new animation, which is what makes a card grabbed
while it is still settling continue from where it *is*. A timing curve cannot do that, which is why
even the cross-fade is a spring with zero bounce rather than an `easeOut`.

**Velocity is the half a spring cannot infer.** A gesture knows how fast the thing was moving when
the finger lifted, and that number dies on the floor unless it is handed on — so a fast flick and a
slow drag released in the same place settle identically, the medium stopping dead the instant the
finger leaves. That is the "animation, not physics" tell. `Motion.handoff` converts a gesture's
velocity into the unit a spring speaks (fractions of the remaining journey per second, signed toward
the target) and `interpolatingSpring` takes it. It is the one piece of §8 that is a fact rather than
a taste, so it is the one piece with tests.

## D23. The mesh says a card is being read, and stops when the reading stops

A pending card's surface is an animated `MeshGradient` blooming in the accent; it cross-fades to the
flat card the moment enrichment lands. The stopping is what makes the motion mean anything — a
shimmer that never ends is a decoration, and a shimmer that ends is a status. A draft wears the same
surface for the same reason: something is being done to it.

It is on the **card surface** and not on the media placeholder, which is a frame-budget decision as
much as a design one. A wall of loading images is dozens of cells at once, and a shader apiece there
is a bill paid on every scroll for something no one can see over the cheap sweep already in
`Shimmer`. Cards being enriched are the handful the user just saved. The `performance` spec asks for
a gradient shimmer on first sight of media; `visual-craft` asks for a mesh on pending enrichment.
They are two different claims about two different waits, and they get two different surfaces.

## D24. The hero shader is the simulation's own temperature

The graph is drawn on a `colorEffect` substrate whose agitation is `alpha` — the annealing
temperature from D19 that decides how much of the forces still apply. The ground moves while the
layout is searching for its shape, stills when the forces cool, and stirs again under a node the
user picks up, because a held node is precisely what reheats the simulation. The picture and the
physics are one fact told twice, which is the difference between a background that means something
and a background that is merely animated.

It costs nothing when nothing is happening: it is driven by the graph's existing `TimelineView`,
which already pauses when the layout settles, so a mind at rest renders no frames.

A `colorEffect` and not a `layerEffect` — the cheapest of the three kinds, and it is the one this
needs, because the field is a function of position and time and never samples a neighbouring pixel.
Escalating past what an effect requires is how a polish layer becomes a performance problem.

**Two things the screen said and no test could.** The first version composited *additively*, which
is mathematically a lighten and visually nothing at all in light mode: white is already the most a
channel can be. It is a `mix` toward the accent instead, which tints a light surface and brightens a
dark one — the same gesture in both. The second: SwiftPM does not compile Metal. It copies the
`.metal` into the resource bundle and there is no `default.metallib` at the other end (verified —
the bundle contained the source file). So the shader lives in the **app target**, which does compile
it, and `ShaderLibrary.default` finds it there. The view stays in the package; the shader is a
resource of the thing that actually has a Metal pipeline.

## D25. A theme is two palettes, because a colour is not one colour

The spec asks for two things that look independent and are not: the app respects the system's
light/dark appearance, *and* the user authors the colours. One set of role colours cannot do both.
An authored `background: #FFFFFF` is not a dark mode — it is a white app on a phone that asked for
black, and the user who asked for black asked the operating system, not us.

The tempting escape is to hold one palette and **derive** the other: rotate the lightness, invert,
mix toward the opposite end. That is the app inventing colours the user never picked, and it is the
same refusal as D16 — prepending `https://` would be the app quietly saving something the user did
not type, and darkening `#9A6234` to something it likes better is the app quietly authoring
something the user did not choose. A theme's colours are exactly the numbers the user picked.

So **both sides are authored, always.** A `Theme` holds a `light` and a `dark` `Palette`; presets
ship both, a fork copies both, and "new" is a fork of the default rather than a blank page — because
a colour the user has not picked yet still has to *be* something on screen, and the honest something
is the one the app shipped. Nothing is ever derived, so nothing is ever guessed. The editor authors
one side at a time and seeds itself with the side the user is looking at, and the contrast guard
reports on **both** — a theme is illegible in the appearance the *reader's* phone is in, not the
one its author happened to be in.

The consequence that pays for it: `ResolvedTheme` — one palette, flattened for the appearance
actually on screen — is what every view reads. No view knows there are two.

## D26. The theme is the root's, not the session's; and you edit the one you are wearing

Two placements, one decision each.

**The theme lives at the root**, beside `MediaMemory` and for the same reason: two copies of it
would disagree about what colour the app is. It sits *outside* `session` deliberately — a theme is
the user's, not the session's. Signing out empties the app of cards; it does not repaint it. It is
resolved into the environment exactly once, in `AppView`, and that single line is the whole of "no
view owns a colour": everything downstream can only *ask*. Persistence is `.documentsDirectory`, not
Caches, because an evening spent on a palette is not regenerable and the OS may reclaim a cache
whenever it likes. The presets are **not** in the file — they live in code, so a preset can be fixed
or added by a later version of the app and reach everyone, and a corrupt file costs the user nothing
they made.

**The editor edits the theme you are wearing.** There is no "theme open in the editor" separate from
"theme that is on": selecting a theme puts it on, and the colours you drag are the app's colours
while you drag them. This is not a shortcut around the live-preview requirement — it *is* the
requirement, arrived at by deleting the state that would have made it a problem. A detached editor
has to answer "what is the app showing while I edit a theme it is not wearing?", and every answer to
that is either a lie or a second renderer. The sheet is half-height for the same reason: the wall of
cards stays on screen behind it, so "the user sees the result while choosing" is something they can
watch rather than something we assert.

What lives in the feed's state is therefore only the fact that the editor is *open* — which is a
fact about that screen. The theme itself is shared, and the read-only rule for presets lives in the
one place that can enforce it (`State.editable`, `nil` when a preset is on), so "a preset is left
unmodified" is a property of the reducer rather than a discipline every view has to keep.
