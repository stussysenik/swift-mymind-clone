import Foundation
import MyMindAPI

/// What the user has just said to keep.
///
/// Two things, because two is all a client can honestly tell apart: a link, which is an address the
/// backend can go and read, and something the user wrote, which is already the whole of what it is.
/// Anything finer — that a link is a video, a product, a book — is a judgement made by *reading the
/// page*, and reading pages is the backend's job (D4). So the app never guesses a card's type; it
/// reports which of the two kinds of thing it was handed, and lets the enrichment say the rest.
public enum Capture: Equatable, Sendable {
    case link(URL)
    case note(String)

    /// What the user typed, read as one or the other.
    ///
    /// A link needs its scheme. `example.com` is a host to a machine and a word to a person, and a
    /// client that quietly prepends `https://` to prose is a client that saves the wrong thing — so
    /// the guess is not made. Everything that actually hands a user a URL (a share sheet, a copy
    /// button, a browser's address bar) hands over the scheme with it.
    ///
    /// Nothing at all — an empty box, or a boxful of spaces — is not a capture, and `nil` is how
    /// this says so. The Save button is disabled on exactly this answer, so the impossible state
    /// never reaches the reducer.
    public init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            url.host()?.isEmpty == false
        {
            self = .link(url)
        } else {
            self = .note(trimmed)
        }
    }

    /// The kind the card is made as. `article` is the contract's word for "a link nobody has read
    /// yet" — the enrichment is free to come back calling it a video, and the card we hold from then
    /// on is the card the server says it is.
    public var kind: Card.Kind {
        switch self {
        case .link: .article
        case .note: .note
        }
    }

    /// What the user actually typed: the tile shows this while the card does not exist yet, and the
    /// compose field is handed it back if the save is refused.
    public var text: String {
        switch self {
        case let .link(url): url.absoluteString
        case let .note(text): text
        }
    }

    var url: URL? {
        guard case let .link(url) = self else { return nil }
        return url
    }

    var content: String? {
        guard case let .note(text) = self else { return nil }
        return text
    }

    var wire: Operations.postV1Cards.Input.Body.jsonPayload._typePayload {
        switch self {
        case .link: .article
        case .note: .note
        }
    }
}

/// A card the user has made and the server has not yet named.
///
/// Deliberately *not* a `Card` carrying an invented id. A card is a thing the backend holds, and
/// every sentence the app can say about one — archive it, tag it, open it, ask what became of its
/// enrichment — is addressed to the backend by the id the backend gave it. A placeholder wearing a
/// client-minted id would be a card you could archive into a 404, and an identity that changes under
/// the user the moment the server answers. This is the honest shape: something standing in the feed,
/// exactly where the card is about to be, that cannot be mistaken for one (design D16).
public struct Draft: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let capture: Capture

    public init(id: UUID, capture: Capture) {
        self.id = id
        self.capture = capture
    }
}
