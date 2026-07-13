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

    /// The masonry grid itself, so a journey can scroll the thing that actually scrolls.
    public static let feedGrid = "feed.grid"
    /// Shown only once we *know* the shelf is empty — never while it is still loading.
    public static let feedEmpty = "feed.empty"
    public static let feedFailure = "feed.failure"

    /// A card, addressed by the id the backend gave it. A journey that seeded a card knows
    /// that id, so it can assert on *that* card rather than on "some card".
    public static func card(_ id: String) -> String { "feed.card.\(id)" }

    /// A medium, opened. The viewer itself and the way out of it.
    public static let mediaViewer = "media.viewer"
    public static let mediaViewerClose = "media.viewer.close"

    /// The shelf switcher, and each shelf within it.
    public static let shelfMenu = "feed.shelf.menu"
    public static func shelf(_ lifecycle: Card.Lifecycle) -> String {
        "feed.shelf.\(lifecycle.rawValue)"
    }
}
