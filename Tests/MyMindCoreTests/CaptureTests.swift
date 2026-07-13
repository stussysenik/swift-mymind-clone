import Foundation
import Testing

@testable import MyMindCore

@Suite("What the user typed")
struct CaptureTests {
    @Test("a link is a link")
    func linkIsALink() {
        #expect(
            Capture(text: "https://example.com/a") == .link(URL(string: "https://example.com/a")!)
        )
        #expect(Capture(text: "http://example.com")?.kind == .article)
    }

    @Test("surrounding whitespace is not part of the address")
    func trimsTheEdges() {
        // A pasted link routinely arrives with a newline stapled to it.
        #expect(Capture(text: "  https://example.com \n") == .link(URL(string: "https://example.com")!))
    }

    @Test("prose is a note")
    func proseIsANote() {
        #expect(Capture(text: "ask her about the ferry") == .note("ask her about the ferry"))
        #expect(Capture(text: "hello")?.kind == .note)
    }

    /// The decision worth stating out loud: a bare host is prose to us.
    ///
    /// `example.com` is an address to a machine and a word to a person, and a client that quietly
    /// prepends `https://` is a client that occasionally saves the wrong thing — silently, and in a
    /// way the user cannot see until they open the card. Everything that actually hands a user a URL
    /// hands over its scheme too, so the guess buys almost nothing and costs the one thing capture
    /// cannot afford.
    @Test("a bare host is not assumed to be an address")
    func bareHostIsANote() {
        #expect(Capture(text: "example.com") == .note("example.com"))
        // And a scheme we cannot fetch is not one either: the backend reads pages over HTTP.
        #expect(Capture(text: "mailto:her@example.com") == .note("mailto:her@example.com"))
    }

    @Test("an empty box is not a capture")
    func nothingIsNotACapture() {
        #expect(Capture(text: "") == nil)
        #expect(Capture(text: "   \n ") == nil)
    }

    @Test("what the user typed is what comes back to them")
    func carriesTheUsersOwnWords() {
        // What a refused save hands back to the field, and what a draft tile shows while it stands
        // in for the card. In both places it has to be the user's own words.
        #expect(Capture(text: "https://example.com/a")?.text == "https://example.com/a")
        #expect(Capture(text: " a thought ")?.text == "a thought")
    }
}
