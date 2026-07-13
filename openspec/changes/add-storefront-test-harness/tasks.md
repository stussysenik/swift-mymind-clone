# Tasks

Prerequisite: local `mymind-api` running at `MYMIND_API_BASE_URL`
(http://localhost:3001). Journey tasks 4.2–4.6 additionally depend on their
feature landing in `build-ios-client-v1` (tasks 3–7 there); everything else
can land now against the existing shell.

## 1. Test-session seam (verify: TestStore green + Release binary proven clean)
- [x] 1.1 `#if DEBUG` seam in `MyMindApp`: read `MYMIND_TEST_EMAIL`/`MYMIND_TEST_PASSWORD`
      from the process environment, programmatic `POST /v1/auth/signin`, land via the
      existing `sessionRestored` path — no new session states
- [x] 1.2 Prove absence in Release: `flowdeck build -C Release` + `strings`/symbol check
      that the seam identifiers do not appear in the binary

## 2. Project plumbing (verify: FlowDeck can see and run everything)
- [x] 2.1 `project.yml`: shared `MyMind` scheme, `MyMindUITests` target,
      `Storefront.xctestplan`; `xcodegen generate`
- [x] 2.2 `flowdeck project schemes` lists `MyMind` (shared) and
      `flowdeck test discover` lists the UI test target
- [x] 2.3 First journey as harness proof: seam launch → authenticated shell renders
      (accessibility-identifier assertion), run via `flowdeck test`
      (`--xcodebuild-options='-skipPackagePluginValidation'`, as the build already does)

## 3. Fixture corpus (verify: two consecutive seeded runs pass identically)
- [x] 3.1 `Scripts/seed-test-data.sh`: idempotent — sign-up-if-absent fixture user,
      known card set across types/tags incl. one archived + one trashed, via `/v1` only

## 4. Storefront journeys (verify: each green via `flowdeck test --only <journey>`)
- [x] 4.1 Accessibility identifiers as a convention: every journey-touched control
      gets a stable id (spec: assertions use ids only, never labels)
- [ ] 4.2 Feed journey: seeded corpus renders, scroll, open card detail (needs v1 task 3)
      — corpus-renders and shelf-switch journeys are green (v1 §3.1); scroll and detail
      wait on v1 §3.3.
- [ ] 4.3 Capture journey: save URL → optimistic card → enriching → enriched in place (needs v1 task 4)
- [ ] 4.4 Search journey: type query → seeded match appears, empty state honest (needs v1 task 5)
- [ ] 4.5 Graph journey: graph renders seeded nodes, node tap → card detail (needs v1 task 6)
- [ ] 4.6 Archive/trash journey: archive → appears in Archived, restore, delete → Trash (needs v1 task 3.4)

## 5. CI gate (verify: intentionally broken journey fails the gate)
- [x] 5.1 `ci.sh`: seed step + `flowdeck test` storefront step after the zero-warnings gate
- [x] 5.2 Red proof: revert-able journey break exits non-zero; restore, gate green

## 6. Verify change
- [x] 6.1 Fresh checkout drill: `xcodegen generate` → seed → `flowdeck test` all green
- [x] 6.2 `openspec validate add-storefront-test-harness --strict`
