import ComposableArchitecture
import SwiftUI

/// The palette, as a value the user owns.
///
/// Everything here is a plain number the user picked. That is the whole design, and the rest of
/// the file falls out of it: hex entry, WCAG contrast, `Codable` persistence and a shader uniform
/// are four things you can do with four `Double`s and none of them are things you can do with a
/// `Color`.

// MARK: - A colour, as four numbers

/// A colour the user authored: sRGB components, and nothing the system may reinterpret.
///
/// `Color` is deliberately *not* the storage type. A `Color` can be a semantic role (`.primary`), a
/// material, an asset — things that resolve differently depending on where they are drawn and that
/// cannot be turned back into four numbers. A theme's colours are none of those things. They are
/// exactly the numbers the user picked, and storing them as numbers is what lets hex entry, the
/// contrast maths and the persisted file each be *total* rather than each needing a conversion that
/// can fail.
public struct ThemeColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red.clamped()
        self.green = green.clamped()
        self.blue = blue.clamped()
        self.opacity = opacity.clamped()
    }

    /// The colour SwiftUI draws. `.sRGB` named explicitly: the numbers are sRGB, and letting the
    /// space be inferred is how a theme comes back a shade off on a wide-gamut display.
    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

// MARK: - Hex

extension ThemeColor {
    /// `#RRGGBB` or `#RRGGBBAA`, with or without the hash, in either case.
    ///
    /// Returns `nil` on anything else — which is what makes "an invalid value is rejected without
    /// corrupting the theme" a fact about the *type* rather than a promise the editor has to keep.
    /// A string that is not a colour never becomes one, so it can never be stored as one.
    public init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8,
              digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16)
        else { return nil }

        let hasAlpha = digits.count == 8
        func byte(_ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) / 255 }

        self.init(
            red: byte(hasAlpha ? 24 : 16),
            green: byte(hasAlpha ? 16 : 8),
            blue: byte(hasAlpha ? 8 : 0),
            opacity: hasAlpha ? byte(0) : 1
        )
    }

    /// What the user typed, given back to them. Alpha appears only when it is not 1 — a role that
    /// does not support opacity should not have to look at `FF` forever.
    public var hex: String {
        func byte(_ v: Double) -> UInt8 { UInt8((v * 255).rounded()) }
        let base = String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
        return opacity < 1 ? base + String(format: "%02X", byte(opacity)) : base
    }
}

// MARK: - Contrast

/// WCAG relative luminance, and the ratio between two of them.
///
/// The formula is the specification's, not an approximation of it: channels are linearised before
/// they are weighted, because perceived lightness is not the number in the file. Getting this wrong
/// in the flattering direction is how an app ships a contrast guard that passes everything.
public enum Contrast {
    /// The threshold the spec names for body text. Large text has a lower bar (3:1) — not offered,
    /// because a theme role does not know what size the text drawn in it will be, and guessing
    /// "large" is how you get a warning that never fires.
    public static let aa = 4.5

    public static func ratio(_ text: ThemeColor, on ground: ThemeColor) -> Double {
        let a = luminance(text)
        let b = luminance(ground)
        let (lighter, darker) = a > b ? (a, b) : (b, a)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Deliberately reads the three components and ignores `opacity`: the ratio between two
    /// translucent colours is not a number this app could honestly compute — it would need to know
    /// what is *behind* them, which is a different answer on every screen. That is not a hole in the
    /// maths, it is the reason the roles a ratio is measured on are opaque (see `Role.supportsOpacity`).
    static func luminance(_ c: ThemeColor) -> Double {
        func linear(_ v: Double) -> Double {
            v <= 0.039_28 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
    }
}

// MARK: - Roles

/// What a colour is *for*. The role is the colour's only name.
///
/// A view asks for `theme.textSecondary`, never for a colour — which is what makes "a role edited
/// once takes effect everywhere it is used" true by construction instead of true by diligence.
public enum Role: String, CaseIterable, Codable, Sendable, Identifiable {
    case background
    case surface
    case accent
    case textPrimary
    case textSecondary

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .background: "Background"
        case .surface: "Surface"
        case .accent: "Accent"
        case .textPrimary: "Text"
        case .textSecondary: "Secondary text"
        }
    }

    /// Whether this role means anything at less than full opacity.
    ///
    /// A ground and the text on it are opaque, and that is a rule rather than a limitation: a
    /// contrast ratio between two translucent colours is not measurable without knowing what sits
    /// behind them (see `Contrast.luminance`). An accent is always laid *on* a ground the app
    /// already knows, so its alpha is a real choice — and the craft layer spends it (the mesh blooms
    /// in accent at a dozen opacities, the substrate mixes toward it).
    public var supportsOpacity: Bool { self == .accent }
}

// MARK: - A palette

/// One appearance's worth of colours: the five roles, plus what each kind of card is coloured by.
public struct Palette: Codable, Equatable, Sendable {
    public var background: ThemeColor
    public var surface: ThemeColor
    public var accent: ThemeColor
    public var textPrimary: ThemeColor
    public var textSecondary: ThemeColor

    /// Per-card-type accents, keyed by the contract's own word for the kind.
    ///
    /// Keyed by `rawValue` rather than by `Card.Kind`, and *sparse* rather than total, for one
    /// reason each. The string keeps a persisted theme readable by the next version of the app: the
    /// day `mymind-api` learns a tenth kind of card, every theme already on a user's phone still
    /// decodes. And the sparseness is the fallback rule made structural — a kind with no colour of
    /// its own wears the theme's accent, so a monochrome mind is an empty dictionary rather than
    /// nine copies of the same value.
    var kinds: [String: ThemeColor] = [:]

    public init(
        background: ThemeColor,
        surface: ThemeColor,
        accent: ThemeColor,
        textPrimary: ThemeColor,
        textSecondary: ThemeColor,
        kinds: [String: ThemeColor] = [:]
    ) {
        self.background = background
        self.surface = surface
        self.accent = accent
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.kinds = kinds
    }

    public subscript(role: Role) -> ThemeColor {
        get {
            switch role {
            case .background: background
            case .surface: surface
            case .accent: accent
            case .textPrimary: textPrimary
            case .textSecondary: textSecondary
            }
        }
        set {
            switch role {
            case .background: background = newValue
            case .surface: surface = newValue
            case .accent: accent = newValue
            case .textPrimary: textPrimary = newValue
            case .textSecondary: textSecondary = newValue
            }
        }
    }

    /// Total by construction: every kind has a colour, because a kind nobody coloured wears the
    /// accent. There is no such thing as an uncoloured card.
    public subscript(kind: Card.Kind) -> ThemeColor {
        get { kinds[kind.rawValue] ?? accent }
        set { kinds[kind.rawValue] = newValue }
    }
}

// MARK: - Legibility

extension Palette {
    /// The pairs that text is actually read on. Four, because text is drawn in two roles and lands
    /// on two grounds — and a pairing the app never draws is a warning nobody can act on.
    public static let readingPairs: [(text: Role, ground: Role)] = [
        (.textPrimary, .background),
        (.textPrimary, .surface),
        (.textSecondary, .background),
        (.textSecondary, .surface)
    ]

    public func ratio(_ text: Role, on ground: Role) -> Double {
        Contrast.ratio(self[text], on: self[ground])
    }

    /// Every pairing that fails AA, with the number it failed by.
    ///
    /// It reports rather than forbids. The user may ship an illegible theme if they insist — it is
    /// their tool and their eyes — but they may not do it *unaware*, which is the only promise a
    /// contrast guard can honestly make.
    public var illegible: [Illegible] {
        Self.readingPairs.compactMap { pair in
            let measured = ratio(pair.text, on: pair.ground)
            guard measured < Contrast.aa else { return nil }
            return Illegible(text: pair.text, ground: pair.ground, ratio: measured)
        }
    }
}

/// A pairing the user cannot read, and by how much.
///
/// Identified by the *pair* rather than by either role in it — the same text role fails on two
/// different grounds, and they are two different findings about two different screens.
public struct Illegible: Equatable, Identifiable, Sendable {
    public let text: Role
    public let ground: Role
    public let ratio: Double

    public var id: String { "\(text.rawValue)-on-\(ground.rawValue)" }
}

// MARK: - A theme

/// Which of the two palettes a screen is drawing in.
public enum Appearance: String, CaseIterable, Codable, Sendable, Identifiable {
    case light
    case dark

    public var id: String { rawValue }
    public var title: String { self == .light ? "Light" : "Dark" }

    public init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .dark : .light
    }
}

/// A theme is **two** palettes, and that is the load-bearing decision of this feature.
///
/// The spec asks the app to respect the system light/dark appearance *regardless of the active
/// theme*. One set of role colours cannot: an authored `background: #FFFFFF` is not a dark mode, it
/// is a white app on a phone that asked for black. The alternative — hold one palette and *derive*
/// the other by rotating lightness — is the app inventing colours the user never chose, which is the
/// same refusal as D16 (prepending `https://` would be the app quietly saving something the user did
/// not type).
///
/// So both sides are authored, always. Presets ship both, a fork copies both, and a theme made from
/// scratch starts from the default's both — there is never an unauthored side, so nothing has to be
/// derived and nothing has to be guessed.
public struct Theme: Codable, Equatable, Identifiable, Sendable {
    /// A preset is shipped and read-only; an authored theme is the user's and editable. The
    /// distinction exists so that "fork a preset" can be a real thing that leaves the preset alone —
    /// and so that a preset can be *improved by a later version of the app*, which it could not be
    /// if it were a row of data copied onto the user's disk on first launch.
    public enum Origin: String, Codable, Sendable {
        case preset
        case authored
    }

    public var id: UUID
    public var name: String
    public var origin: Origin
    public var light: Palette
    public var dark: Palette

    public init(id: UUID, name: String, origin: Origin, light: Palette, dark: Palette) {
        self.id = id
        self.name = name
        self.origin = origin
        self.light = light
        self.dark = dark
    }

    public subscript(appearance: Appearance) -> Palette {
        get { appearance == .light ? light : dark }
        set {
            switch appearance {
            case .light: light = newValue
            case .dark: dark = newValue
            }
        }
    }

    public var isEditable: Bool { origin == .authored }

    /// The user's own copy of this theme, in every respect but the name and the id.
    func forked(id: UUID, name: String) -> Theme {
        Theme(id: id, name: name, origin: .authored, light: light, dark: dark)
    }
}

// MARK: - The book of themes

/// Everything the app knows about themes: the ones the user made, and which one is on.
///
/// The presets are **not** in here. They live in code, so the persisted file holds only what the
/// user actually authored — which means a preset can be fixed or added in a later version and reach
/// everyone, and a corrupt or absent file costs the user nothing they made.
public struct ThemeBook: Codable, Equatable, Sendable {
    public var authored: [Theme]
    public var activeID: Theme.ID

    public init(authored: [Theme] = [], activeID: Theme.ID = Theme.fallback.id) {
        self.authored = authored
        self.activeID = activeID
    }

    public var all: [Theme] { Theme.presets + authored }

    /// Total: an `activeID` naming a theme that is gone — deleted, or shipped by a version of the
    /// app that no longer exists — resolves to the default rather than to nothing. There is no state
    /// of this app in which there is no theme.
    public var active: Theme {
        all.first { $0.id == activeID } ?? .fallback
    }
}

// MARK: - The theme, resolved

/// The active theme, flattened to the appearance actually on screen. This is what views read; no
/// view ever sees a `Theme`, and so no view has to know that there are two palettes in one.
public struct ResolvedTheme: Equatable, Sendable {
    public let palette: Palette
    public let appearance: Appearance

    public var background: Color { palette.background.color }
    public var surface: Color { palette.surface.color }
    public var accent: Color { palette.accent.color }
    public var textPrimary: Color { palette.textPrimary.color }
    public var textSecondary: Color { palette.textSecondary.color }

    /// What a card of this kind is coloured by — its own accent if the theme gave it one, the
    /// theme's accent if it did not.
    public func accent(for kind: Card.Kind) -> Color { palette[kind].color }
}

extension Theme {
    public func resolved(for appearance: Appearance) -> ResolvedTheme {
        ResolvedTheme(palette: self[appearance], appearance: appearance)
    }
}

extension EnvironmentValues {
    /// The theme every view reads and no view owns.
    ///
    /// The default is the shipped light palette so that a preview or a detached view renders in
    /// *something* honest rather than crashing or going black. The root always overrides it, with
    /// the appearance the system actually asked for.
    @Entry public var theme: ResolvedTheme = Theme.fallback.resolved(for: .light)
}

// MARK: - Persistence

/// Where the user's themes are written.
///
/// Documents, not Caches: a theme the user spent an evening on is not regenerable, and the OS may
/// reclaim a cache whenever it likes. (`MediaMemory` is the opposite case and lives in Caches for
/// the opposite reason — it can always be learned again from the media.)
///
/// A named value rather than a string literal because two things need to agree on it: the app, which
/// writes it, and the UI-test seam, which clears it so a journey starts from a palette it knows. A
/// filename spelled twice is a filename that will one day be spelled two ways.
public enum ThemeStore {
    public static var url: URL { .documentsDirectory.appending(component: "themes.json") }
}

extension SharedKey where Self == FileStorageKey<ThemeBook>.Default {
    /// Under test and in previews `swift-sharing` resolves file storage to memory, so no test writes
    /// a theme to anybody's disk.
    public static var themeBook: Self {
        Self[.fileStorage(ThemeStore.url), default: ThemeBook()]
    }
}

// MARK: - Presets

extension Theme {
    /// The one the app is wearing when it is first opened, and the one it falls back to when a theme
    /// is deleted out from under it.
    public static var fallback: Theme { .mind }

    public static let presets: [Theme] = [.mind, .paper, .ink]

    /// **Mind** — the shipped default. Nine card kinds, nine hues: the only place in the app where a
    /// colour carries information rather than mood. A blue dot in the graph is an article.
    public static let mind = Theme(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Mind",
        origin: .preset,
        light: Palette(
            background: ThemeColor(hex: "FFFFFF")!,
            surface: ThemeColor(hex: "F4F4F7")!,
            accent: ThemeColor(hex: "5B5BD6")!,
            textPrimary: ThemeColor(hex: "12121A")!,
            textSecondary: ThemeColor(hex: "6A6A7B")!,
            kinds: [
                "article": ThemeColor(hex: "3B82F6")!,
                "image": ThemeColor(hex: "DB2777")!,
                "note": ThemeColor(hex: "D97706")!,
                "product": ThemeColor(hex: "16A34A")!,
                "book": ThemeColor(hex: "7C3AED")!,
                "video": ThemeColor(hex: "DC2626")!,
                "social": ThemeColor(hex: "0891B2")!,
                "movie": ThemeColor(hex: "4F46E5")!,
                "audio": ThemeColor(hex: "0D9488")!
            ]
        ),
        dark: Palette(
            background: ThemeColor(hex: "0B0B0F")!,
            surface: ThemeColor(hex: "17171F")!,
            accent: ThemeColor(hex: "8B8BF0")!,
            textPrimary: ThemeColor(hex: "F2F2F7")!,
            textSecondary: ThemeColor(hex: "9C9CAD")!,
            kinds: [
                "article": ThemeColor(hex: "60A5FA")!,
                "image": ThemeColor(hex: "F472B6")!,
                "note": ThemeColor(hex: "FBBF24")!,
                "product": ThemeColor(hex: "4ADE80")!,
                "book": ThemeColor(hex: "A78BFA")!,
                "video": ThemeColor(hex: "F87171")!,
                "social": ThemeColor(hex: "22D3EE")!,
                "movie": ThemeColor(hex: "818CF8")!,
                "audio": ThemeColor(hex: "2DD4BF")!
            ]
        )
    )

    /// **Paper** — warm, and deliberately monochrome: it colours no kind at all, so every card wears
    /// the one accent. Not a gap in the preset — it is what the sparse `kinds` dictionary *means*,
    /// shipped as a thing you can look at.
    public static let paper = Theme(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        name: "Paper",
        origin: .preset,
        light: Palette(
            background: ThemeColor(hex: "FBF7F0")!,
            surface: ThemeColor(hex: "F1E9DC")!,
            accent: ThemeColor(hex: "9A6234")!,
            textPrimary: ThemeColor(hex: "2A2119")!,
            textSecondary: ThemeColor(hex: "6E6154")!
        ),
        dark: Palette(
            background: ThemeColor(hex: "14110D")!,
            surface: ThemeColor(hex: "211C16")!,
            accent: ThemeColor(hex: "D6A26A")!,
            textPrimary: ThemeColor(hex: "F5EFE4")!,
            textSecondary: ThemeColor(hex: "A99B89")!
        )
    )

    /// **Ink** — maximum legibility. Every reading pair is far past AA, which is the point: the
    /// contrast guard is not a warning label bolted on at the end, it is a thing the shipped palettes
    /// are answerable to, and this is the one that answers loudest.
    public static let ink = Theme(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
        name: "Ink",
        origin: .preset,
        light: Palette(
            background: ThemeColor(hex: "FFFFFF")!,
            surface: ThemeColor(hex: "EDEDED")!,
            accent: ThemeColor(hex: "C81E1E")!,
            textPrimary: ThemeColor(hex: "000000")!,
            textSecondary: ThemeColor(hex: "3D3D3D")!
        ),
        dark: Palette(
            background: ThemeColor(hex: "000000")!,
            surface: ThemeColor(hex: "1A1A1A")!,
            accent: ThemeColor(hex: "FF5C5C")!,
            textPrimary: ThemeColor(hex: "FFFFFF")!,
            textSecondary: ThemeColor(hex: "C7C7C7")!
        )
    )
}

extension Double {
    fileprivate func clamped() -> Double { min(max(self, 0), 1) }
}
