import ComposableArchitecture
import SwiftUI

/// Authoring the palette.
///
/// **You edit the theme you are wearing.** There is no "which theme is open in the editor" separate
/// from "which theme is on" — selecting a theme puts it on, and the colours you drag are the app's
/// colours while you drag them. That is not a shortcut around the live-preview requirement; it *is*
/// the live-preview requirement, arrived at by deleting the state that would have made it a
/// problem. A detached editor would have to answer "what is the app showing while I edit a theme it
/// is not wearing?" and every answer to that question is a lie or a second renderer.
@Reducer
public struct ThemeReducer {
    @ObservableState
    public struct State: Equatable, Sendable {
        /// The same value the root is resolving into the environment — not a copy of it. An edit
        /// here lands there, which is why the app repaints under the picker rather than after it.
        @Shared(.themeBook) public var book: ThemeBook

        /// Which side of the theme is being authored (D25: a theme is two palettes). Seeded from the
        /// appearance the user is actually looking at, because the side you can see is the side you
        /// meant to edit.
        public var appearance: Appearance

        public init(appearance: Appearance = .light) {
            self.appearance = appearance
        }

        /// Where the theme now on sits among the user's own — `nil` when a preset is on.
        ///
        /// Not a hole: it is the read-only rule, in the one place that can enforce it. Every write in
        /// this reducer goes through it, so "a preset is left unmodified" is a property of the
        /// reducer rather than a discipline the view has to keep.
        var editable: Int? {
            book.authored.firstIndex { $0.id == book.activeID }
        }
    }

    public enum Action: Equatable {
        case appearanceSwitched(Appearance)
        case themeSelected(Theme.ID)
        case roleChanged(Role, ThemeColor)
        case kindChanged(Card.Kind, ThemeColor)
        case renamed(String)
        /// Copy what is on into a theme of the user's own, and put *that* on.
        case duplicateTapped
        case newTapped
        case deleteTapped(Theme.ID)
        /// Give every kind of card back to the accent — the sparse dictionary, emptied.
        case kindsClearedTapped
        /// The escape hatch: back to the shipped palette, keeping every theme the user made.
        case resetTapped
        case doneTapped
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case done
        }
    }

    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .appearanceSwitched(appearance):
                state.appearance = appearance
                return .none

            case let .themeSelected(id):
                state.$book.withLock { $0.activeID = id }
                return .none

            case let .roleChanged(role, color):
                guard let index = state.editable else { return .none }
                // The invariant lives here and nowhere else: a ground or a body of text is opaque,
                // whichever surface asked. A hex field could otherwise type an alpha onto a
                // background that the contrast guard then has no honest way to measure.
                let value = role.supportsOpacity ? color : ThemeColor(
                    red: color.red, green: color.green, blue: color.blue
                )
                let appearance = state.appearance
                state.$book.withLock { $0.authored[index][appearance][role] = value }
                return .none

            case let .kindChanged(kind, color):
                guard let index = state.editable else { return .none }
                let appearance = state.appearance
                state.$book.withLock { $0.authored[index][appearance][kind] = color }
                return .none

            case let .renamed(name):
                guard let index = state.editable else { return .none }
                state.$book.withLock { $0.authored[index].name = name }
                return .none

            case .duplicateTapped:
                return fork(&state, source: state.book.active)

            case .newTapped:
                // There is no such thing as a theme from scratch. A colour the user has not picked
                // yet still has to *be* something on screen, and the honest something is the one the
                // app shipped — so "new" is a fork of the default, named for the user to rename.
                return fork(&state, source: .fallback, named: "New Theme")

            case let .deleteTapped(id):
                state.$book.withLock { book in
                    book.authored.removeAll { $0.id == id }
                    // `ThemeBook.active` already falls back, so a dangling id would be harmless —
                    // but persisting one would be writing down something untrue.
                    if book.activeID == id { book.activeID = Theme.fallback.id }
                }
                return .none

            case .kindsClearedTapped:
                guard let index = state.editable else { return .none }
                let appearance = state.appearance
                state.$book.withLock { $0.authored[index][appearance].kinds = [:] }
                return .none

            case .resetTapped:
                state.$book.withLock { $0.activeID = Theme.fallback.id }
                return .none

            case .doneTapped:
                return .send(.delegate(.done))

            case .delegate:
                return .none
            }
        }
    }

    /// The user's own copy of a theme, put on the moment it exists — because a theme you have to go
    /// and *find* after duplicating it is a theme you have to be told about.
    private func fork(
        _ state: inout State,
        source: Theme,
        named base: String? = nil
    ) -> Effect<Action> {
        let name = state.book.unique(base ?? source.name)
        let copy = source.forked(id: uuid(), name: name)
        state.$book.withLock {
            $0.authored.append(copy)
            $0.activeID = copy.id
        }
        return .none
    }
}

extension ThemeBook {
    /// A name no theme is already using. Two themes called "Mind" are two themes the user cannot
    /// tell apart in the one place they are asked to choose between them.
    func unique(_ base: String) -> String {
        let taken = Set(all.map(\.name))
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}

// MARK: - The editor

/// One screen, because there is one question: what does the app look like?
///
/// The themes you can wear, the colours of the one you are wearing, and — always visible, never a
/// separate audit you have to go and run — what the contrast maths says about it.
public struct ThemeEditorView: View {
    @Bindable var store: StoreOf<ThemeReducer>

    public init(store: StoreOf<ThemeReducer>) {
        self.store = store
    }

    private var active: Theme { store.book.active }
    private var palette: Palette { active[store.appearance] }
    private var editable: Bool { active.isEditable }

    public var body: some View {
        NavigationStack {
            Form {
                themes
                colours
                kinds
                legibility
                manage
            }
            .navigationTitle("Appearance")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { store.send(.doneTapped) }
                        .accessibilityIdentifier(AccessibilityID.themeDone)
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.themeEditor)
    }

    // MARK: Themes

    private var themes: some View {
        Section("Theme") {
            ForEach(store.book.all) { theme in
                Button {
                    store.send(.themeSelected(theme.id))
                } label: {
                    HStack {
                        Swatches(palette: theme[store.appearance])
                        Text(theme.name)
                        Spacer()
                        if theme.id == active.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.theme(theme.name))
                .swipeActions {
                    // A `Form` is a `List`, so here a swipe is exactly the right gesture — which is
                    // the other half of D14 rather than a contradiction of it: the masonry has no
                    // row to slide, and this does.
                    if theme.isEditable {
                        Button("Delete", role: .destructive) {
                            store.send(.deleteTapped(theme.id))
                        }
                    }
                }
            }
        }
    }

    // MARK: Colours

    private var colours: some View {
        Section {
            Picker("Appearance", selection: Binding(
                get: { store.appearance },
                set: { store.send(.appearanceSwitched($0)) }
            )) {
                ForEach(Appearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            ForEach(Role.allCases) { role in
                RoleRow(
                    title: role.title,
                    key: role.rawValue,
                    colour: palette[role],
                    opacity: role.supportsOpacity,
                    editable: editable
                ) { store.send(.roleChanged(role, $0)) }
            }
        } header: {
            Text("Colours")
        } footer: {
            if editable {
                // Said once, here, rather than implied by a disabled control the user has to
                // discover is disabled.
                Text("Both appearances are yours to author — a colour that must sit on white and on black is not one colour.")
            } else {
                Text("\(active.name) is a shipped theme. Duplicate it to make it yours.")
            }
        }
    }

    // MARK: Kinds

    private var kinds: some View {
        Section {
            ForEach(Card.Kind.allCases, id: \.self) { kind in
                RoleRow(
                    title: kind.rawValue.capitalized,
                    symbol: kind.symbol,
                    key: kind.rawValue,
                    colour: palette[kind],
                    opacity: false,
                    editable: editable
                ) { store.send(.kindChanged(kind, $0)) }
            }
        } header: {
            Text("Card kinds")
        } footer: {
            Text("A kind with no colour of its own wears the accent — which is what makes a monochrome mind an empty list rather than nine copies of one colour.")
        }
    }

    // MARK: Legibility

    /// Both appearances, always — not just the one being authored.
    ///
    /// A theme is illegible in the appearance the *user's phone* is in, which is not necessarily the
    /// one its author was looking at. Warning only about the visible side would let someone build a
    /// dark mode nobody can read and never be told.
    private var legibility: some View {
        Section("Legibility") {
            ForEach(Appearance.allCases) { appearance in
                let failures = active[appearance].illegible
                if failures.isEmpty {
                    Label("\(appearance.title): every text pair passes AA", systemImage: "checkmark.seal")
                        .foregroundStyle(.green)
                        .font(.footnote)
                } else {
                    ForEach(failures) { failure in
                        Label {
                            Text("\(appearance.title): \(failure.text.title) on \(failure.ground.title) is \(ratio(failure.ratio)) — AA needs \(ratio(Contrast.aa))")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .foregroundStyle(.orange)
                        .font(.footnote)
                        .accessibilityIdentifier(AccessibilityID.themeContrastWarning)
                    }
                }
            }
        }
    }

    private func ratio(_ value: Double) -> String {
        String(format: "%.1f:1", value)
    }

    // MARK: Manage

    private var manage: some View {
        Section {
            if editable {
                TextField("Name", text: Binding(
                    get: { active.name },
                    set: { store.send(.renamed($0)) }
                ))
                .accessibilityIdentifier(AccessibilityID.themeName)

                Button("Use the accent for every kind") {
                    store.send(.kindsClearedTapped)
                }
            }

            Button("Duplicate \(active.name)") { store.send(.duplicateTapped) }
                .accessibilityIdentifier(AccessibilityID.themeDuplicate)

            Button("New theme") { store.send(.newTapped) }
                .accessibilityIdentifier(AccessibilityID.themeNew)

            Button("Reset to \(Theme.fallback.name)") { store.send(.resetTapped) }
                .accessibilityIdentifier(AccessibilityID.themeReset)
        } footer: {
            Text("Resetting puts the shipped theme back on. It deletes nothing you made.")
        }
    }
}

/// The five roles at a glance, so a theme in the list is recognisable before it is worn.
private struct Swatches: View {
    let palette: Palette

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Role.allCases) { role in
                RoundedRectangle(cornerRadius: 2)
                    .fill(palette[role].color)
                    .frame(width: 8, height: 16)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.separator, lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// One colour: picked, or typed.
///
/// The picker is for choosing and the field is for *reproducing* — a theme you can only match by eye
/// is a theme you cannot share, restore, or copy off a brand sheet. They are two ways into the same
/// value and neither is the primary one.
private struct RoleRow: View {
    var title: String
    var symbol: String?
    /// What this colour is for, as the accessibility tree spells it — `Role.rawValue` or
    /// `Card.Kind.rawValue`. The row does not care which; both are the same kind of answer.
    let key: String
    let colour: ThemeColor
    let opacity: Bool
    let editable: Bool
    let change: (ThemeColor) -> Void

    /// The half-typed hex is view-local on purpose. A string that is not yet a colour is not a fact
    /// about the app's theme, and the app's theme is the thing that gets persisted — so an unparsed
    /// `"#12"` never enters the state that a file is written from. Rejection is `ThemeColor(hex:)`
    /// returning `nil`, which is a tested pure function rather than a rule the view remembers.
    @State private var typed = ""
    @FocusState private var focused: Bool

    /// What the system needs to turn a `Color` the user just dragged back into four numbers.
    @Environment(\.self) private var environment

    var body: some View {
        HStack {
            ColorPicker(selection: picked, supportsOpacity: opacity) {
                Label {
                    Text(title)
                } icon: {
                    if let symbol {
                        Image(systemName: symbol).foregroundStyle(colour.color)
                    }
                }
            }
            .disabled(!editable)

            // No autocapitalisation modifier: `ThemeColor(hex:)` reads either case, and the field is
            // rewritten from the colour's own uppercase spelling the moment it commits.
            TextField("Hex", text: $typed)
                .font(.footnote.monospaced())
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .frame(width: 84)
                .focused($focused)
                .disabled(!editable)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                .accessibilityIdentifier(AccessibilityID.themeHex(key))
        }
        .onAppear { typed = colour.hex }
        // While the field has focus the user is mid-word; anything else would overwrite what they
        // are typing with what they have not finished typing.
        .onChange(of: colour) { _, now in if !focused { typed = now.hex } }
    }

    private var picked: Binding<Color> {
        Binding(
            get: { colour.color },
            set: { new in
                let resolved = new.resolve(in: environment)
                change(
                    ThemeColor(
                        red: Double(resolved.red),
                        green: Double(resolved.green),
                        blue: Double(resolved.blue),
                        opacity: Double(resolved.opacity)
                    )
                )
            }
        )
    }

    /// An invalid hex is not applied and does not linger: the field goes back to saying what the
    /// colour actually is, so the user is never left looking at a value the app is not using.
    private func commit() {
        guard editable, let parsed = ThemeColor(hex: typed) else {
            typed = colour.hex
            return
        }
        change(parsed)
        typed = parsed.hex
    }
}
