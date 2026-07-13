import Foundation
import MyMindAPI

/// A card as the app understands it — not as the wire spells it.
///
/// The generated `Components.Schemas.Card` carries things a view has no business holding:
/// a 768-float `embedding` that `Equatable` would compare on every diff, untyped
/// `metadata`, and dates as strings. The wire type stops at the API seam; this is what
/// reducers and views see.
public struct Card: Equatable, Identifiable, Sendable {
    public enum Kind: String, Equatable, Sendable, CaseIterable {
        case article, image, note, product, book, video, social, movie, audio
    }

    /// The backend's enrichment vocabulary, exactly — three states, no more.
    public enum Enrichment: String, Equatable, Sendable {
        case pending, done, failed
    }

    /// Which shelf a card sits on. This is the backend's `view` parameter, and the only
    /// thing that decides whether a card is in the feed, the archive, or the trash.
    public enum Lifecycle: String, Equatable, Sendable, CaseIterable {
        case active, archived, deleted
    }

    public let id: String
    public var kind: Kind
    public var title: String?
    public var content: String?
    public var url: URL?
    public var imageURL: URL?
    public var tags: [String]
    public var createdAt: Date
    public var enrichment: Enrichment

    /// The cards this one was woven from, if it was woven.
    ///
    /// `POST /v1/weave` does not create an *edge* — it creates a card, and records its parents in
    /// `metadata.sources`. So the only connection in this system a person actually asserted is
    /// carried on the card, in a field this client read past until the graph needed it. Empty for
    /// every card nobody wove (D19).
    public var sources: [Card.ID]

    public init(
        id: String,
        kind: Kind,
        title: String? = nil,
        content: String? = nil,
        url: URL? = nil,
        imageURL: URL? = nil,
        tags: [String] = [],
        createdAt: Date = .distantPast,
        enrichment: Enrichment = .done,
        sources: [Card.ID] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.content = content
        self.url = url
        self.imageURL = imageURL
        self.tags = tags
        self.createdAt = createdAt
        self.enrichment = enrichment
        self.sources = sources
    }
}

extension Card {
    /// A card, sent to another shelf.
    ///
    /// The contract's three lifecycle writes, in the user's words rather than the wire's. `DELETE`
    /// is a *soft* delete — it puts the card in the trash, where it can be walked back out of — so
    /// `trash` is the only honest name for it. Calling it `delete` would promise a finality the
    /// backend does not deliver.
    public enum Move: String, Equatable, Sendable, CaseIterable {
        case archive, trash, restore
    }

    /// What goes on the face of the card.
    ///
    /// Its title, once something has read it — and until then the link the user saved, which is not
    /// a placeholder but the only name the card has and a perfectly good one. A card the backend has
    /// not got to yet is not a blank tile: the user knows exactly what they put there.
    ///
    /// The host and path, not the whole URL: a 200-character tracking link tells nobody anything,
    /// and the domain tells them what they saved.
    public var name: String? {
        if let title, !title.isEmpty { return title }
        guard let url else { return nil }
        return url.host().map { $0 + url.path() } ?? url.absoluteString
    }

    /// Whether the card has anything to say beyond its media. A card that is only a photograph
    /// gets no text block, no padding, and no empty gutter under the picture — it is the
    /// picture. Asked by the layout and by the tile, so it lives on the card and is answered
    /// once.
    ///
    /// A card mid-enrichment always has something to say, even if only that it is being read.
    public var hasText: Bool {
        name != nil || content?.isEmpty == false || !tags.isEmpty || enrichment != .done
    }
}

extension Card {
    /// Wire → domain. Nothing here can fail the card out of existence: a saved card that
    /// vanished because one field surprised us would be a worse bug than any field we
    /// render conservatively.
    init(_ wire: Components.Schemas.Card) {
        self.init(
            id: wire.id,
            kind: Kind(wire._type),
            title: wire.title,
            content: wire.content,
            url: wire.url.flatMap(URL.init(string:)),
            imageURL: wire.image_url.flatMap(URL.init(string:)),
            tags: wire.tags,
            createdAt: Self.date(wire.created_at),
            // The column defaults to `pending` server-side, so an absent status means a
            // card whose enrichment has not run — not one that has nothing to wait for.
            enrichment: wire.enrichment_status.flatMap(Enrichment.init(rawValue:)) ?? .pending,
            sources: Self.sources(wire.metadata.value)
        )
    }

    /// The one thing worth having out of `metadata`, which the contract types as an open object
    /// and this client otherwise leaves at the seam. Taken as the plain dictionary it already is,
    /// so naming the runtime's container type — and importing a module for the privilege — stays
    /// the API layer's business.
    ///
    /// A card that is not a weave has no `sources`, and a `sources` that is not a list of strings
    /// is a contract we do not recognise: both come back empty rather than throwing. A card must
    /// never fail to exist because a field we barely use surprised us.
    private static func sources(_ metadata: [String: (any Sendable)?]) -> [Card.ID] {
        (metadata["sources"] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    private static func date(_ raw: String) -> Date {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
            ?? (try? Date.ISO8601FormatStyle().parse(raw))
            ?? .distantPast
    }
}

extension Card.Kind {
    /// Switched rather than bridged through `rawValue`: when the contract grows a tenth
    /// card type, this stops compiling instead of quietly calling it a note.
    init(_ wire: Components.Schemas.Card._typePayload) {
        switch wire {
        case .article: self = .article
        case .image: self = .image
        case .note: self = .note
        case .product: self = .product
        case .book: self = .book
        case .video: self = .video
        case .social: self = .social
        case .movie: self = .movie
        case .audio: self = .audio
        }
    }
}

extension Card.Lifecycle {
    var wire: Operations.getV1Cards.Input.Query.viewPayload {
        switch self {
        case .active: .active
        case .archived: .archived
        case .deleted: .deleted
        }
    }

    /// Where a card on this shelf can go. Data rather than a switch inside a menu, so the
    /// tile and the open card offer the same moves without either of them knowing the rules.
    ///
    /// The trash offers only restore, because the contract has no purge — `DELETE` is what *puts*
    /// a card here. A "delete forever" would be a promise this client cannot keep, so it is not
    /// offered; the gap is recorded as task 3.4a rather than papered over.
    public var moves: [Card.Move] {
        switch self {
        case .active: [.archive, .trash]
        case .archived: [.restore, .trash]
        case .deleted: [.restore]
        }
    }

    /// The words that put a card back on *this* shelf.
    ///
    /// Not the inverse of the move that took it away — `restore` clears the archived mark *and*
    /// the deleted one, so it does not return a card to where it came from, it returns it to the
    /// feed. Putting a card back on the archive therefore takes two words, and which words those
    /// are is a fact about the shelf rather than about what was done to the card (design D15).
    public var homecoming: [Card.Move] {
        switch self {
        case .active: [.restore]
        case .archived: [.restore, .archive]
        case .deleted: [.trash]
        }
    }

    /// What the user calls this shelf. `deleted` is the contract's word; nobody has ever
    /// called it that out loud.
    public var title: String {
        switch self {
        case .active: "Your mind"
        case .archived: "Archived"
        case .deleted: "Trash"
        }
    }
}
