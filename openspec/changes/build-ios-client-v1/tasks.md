# Tasks

Prerequisite: `consume-mymind-api` tasks 1–2 (generated client, JWT auth plumbing)
are implemented first; this change consumes them.

## 1. App skeleton (verify: builds + first TestStore green)
- [x] 1.1 Xcode project: iOS 18.0 target, Swift 6 strict concurrency, TCA + swift-openapi deps (dependency budget: TCA, openapi-generator/runtime, Nuke — nothing else)
- [x] 1.2 Root `AppReducer` with session state machine (unauthenticated / authenticated); `@Dependency` wrapper around the generated client
- [x] 1.3 CI: `xcodebuild test` via flowdeck, zero warnings gate

## 2. Auth flow (verify: TestStore + live sign-in against local mymind-api)
- [x] 2.1 Sign-in/sign-up reducer + screens; distinct wrong-credentials / unreachable / in-flight states
- [x] 2.2 Cold-launch session restore; 401 → token clear → re-auth path (TestStore exhaustive)

## 3. Card feed (verify: full ~3k corpus scrolls within hitch budget)
- [x] 3.1 Masonry grid (lazy, stable identities) over `GET /v1/cards` with view/type/tag filters
      — view (feed/archived/trash) lands here. Type and tag filters wait for a surface that
      drives them (tag chips in §3.3, type in §5) rather than shipping dead parameters.
- [x] 3.2 Image pipeline: Nuke downsample-to-cell (decode-time thumbnail), prefetch + cancel,
      gradient shimmer placeholder, honest placeholder for rotted media
- [x] 3.2a Media memory: per-card true aspect + ≤32px thumbnail, learned on first decode and
      persisted — replaces the ThumbHash sub-task (design D9: a hash computed *after* we hold the
      full image buys nothing a cached thumbnail doesn't; the aspect, which ThumbHash never
      carried, is the half that matters). Media renders at its original aspect, never cropped (D10).
- [ ] 3.2b Follow-up, backend: emit a media hash + dimensions at enrichment so a client can paint
      a blur *before the first byte* and lay out media it has never seen. Contract change to
      mymind-api — out of scope for this client change, recorded so it is not forgotten.
- [x] 3.3 Media viewer: zoom navigation transition (`.matchedTransitionSource`), pinch/pan to real
      resolution, double-tap zoom, interruptible drag-to-dismiss with velocity handed in
      (spec: media / total visual observability). The medium now grows out of the *card* rather
      than the tile — see 3.3b and design D12.
- [x] 3.3a Visual indicative trails: pressed (scale + haptic, tracking the touch), hover (pointer
      devices), focus ring on the card's own geometry — the affordance trail carried over from the
      Redwood/Next.js surface (design D11)
- [x] 3.3b Card detail: full content, url, type metadata, inline tag edit (optimistic PATCH +
      rollback anchored on the server's last word, D13). Tapping a tile opens the card, not its
      picture (D12) — so a text-only card is openable, and the medium opens from within the card
      it belongs to. Journeys: a tag typed on screen is read back from the backend independently;
      the medium opens into the viewer and closes back onto the card.
- [x] 3.4 Archive/restore/delete actions; Archived and Trash views. The shelves themselves landed
      with 3.1 (`view` filter + shelf menu); this is the *moves*. A masonry tile is not a list row,
      so `.swipeActions` (List-only) is a context menu on the tile plus the open card's own menu —
      design D14. The card leaves the shelf on the user's word and the toast speaks on the
      server's; undo is the shelf's homecoming, not the move's inverse — design D15.
- [ ] 3.4a Follow-up, backend: no purge. `DELETE` is a *soft* delete — it is what puts a card in
      the trash — so the contract offers no way to empty it, and the Trash view honestly offers
      only restore. A `DELETE /v1/cards/:id/purge` (or a `?permanent` flag) is the contract change
      that would let the trash be a trash. Out of scope for this client change; recorded so the
      gap is not mistaken for an oversight.

## 4. Capture (verify: URL save shows enriching → enriched in place, no refresh)
- [x] 4.1 Capture reducer: optimistic insert, POST, failure rollback with input preserved. The
      placeholder is a `Draft` — its own type, its own id — not a `Card` wearing an invented one: a
      card is a thing the backend holds, and a fake id is a card you can archive into a 404 (design
      D16). A capture is a link or a note, because that is all a client can honestly tell apart;
      what a link *is* stays the enrichment's to say (D4).
- [x] 4.2 Enrichment polling effect updating the card in place; `failed` state indicator. Every
      pending card is watched, not only the ones made on this device — where a card came from is not
      a fact about the card. The poll is a read: it does not resurrect a card the user archived, and
      it does not un-type a tag whose write is still in flight (D13).
- [x] 4.3 The shelf, as fast as the network will give it up: the first page alone (it is the one the
      screen waits on), then the rest `pageWindow` at a time, delivered in order — three round trips
      for a 3k corpus instead of fifteen (design D17).

## 5. Search (verify: TestStore proves cancellation ordering)
- [x] 5.1 Debounced search-as-you-type over `GET /v1/search` with in-flight cancellation. The pause and
      the request are one effect under one `cancelInFlight` id, so a keystroke kills both: there is only
      ever one question out and it is the last one asked, which is *why* answers cannot arrive out of
      order rather than being sorted back into it (design D18). A search is not a shelf — it takes no
      `view` and reaches the whole mind — so a card has one home, a result offers no moves, and stepping
      onto a shelf ends the question.
- [x] 5.2 Designed empty / no-results states. Four screens, because they are four facts: nothing asked,
      nothing answered yet, answered with nothing (named, so the user sees the words that found none of
      it), and answered. A search that never reached the server has an empty answer too, and rendering
      *that* as "nothing matches" would blame the corpus for the network.
- [ ] 5.3 Follow-up: moves on a search result. A card's shelf is a fact the contract already tells us
      (`archived_at`, `deleted_at`) and this client currently drops on the floor. Reading it onto `Card`
      is what would let a result be archived from where it was found — and would make the archived card
      a search legitimately surfaces actionable instead of merely visible. Deliberately out of §5:
      offering a move today would mean guessing the shelf, and the guess is a 404 waiting to happen.

## 6. Graph (verify: simulation unit tests + 60fps interaction on device)
- [x] 6.1 Pure simulation step `(GraphState, dt) -> GraphState` with determinism + convergence tests.
      The forces are **annealed** (design D19): they cool on a schedule, so the layout is frozen after
      `coolingSteps` *whatever the graph* — which turns convergence from something observed into a
      bound the test asserts. Without it the same fixture wandered a saddle and was still drifting
      1,600 steps in. Integrated at a **fixed timestep**, so the simulation does not know what a frame
      is and a 120 Hz iPad draws the same mind as a 60 Hz phone.
- [x] 6.2 `Canvas`/`TimelineView` renderer; pan/zoom/drag; node → card detail. **An edge is a fact the
      card already carries** — a tag they share (weighted `log(N/df)`, so a tag on every card joins
      nothing), or a weave that named them (`metadata.sources`, read off a field this client dropped
      until now). Never a similarity guessed here. The nodes are the **cards**, not the contract's
      nodes: a graph node has no tags, so it could be neither connected nor opened, and a node that
      *is* the card inherits D18's one-home rule for free. The simulation lives in the view, not the
      store — sixty store diffs a second to animate a picture no other screen can see.
- [ ] 6.3 Follow-up, two gaps recorded rather than faked:
      **(a) Backend.** `GET /v1/graph` declares four edge kinds and writes **none** — verified live:
      zero edges on create, after enrichment, and after a weave. Semantic edges are the one kind this
      client will not invent, and the seam already asks for them on every open and merges what comes
      back, so the day `mymind-api` fills its edge table the graph gains them with **no client change**.
      Contract-side work, out of scope for this change.
      **(b) Barnes–Hut, when measurement demands it (D5) — and it now says when.** The O(n²) step
      measures **0.49 ms** for 500 nodes in release against a 16 ms frame. Quadratic: ~2 ms at 1k,
      ~8 ms at 2k, ~17 ms at 3k — over budget on the corpus §10 names. A quadtree is owed at around
      two thousand cards. It is not owed today, and building it today would be speculation with a
      data structure attached.

## 7. Intelligence surface (verify: live weave + similar against backend)
- [x] 7.1 Multi-select → `POST /v1/weave` flow; honest 502 failure state with retry. Choosing is a
      mode, not a gesture: while it is on, the toolbar puts its other doors away and offers only the
      way out, because the user is in the middle of one sentence. The bar that counts the chosen
      stands in the *one* place anything at the bottom of the feed may stand — it never appears
      beside the undo toast, and it cannot, since a move cannot be made while choosing (D21).
      That place is a safe-area inset rather than an overlay: iOS 26 floats the search field down
      there, and a bar laid *over* the feed lands on top of it. No test could have said so; the
      screen said it immediately.
- [x] 7.2 Similar-cards section in detail via `GET /v1/cards/:id/similar`. Which cards are neighbours
      is the index's claim, not ours — so the journey asks the backend which one to expect rather
      than asserting a particular card, which would test the embedding instead of this client.

## 8. Craft pass (verify: design review against 60fps.design mymind captures)
- [x] 8.1 Interruptible spring audit: every transition redirectable mid-flight, gesture velocity fed in.
      Motion is now a **vocabulary** — five named animations in the duration/bounce API — rather than
      eight springs tuned at eight call sites on eight different days (design D22). Springs throughout,
      because a spring is the only thing that can be redirected mid-flight carrying its velocity; even
      the cross-fade is a spring with no bounce rather than an `easeOut`. Reduce Motion is honoured once,
      in the modifier, instead of re-promised at every call site. The gesture's own velocity is handed to
      the spring that takes over (`Motion.handoff`) — without it a fast flick and a slow drag released in
      the same place settle identically, which is the "animation, not physics" tell.
- [x] 8.2 Mesh-gradient enrichment shimmer + one hero `colorEffect`/`layerEffect` surface. The mesh is on
      the **card being read** and stops when the reading stops — a shimmer that never ends is a decoration;
      one that ends is a status (D23). It is on the card surface and not the media placeholder: a wall of
      loading cells is a shader bill paid on every scroll for nothing the cheap sweep doesn't already say.
      The hero is the graph's substrate, and its agitation **is the simulation's `alpha`** — the ground
      moves while the layout searches, stills when the forces cool, stirs under a node you pick up (D24).
      A `colorEffect`, the cheapest kind, because the field never samples a neighbouring pixel. Two things
      only the screen could say: an *additive* composite is invisible in light mode (white is already the
      maximum), and SwiftPM does not compile Metal — the shader lives in the app target, which does.

## 9. Theming (verify: author a theme, force-quit, relaunch — every surface holds it)
- [x] 9.1 `Theme` value type over semantic color roles (background, surface, accent,
      text primary/secondary, per-card-type accents); resolved at the root, read via
      the SwiftUI environment — no view owns a color. **A theme is two palettes** (design D25):
      the spec asks the app to honour the system's light/dark *and* let the user author the
      colours, and one set of roles cannot do both — an authored white background is not a dark
      mode, it is a white app on a phone that asked for black. Deriving the other side would be the
      app inventing colours the user never picked (the D16 refusal). So both sides are authored,
      always, and `ResolvedTheme` — one palette, flattened for the appearance on screen — is what
      views read. A colour is stored as **four numbers, not a `Color`**: hex entry, the WCAG maths,
      the persisted file and a shader uniform are four things you can do with four `Double`s and
      none of them are things you can do with a `Color`.
- [x] 9.2 Theme editor: `ColorPicker` per role (with opacity) + exact hex entry;
      create / rename / duplicate-a-preset / delete; persisted across launches. **You edit the theme
      you are wearing** (D26) — there is no "open in the editor" separate from "on", which is not a
      shortcut around live preview but the requirement itself, arrived at by deleting the state that
      would have made it a problem. The read-only rule for presets lives in the reducer
      (`State.editable`), so "a preset is left unmodified" is a property rather than a discipline.
      An invalid hex is rejected by `ThemeColor(hex:)` returning `nil` — a fact about the type, so a
      string that is not a colour can never be stored as one.
- [x] 9.3 Feed the craft layer from theme roles: `MeshGradient` control colors and
      shader uniforms read the active accent — no hardcoded palette left behind. The mesh blooms in
      the accent of *that kind of card* and the substrate shader takes the accent as a uniform; the
      graph's nodes are coloured by kind, which is the first place in the app where a colour carries
      information rather than mood. `CardSurface.accent` and `Substrate.accent` have **no default**,
      so a call site that forgot one would not compile — "no surface stays on a stale palette" is
      checked rather than hoped. Two colours are deliberately *not* roles: the failure red (danger is
      not the user's to author, and the system's red already answers to Increase Contrast), and the
      materials, which are not colours.
- [x] 9.4 Contrast guard: measure WCAG ratio on text-on-surface role pairs, warn below
      AA (4.5:1) in the editor; one-tap reset to default theme. It **reports rather than forbids** —
      the user may ship an illegible theme, but never unaware, which is the only promise a contrast
      guard can honestly make. Both appearances are measured, not just the one being authored: a
      theme is illegible in the appearance the *reader's* phone is in. Ratios are measured on opaque
      roles only, and that is why grounds and text cannot be made translucent — the ratio between two
      translucent colours is not a number this app could honestly compute.

## 10. Performance gate (verify: recorded numbers in repo within budget)
- [ ] 10.1 MetricKit subscriber (launch, hitch ratio) + documented Instruments procedure with baselines
- [ ] 10.2 `XCTOSSignpostMetric.scrollDecelerationMetric` regression test on the feed fixture
- [ ] 10.3 Measure on physical device (release): launch ≤400 ms, hitch <5 ms/s, zero hangs >250 ms — record device + numbers

## 11. Verify change
- [ ] 11.1 Smoke on device: sign in → capture URL → watch enrichment → search → graph → weave → archive/restore
- [ ] 11.2 Confirm no inference keys/provider calls in binary or repo
- [ ] 11.3 `openspec validate build-ios-client-v1 --strict` and archive readiness review
