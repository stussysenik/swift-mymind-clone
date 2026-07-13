import Foundation

/// The mind, as a graph: the cards, and what the cards themselves say connects them.
///
/// Every edge in here is a fact *already on the card* — a tag it carries, or a weave the user
/// asked for — never a similarity this client guessed. That line is the whole design. The
/// contract declares four kinds of edge (semantic/tag/manual/temporal) and `GET /v1/graph`
/// emits **none** of them: the edge table has the right shape and nothing writing to it. So the
/// graph is drawn from the facts the cards already ship, and the server's edges are merged in
/// the day it has any — which is why `Edge.Kind` carries `semantic` that this client never
/// derives (task 6.3).
///
/// The nodes are the cards the app *holds*. A graph node from the contract carries only an id,
/// a title and a type — no tags — so it could be drawn but never connected, and never opened.
/// A dot you cannot join to anything and cannot tap is not a node; it is a smudge.
public struct Graph: Equatable, Sendable {
    /// What connects two cards, and how surprising the connection is.
    ///
    /// Weight is in one currency across every kind: **nats of surprise**, `log(N/df)`. A tag
    /// that every card carries scores `log(1) = 0` and joins nothing — which is the correct
    /// answer, arrived at by the arithmetic rather than by a threshold somebody tuned. That
    /// single fact is what keeps this from being a hairball: on the seeded corpus, `fixture`
    /// sits on all six cards and contributes exactly zero, while `looking` — on two of them —
    /// is the one line that survives.
    public struct Edge: Equatable, Sendable, Hashable {
        /// The contract's own vocabulary. `temporal` is absent because the client will not
        /// invent it: two cards saved the same afternoon are not thereby about each other, and
        /// an edge that says they are would be this client guessing.
        public enum Kind: String, Equatable, Sendable, Hashable {
            case tag, manual, semantic
        }

        public var a: Card.ID
        public var b: Card.ID
        public var kind: Kind
        public var weight: Double

        public init(a: Card.ID, b: Card.ID, kind: Kind, weight: Double) {
            // An edge is a fact about a *pair*, not about an order. Normalising the ends here is
            // what makes "these two are joined" answerable once rather than twice, and what lets
            // a server edge and a derived one be recognised as the same claim.
            (self.a, self.b) = a <= b ? (a, b) : (b, a)
            self.kind = kind
            self.weight = weight
        }
    }

    public var nodes: [Card]
    public var edges: [Edge]

    public init(nodes: [Card] = [], edges: [Edge] = []) {
        self.nodes = nodes
        self.edges = edges
    }

    public var isEmpty: Bool { nodes.isEmpty }

    /// A graph with nodes and nothing joining them. Not an error and not an empty graph — it is
    /// a mind whose cards have not yet been given anything in common, and it renders as exactly
    /// that rather than as a failure.
    public var isUnconnected: Bool { !nodes.isEmpty && edges.isEmpty }
}

extension Graph {
    /// The graph the cards themselves describe.
    ///
    /// Pure, and the only place an edge is ever born. Two kinds are derivable from what a card
    /// carries:
    ///
    /// **Tag.** Two cards sharing a tag are joined, weighted by how much that sharing tells you.
    /// A tag on every card tells you nothing (`log(N/N) = 0`, no edge); a tag on two of three
    /// thousand tells you almost everything. This is inverse document frequency, and it is here
    /// because it is the canonical answer to precisely this question — not because the graph
    /// needed decorating with an acronym.
    ///
    /// **Manual.** A woven card names its parents in `metadata.sources`. The user asked for that
    /// card to exist; it is the least deniable connection in the system. It is weighted as
    /// `log(N/2)` — the score a tag would earn if it sat on exactly these two cards and nothing
    /// else — because that is precisely what a weave *is*: an assertion about this pair alone.
    /// Which means no kind needs its own stiffness knob. One currency, one spring law.
    public static func of(_ cards: some Collection<Card>) -> Graph {
        let nodes = Array(cards)
        let held = Set(nodes.map(\.id))
        let corpus = Double(nodes.count)

        // How many cards carry each tag — the `df` of `log(N/df)`, and the only reason this
        // needs a pass over the corpus before it can weigh a single pair.
        var frequency: [String: Int] = [:]
        for card in nodes {
            for tag in Set(card.tags) { frequency[tag, default: 0] += 1 }
        }

        /// What one shared tag is worth. Zero for a tag everything has, and it climbs as the tag
        /// gets rarer. `max(1, df)` guards nothing real — a tag we are weighing is on at least
        /// one card by construction — but it keeps the arithmetic total.
        func surprise(_ tag: String) -> Double {
            log(corpus / Double(max(1, frequency[tag] ?? 1)))
        }

        var edges: [Edge] = []

        for (index, card) in nodes.enumerated() {
            let tags = Set(card.tags)

            for other in nodes[nodes.index(after: index)...] {
                let shared = tags.intersection(other.tags)
                guard !shared.isEmpty else { continue }

                let weight = shared.reduce(0) { $0 + surprise($1) }
                // Nothing in common that is worth anything is nothing in common. A zero-weight
                // spring is a spring that does not pull, so dropping it changes no physics — it
                // only stops the renderer from drawing a line that means nothing, and stops the
                // corpus from growing an edge for every pair of cards that share the word the
                // whole corpus shares.
                guard weight > 0 else { continue }

                edges.append(Edge(a: card.id, b: other.id, kind: .tag, weight: weight))
            }

            // A weave's parents. `sources` may name a card the shelf does not hold — the weave
            // outlives its parents being archived — and an edge to a node that is not on screen
            // is an edge to nowhere, so it is dropped rather than drawn into the void.
            for source in card.sources where held.contains(source) && source != card.id {
                edges.append(Edge(a: card.id, b: source, kind: .manual, weight: log(corpus / 2)))
            }
        }

        return Graph(nodes: nodes, edges: edges)
    }

    /// The server's edges, laid over the ones the cards already told us.
    ///
    /// The day `mymind-api` writes its edge table, semantic connections arrive here and the graph
    /// gains the one kind this client refuses to invent — with no other change anywhere above this
    /// line. Today it merges an empty list, which is not a no-op worth deleting: it is the seam
    /// the backend's work lands in, and its absence is the whole of task 6.3.
    ///
    /// An edge naming a card we do not hold is dropped, for the same reason a weave's missing
    /// parent is: there is no node to join.
    public func merging(_ server: [Edge]) -> Graph {
        let held = Set(nodes.map(\.id))
        // The server's word wins on any pair it also has an opinion about: it has read the cards,
        // and this client has only counted their tags.
        let claimed = Set(server.filter { held.contains($0.a) && held.contains($0.b) })
        let mine = edges.filter { edge in !claimed.contains { $0.a == edge.a && $0.b == edge.b } }

        return Graph(nodes: nodes, edges: mine + claimed.sorted { ($0.a, $0.b) < ($1.a, $1.b) })
    }
}
