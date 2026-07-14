import ComposableArchitecture
import Foundation
import Testing

@testable import MyMindCore

/// The theme is a value, so most of it is testable without a screen — which is the point of storing
/// colours as numbers rather than as `Color`s. The contrast maths, the hex parser and the fallback
/// rules are pure functions, and the reducer's whole job is refusing to write to a preset.
@Suite("Theme")
struct ThemeTests {
    // MARK: - Contrast

    /// The anchor. 21:1 is not a number this codebase chose — it is the ratio WCAG *defines* between
    /// black and white, and it comes out right only if the channels are linearised before they are
    /// weighted. Get the linearisation wrong (weight the raw sRGB numbers, which is the tempting
    /// version) and this reads 18.9:1: a contrast guard that flatters every palette it measures.
    @Test("black on white is 21:1, the ratio the specification defines")
    func extremes() {
        let black = ThemeColor(hex: "000000")!
        let white = ThemeColor(hex: "FFFFFF")!

        #expect(abs(Contrast.ratio(black, on: white) - 21) < 0.01)
        // Symmetric: the ratio is between two colours, and neither is privileged by being the text.
        #expect(abs(Contrast.ratio(white, on: black) - 21) < 0.01)
        #expect(abs(Contrast.ratio(white, on: white) - 1) < 0.01)
    }

    /// A known middle value, so the test is not just checking the two endpoints — those would pass
    /// for any monotonic function. WCAG's own worked example: #777777 on white is 4.48:1, which is
    /// the ratio that *just* fails AA and is exactly why the threshold is interesting.
    @Test("mid grey on white is 4.48:1 — and that is a failure, by a hair")
    func midGrey() {
        let grey = ThemeColor(hex: "777777")!
        let white = ThemeColor(hex: "FFFFFF")!
        let measured = Contrast.ratio(grey, on: white)

        #expect(abs(measured - 4.48) < 0.02)
        #expect(measured < Contrast.aa)
    }

    /// The one that makes the guard mean something.
    ///
    /// A contrast warning the shipped palettes could not themselves pass would be a warning about
    /// nothing — and the day someone tweaks a preset's secondary text three shades lighter "because
    /// it looked nicer", this is what stops it.
    @Test("every shipped preset is legible, in both appearances", arguments: Theme.presets)
    func presetsAreLegible(theme: Theme) {
        for appearance in Appearance.allCases {
            let failures = theme[appearance].illegible
            #expect(
                failures.isEmpty,
                """
                \(theme.name) (\(appearance.rawValue)) fails AA: \
                \(failures.map { "\($0.text.title) on \($0.ground.title) = \(String(format: "%.2f", $0.ratio))" })
                """
            )
        }
    }

    /// Both grounds, both text roles — four findings, not two. The same text colour fails
    /// differently on the background than it does on a card, and they are two different screens.
    @Test("an illegible pairing is reported per pair, not per colour")
    func illegiblePairs() {
        let grey = ThemeColor(hex: "9A9A9A")!
        let palette = Palette(
            background: ThemeColor(hex: "FFFFFF")!,
            surface: ThemeColor(hex: "F0F0F0")!,
            accent: ThemeColor(hex: "5B5BD6")!,
            textPrimary: grey,
            textSecondary: grey
        )

        let failures = palette.illegible
        #expect(failures.count == 4)
        #expect(Set(failures.map(\.id)).count == 4)
    }

    // MARK: - Hex

    @Test("hex round-trips, in either case, with or without the hash")
    func hexRoundTrip() {
        let colour = ThemeColor(hex: "5B5BD6")!
        #expect(colour.hex == "5B5BD6")
        #expect(ThemeColor(hex: "#5b5bd6") == colour)
        #expect(ThemeColor(hex: "  #5B5BD6 ") == colour)
    }

    @Test("eight digits carry the alpha, and only then does the alpha come back")
    func hexAlpha() {
        let translucent = ThemeColor(hex: "5B5BD680")!
        #expect(abs(translucent.opacity - 0.502) < 0.01)
        #expect(translucent.hex == "5B5BD680")

        // A fully opaque colour does not spell out `FF` — a role that cannot be translucent should
        // not have to look at an alpha channel forever.
        #expect(ThemeColor(hex: "5B5BD6FF")!.hex == "5B5BD6")
    }

    /// Rejection is a property of the *type*, which is what makes "an invalid value never corrupts
    /// the theme" true rather than merely intended: a string that is not a colour cannot be made
    /// into one, so no view has to remember not to store it.
    @Test("what is not a colour does not become one", arguments: [
        "", "#", "12345", "GGGGGG", "5B5BD", "5B5BD6F", "#5B5BD6FFF", "rebeccapurple"
    ])
    func hexRejects(bad: String) {
        #expect(ThemeColor(hex: bad) == nil)
    }

    // MARK: - Fallbacks

    /// The sparse dictionary *is* the monochrome rule. Paper colours no kind, so every kind wears
    /// its accent — which is a thing you can look at rather than a thing the code says.
    @Test("a kind the theme never coloured wears the accent")
    func kindFallback() {
        let paper = Theme.paper.light
        for kind in Card.Kind.allCases {
            #expect(paper[kind] == paper.accent)
        }

        // And a theme that *did* colour them does not fall back.
        let mind = Theme.mind.light
        #expect(mind[.article] != mind.accent)
        #expect(mind[.video] != mind[.article])
    }

    /// There is no state of this app in which there is no theme. An `activeID` naming a theme that
    /// has been deleted — or one shipped by a version of the app the user no longer has — resolves
    /// to the default rather than to nothing.
    @Test("an active id naming nothing resolves to the default")
    func danglingActiveID() {
        let book = ThemeBook(authored: [], activeID: UUID())
        #expect(book.active == Theme.fallback)
    }

    @Test("a duplicate is never given a name the user cannot tell apart")
    func uniqueNames() {
        var book = ThemeBook()
        #expect(book.unique("Mind") == "Mind 2")

        book.authored = [Theme.mind.forked(id: UUID(), name: "Mind 2")]
        #expect(book.unique("Mind") == "Mind 3")
        #expect(book.unique("Untouched") == "Untouched")
    }
}

// MARK: - The editor

@MainActor
@Suite("Theme editor")
struct ThemeReducerTests {
    private func store() -> TestStoreOf<ThemeReducer> {
        TestStore(initialState: ThemeReducer.State(appearance: .light)) {
            ThemeReducer()
        } withDependencies: {
            $0.uuid = .incrementing
        }
    }

    /// The read-only rule, in the only place it can be enforced. A preset that could be edited in
    /// place would be a preset that could not be *fixed* by a later version of the app — and the
    /// user's copy of it would be sitting on their disk pretending to be shipped.
    @Test("a preset cannot be written to")
    func presetsAreReadOnly() async {
        let store = store()
        let before = store.state.book

        await store.send(.roleChanged(.accent, ThemeColor(hex: "FF0000")!))
        await store.send(.kindChanged(.video, ThemeColor(hex: "FF0000")!))
        await store.send(.renamed("Mine now"))

        #expect(store.state.book == before)
        #expect(Theme.mind.light.accent == ThemeColor(hex: "5B5BD6")!)
    }

    /// A fork is put on the moment it exists: a duplicate the user then has to go and *find* is a
    /// duplicate they have to be told about.
    @Test("duplicating a preset makes a theme of the user's own, wears it, and leaves the preset alone")
    func duplicate() async {
        let store = store()

        await store.send(.duplicateTapped) {
            $0.$book.withLock { book in
                book.authored = [Theme.mind.forked(id: UUID(0), name: "Mind 2")]
                book.activeID = UUID(0)
            }
        }

        #expect(store.state.book.active.isEditable)
        #expect(store.state.book.active.name == "Mind 2")
        // The preset is still the preset — same value it has always had.
        #expect(store.state.book.all.first == Theme.mind)
    }

    @Test("a colour edited on the user's own theme lands on the side being authored, and only that side")
    func writesLandOnOneSide() async {
        let store = store()
        let red = ThemeColor(hex: "FF0000")!

        await store.send(.duplicateTapped) {
            $0.$book.withLock { book in
                book.authored = [Theme.mind.forked(id: UUID(0), name: "Mind 2")]
                book.activeID = UUID(0)
            }
        }

        await store.send(.roleChanged(.accent, red)) {
            $0.$book.withLock { $0.authored[0].light.accent = red }
        }

        #expect(store.state.book.active.light.accent == red)
        // The dark side is a different palette and nobody has touched it (D25).
        #expect(store.state.book.active.dark.accent == Theme.mind.dark.accent)
    }

    /// The invariant lives in the reducer, so it holds whichever surface asked — the picker with
    /// opacity switched off, *and* a hex field that typed an alpha in by hand.
    @Test("a ground cannot be made translucent, however it is asked for")
    func groundsStayOpaque() async {
        let store = store()
        let translucent = ThemeColor(hex: "10203040")!

        await store.send(.duplicateTapped) {
            $0.$book.withLock { book in
                book.authored = [Theme.mind.forked(id: UUID(0), name: "Mind 2")]
                book.activeID = UUID(0)
            }
        }

        await store.send(.roleChanged(.background, translucent)) {
            $0.$book.withLock {
                $0.authored[0].light.background = ThemeColor(hex: "102030")!
            }
        }

        #expect(store.state.book.active.light.background.opacity == 1)

        // The accent is the one role where alpha is a real choice, and it keeps it.
        await store.send(.roleChanged(.accent, translucent)) {
            $0.$book.withLock { $0.authored[0].light.accent = translucent }
        }
        #expect(store.state.book.active.light.accent.opacity < 1)
    }

    /// Reset is an escape hatch, not a purge. It changes what the app is *wearing* and nothing about
    /// what the user has *made* — a one-tap way out that also deleted your evening's work would be a
    /// button nobody dares press.
    @Test("resetting puts the shipped theme back on and deletes nothing")
    func reset() async {
        let store = store()

        await store.send(.duplicateTapped) {
            $0.$book.withLock { book in
                book.authored = [Theme.mind.forked(id: UUID(0), name: "Mind 2")]
                book.activeID = UUID(0)
            }
        }

        await store.send(.resetTapped) {
            $0.$book.withLock { $0.activeID = Theme.fallback.id }
        }

        #expect(store.state.book.active == Theme.fallback)
        #expect(store.state.book.authored.count == 1)
    }

    /// Deleting the theme you are wearing has to leave you wearing something.
    @Test("deleting the active theme falls back to the default")
    func deleteActive() async {
        let store = store()

        await store.send(.duplicateTapped) {
            $0.$book.withLock { book in
                book.authored = [Theme.mind.forked(id: UUID(0), name: "Mind 2")]
                book.activeID = UUID(0)
            }
        }

        await store.send(.deleteTapped(UUID(0))) {
            $0.$book.withLock { book in
                book.authored = []
                book.activeID = Theme.fallback.id
            }
        }

        #expect(store.state.book.active == Theme.fallback)
    }

    @Test("clearing the kinds gives every card back to the accent")
    func clearKinds() async {
        let store = store()

        await store.send(.duplicateTapped) {
            $0.$book.withLock { book in
                book.authored = [Theme.mind.forked(id: UUID(0), name: "Mind 2")]
                book.activeID = UUID(0)
            }
        }

        await store.send(.kindsClearedTapped) {
            $0.$book.withLock { $0.authored[0].light.kinds = [:] }
        }

        let palette = store.state.book.active.light
        #expect(Card.Kind.allCases.allSatisfy { palette[$0] == palette.accent })
        // The other side still has its colours: a clear is a sentence about the palette being edited.
        #expect(store.state.book.active.dark[.video] != store.state.book.active.dark.accent)
    }
}
