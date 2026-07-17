/// The contract between the views and the storefront journeys.
///
/// Journeys assert on these and never on visible text: a label is copy, and copy is
/// allowed to change without a test failing. Every control a journey touches earns an
/// entry here as its feature lands.
public enum AccessibilityID {
    /// The authenticated shell — proof a journey started signed in.
    public static let storefront = "storefront.root"
    /// The sign-in screen. Journeys assert it is *absent*.
    public static let signInForm = "auth.form"
    /// The way in without an account, on the sign-in screen.
    public static let browseAsGuest = "auth.guest"

    /// The guest showcase shell — proof a journey started as a guest, browsing read-only.
    public static let guestShowcase = "guest.root"
    /// The persistent invitation to make an account, shown throughout the guest session.
    public static let guestSignUp = "guest.signup"
    /// The wall of a guest search's answer — so a journey can prove the question reached the corpus.
    public static let guestSearchResults = "guest.search.results"
    /// A guest question the showcase had no answer to.
    public static let guestSearchEmpty = "guest.search.empty"

    /// The masonry grid itself, so a journey can scroll the thing that actually scrolls.
    public static let feedGrid = "feed.grid"
    /// Shown only once we *know* the shelf is empty — never while it is still loading.
    public static let feedEmpty = "feed.empty"
    public static let feedFailure = "feed.failure"

    /// A card, addressed by the id the backend gave it. A journey that seeded a card knows
    /// that id, so it can assert on *that* card rather than on "some card".
    public static func card(_ id: String) -> String { "feed.card.\(id)" }

    /// Capture: the way in, the one field, the way to send it, and the news that it was refused.
    public static let capture = "feed.capture"
    public static let captureField = "feed.capture.field"
    public static let captureSave = "feed.capture.save"
    public static let captureFailure = "feed.capture.failure"
    /// A card the user has made that the server has not yet named. It has no backend id to be
    /// addressed by — that is the whole point of it — so there is one name for all of them.
    public static let draft = "feed.draft"

    /// A card, opened. The detail itself, the medium within it that opens the viewer, and the
    /// link out to wherever the card came from.
    public static let cardDetail = "card.detail"
    public static let cardDetailClose = "card.detail.close"
    public static let cardDetailMedium = "card.detail.medium"
    public static let cardDetailLink = "card.detail.link"

    /// The tag editor: the field that adds one, each tag that is there, and the way to take one
    /// off. Addressed by the tag itself, so a journey asserts on *the tag it typed*.
    public static let tagField = "card.detail.tag.field"
    public static func tag(_ name: String) -> String { "card.detail.tag.\(name)" }
    public static func tagRemove(_ name: String) -> String { "card.detail.tag.remove.\(name)" }
    /// Shown only when the server refused an edit — the one moment the optimism was wrong.
    public static let tagFailure = "card.detail.tag.failure"

    /// A medium, examined. The viewer itself and the way out of it.
    public static let mediaViewer = "media.viewer"
    public static let mediaViewerClose = "media.viewer.close"

    /// Search. The four screens it can be on are four different facts, and each earns its own name so
    /// a journey can tell "nothing was asked" from "nothing was found" — which is the whole of §5.2.
    ///
    /// The field itself has none: `.searchable` renders the system's search bar, and a journey reaches
    /// it as `app.searchFields` — asserting on the platform's own control rather than dressing it in
    /// a name we invented.
    public static let searchResults = "feed.search.results"
    public static let searchPrompt = "feed.search.prompt"
    public static let searchEmpty = "feed.search.empty"
    public static let searchFailure = "feed.search.failure"

    /// The graph: the way in, the canvas itself, and each node on it.
    ///
    /// A `Canvas` has no accessibility children of its own — it is pixels. The nodes get real
    /// elements anyway, which is what lets VoiceOver reach them *and*, not by coincidence, what
    /// lets a journey tap the card it seeded rather than whatever the tree happened to hand it.
    public static let graph = "feed.graph"
    public static let graphCanvas = "graph.canvas"
    public static let graphSettle = "graph.settle"
    /// The same graph, off the plane — and the control that takes it there.
    public static let graphScene = "graph.scene"
    public static let graphDimension = "graph.dimension"
    public static func graphNode(_ id: String) -> String { "graph.node.\(id)" }

    /// The two things a graph can be other than a picture: no cards at all, and cards with nothing
    /// yet in common. They are different facts and they are not the same screen.
    public static let graphEmpty = "graph.empty"
    public static let graphUnconnected = "graph.unconnected"

    /// The shelf switcher, and each shelf within it.
    public static let shelfMenu = "feed.shelf.menu"
    public static func shelf(_ lifecycle: Card.Lifecycle) -> String {
        "feed.shelf.\(lifecycle.rawValue)"
    }

    /// A move offered on a card — in the tile's context menu, and in the open card's own menu.
    /// Addressed by card *and* move, so a journey archives the card it seeded rather than
    /// whichever button the tree happened to hand it.
    public static func move(_ id: String, _ move: Card.Move) -> String {
        "card.move.\(move.rawValue).\(id)"
    }
    /// The open card's menu of moves.
    public static let moveMenu = "card.detail.move.menu"
    /// Shown only when the server refused a move. The card is back on the shelf; this says why.
    public static let moveFailure = "feed.move.failure"

    /// The offer to take the last move back — shown only once the server has agreed to it, so a
    /// journey that sees this has proof the write landed.
    public static let undoToast = "feed.undo.toast"
    public static let undo = "feed.undo"

    /// The weave: the way in, the way out, the bar that says what has been chosen, and the word that
    /// makes it one card. A card is *chosen* through its own name — `card(id)` — because the tile the
    /// user taps to pick it is the tile they would otherwise tap to open it.
    public static let weave = "feed.weave"
    public static let weaveCancel = "feed.weave.cancel"
    public static let weaveBar = "feed.weave.bar"
    public static let weaveCount = "feed.weave.count"
    public static let weaveSubmit = "feed.weave.submit"
    /// The question is out. This is the app being busy on the user's behalf — and the one thing that
    /// tells a journey the weave really left the device.
    public static let weaveAsking = "feed.weave.asking"
    /// Shown only when the synthesis did not happen. Nothing was saved; the cards are still chosen.
    public static let weaveFailure = "feed.weave.failure"

    /// The neighbourhood of the open card. It has no empty state and no failure state, by design —
    /// an absent section claims nothing, where "nothing is similar to this" would be a claim. So a
    /// journey asserts on its *presence*, which is the only thing it ever says.
    public static let similar = "card.detail.similar"

    /// The palette: the way in, the screen itself, and the way out.
    public static let themeMenu = "feed.theme"
    public static let themeEditor = "theme.editor"
    public static let themeDone = "theme.done"

    /// A theme, addressed by its name — which is the one thing about a theme the user chose and can
    /// therefore assert on. The id is a `UUID` a journey has no way to know.
    public static func theme(_ name: String) -> String { "theme.\(name)" }

    /// The hex field of one colour, addressed by the role or the card kind it belongs to — which is
    /// the same string in both cases, because a role and a kind are both just *what this colour is
    /// for*. It is the one control in the editor a journey can both write and read back, so it is how
    /// a journey proves an authored colour survived a relaunch rather than merely that a theme did.
    public static func themeHex(_ key: String) -> String { "theme.hex.\(key)" }

    public static let themeName = "theme.name"
    public static let themeDuplicate = "theme.duplicate"
    public static let themeNew = "theme.new"
    public static let themeReset = "theme.reset"
    /// Shown only when a pairing falls below AA. A journey can author an illegible theme and prove
    /// the app said so — which is the whole of §9.4.
    public static let themeContrastWarning = "theme.contrast.warning"
}
