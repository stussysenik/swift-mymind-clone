# RUNBOOK — WS6 ship close-out

The device-and-cloud half of shipping, gathered into one checklist you run top to
bottom in a dedicated testing session. Everything above WS6 is code, and it is
green: WS0–WS2 committed (guest door + search, both repos), WS4 built, 6.1's
telemetry code and 6.3's CI landed. What is left needs a physical device, a
release build, and the box — none of which a `swift test` can stand in for.

**Backend lives in** `/Users/s3nik/Desktop/mymind-api`; **client here**. Use
`flowdeck` for every build/run/log/simulator step (never raw `xcodebuild`/`simctl`).

---

## 0. Prerequisite — make the guest door live (backend)

Until `SHOWCASE_USER_ID` is set in the box's environment, every `/v1/public/*`
route returns 404 by design (an unconfigured box exposes nothing). The client
then shows "Couldn't reach the showcase" for a guest — correct, but not shippable.

1. **Snapshot first** (the guardrail — any live-store touch starts with a fresh export):
   ```
   cd /Users/s3nik/Desktop/mymind-api && bun run export:local
   ```
2. In **Coolify → the mymind-api resource → Environment Variables**, add:
   ```
   SHOWCASE_USER_ID=user:ompesh45fnskawn3w6xc
   ```
   ⚠️ Confirm this is the **owner's** record id (it is carried from a prior session's
   notes). `SELECT id FROM user WHERE email = '<owner email>'` on the live DB settles it.
3. Redeploy and wait for health:
   ```
   bun run deploy      # triggers the Coolify webhook, polls /health until {status:ok}
   ```
4. **Verify the door opened** (no token, real cards, embeddings stripped):
   ```
   curl -fsS 'https://api.178.105.136.131.sslip.io/v1/public/feed?limit=3' | jq '.cards | length, .cards[0].embedding'
   ```
   Expect a non-zero count and `null` for `embedding`. Then a search:
   ```
   curl -fsS 'https://api.178.105.136.131.sslip.io/v1/public/search?q=design' | jq '.cards | length'
   ```

---

## 1. Device smoke — guest path (6.2)

Build and install a **release** build on a physical device, then drive the whole
guest surface without ever signing in.

```
flowdeck build --scheme MyMind --config Release --device <name-or-udid>
flowdeck run   --scheme MyMind --config Release --device <name-or-udid> --log
```

- [ ] Launch → tap **Browse as guest** on the sign-in screen
- [ ] Showcase masonry renders the live curated corpus (not a spinner, not the failure state)
- [ ] **Search**: type a query → results replace the wall; clear the field → the showcase returns; a nonsense query shows the empty state, not a hang
- [ ] Open a card (from the feed *and* from a search result) → read-only detail, external link works, **no** capture / move / tag / theme affordance anywhere
- [ ] The **sign-up banner** persists across scrolling; tap it → lands on sign-up; complete it → hands off into the authenticated app carrying no guest state
- [ ] Watch `flowdeck logs` during the browse: **zero** writes attempted (there is no write action to attempt — this is the on-device confirmation of `noWriteSurface`)

---

## 2. Device smoke — authenticated path (6.2 / build-ios-client-v1 §11.1)

Signed in against live, walk the full feature spine:

- [ ] Sign in → feed loads the real corpus (~3k cards, filling in page by page)
- [ ] Capture a URL → a draft appears at once → enrichment fills in title/image/tags
- [ ] Search → exact matches above semantic neighbours; tag a found card → re-query the backend and confirm the tag actually landed (optimism is not proof)
- [ ] Graph: 2D renders the live edges (Pass C: ~9k semantic edges); toggle **3D** → SceneKit scene orbits/pinches, a node tap opens the right card
- [ ] Weave 2–12 cards → the woven card appears and opens
- [ ] Archive a card → it leaves the feed → **Undo** returns it; trash → restore

---

## 3. No inference keys in the binary (6.2 / §11.2)

Source is already clean (no keys in `Sources/` or `project.yml` — enrichment and
inference are entirely server-side; the client only holds the public origin URL and
a runtime bearer token in the keychain). Confirm the shipped artifact:

```
strings <path-to>/MyMind.app/MyMind | grep -iE 'sk-|api[_-]?key|openai|anthropic|voyage|cohere' || echo "clean"
```

- [ ] Prints `clean`

---

## 4. Performance measurement (6.1 / §10.3)

The code is wired (MetricKit subscriber + `scrollDecelerationMetric` gate); this is
where the numbers get recorded on a **physical device, release configuration**.

- [ ] Run the scroll gate to capture a baseline (accept it as the baseline on first run):
  ```
  flowdeck test --scheme MyMind --only MyMindUITests/PerformanceJourneys --device <name-or-udid>
  ```
  (needs the seeded local backend — same harness as the storefront journeys)
- [ ] **MetricKit**: after a launch + scroll session, pull the payload from Console/sysdiagnose (subsystem = bundle id, category = `metrics`) and read `MXAppLaunchMetric` + `scrollHitchTimeRatio`
- [ ] **Instruments** — Animation Hitches + SwiftUI: repeatable scroll of the full-corpus feed; record hitch numbers
- [ ] **WS4 4.3**: a 500-node 3D scene holds 60 fps (fold into this same pass)
- [ ] Record, in this change: **device model + build config + numbers** against budget — launch ≤400 ms, hitch <5 ms/s, zero hangs >250 ms

---

## 5. Spec validation (6.2 / §11.3)

```
openspec validate ship-product-v1 --strict
openspec validate build-ios-client-v1 --strict
```
- [ ] Both clean

---

## 6. TestFlight (6.4)

- [ ] Signing & capabilities set for the release scheme (team, bundle id, provisioning)
- [ ] **Privacy nutrition labels** filled in App Store Connect (what the app collects — with server-side enrichment and no client analytics sink, this is minimal; MetricKit data stays on device unless a telemetry backend is added later)
- [ ] Archive → upload the build (Xcode Organizer / App Store Connect)
- [ ] A **non-owner** account installs from TestFlight → **Browse as guest** → showcase + search work → sign up → authenticated app → hits nothing broken

---

## Rollback

- **Backend**: the pre-deploy snapshot from step 0.1 restores the store; unsetting
  `SHOWCASE_USER_ID` in Coolify + redeploy closes the guest door (routes 404 again)
  without touching data.
- **Client**: TestFlight keeps prior builds; expire the bad build and the last good
  one remains installable.
