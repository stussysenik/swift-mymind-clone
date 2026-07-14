#if DEBUG
    import MyMindAPI
    import MyMindCore
    import SwiftUI

    /// The UI-test seam: it bypasses the sign-in *screen*, never the backend's auth.
    ///
    /// When the launch environment carries fixture credentials, we exchange them for a
    /// real Surreal JWT before the app's root view is ever constructed. `AppReducer`
    /// then finds a token exactly where a returning user's would be and restores into
    /// `.authenticated` down its normal path — no test-only session state, and every
    /// request the journey makes afterwards carries a genuine token minted this run.
    ///
    /// The whole file is `#if DEBUG`: a Release binary does not disable this, it does
    /// not contain it.
    enum TestSession {
        struct Credentials {
            let email: String
            let password: String
        }

        static let emailKey = "MYMIND_TEST_EMAIL"
        static let passwordKey = "MYMIND_TEST_PASSWORD"

        static var requested: Credentials? {
            let environment = ProcessInfo.processInfo.environment
            guard let email = environment[emailKey], let password = environment[passwordKey]
            else { return nil }
            return Credentials(email: email, password: password)
        }

        static let resetThemesKey = "MYMIND_TEST_RESET_THEMES"

        /// Forgets every theme the user authored, before the app has read them.
        ///
        /// A theme is the one thing this app persists that a journey *writes* — so without this,
        /// every run would leave another authored theme behind in the simulator's container and the
        /// fixture would drift a palette at a time (the reason `Fixture.discard` exists for the
        /// capture journey). Clearing it is also what lets the theming journey assert against a
        /// palette it knows the name of.
        ///
        /// It must happen before `AppReducer.State()` — `@Shared(.themeBook)` reads the file the
        /// moment the state is constructed — which is why `MyMindApp` calls it while *making* the
        /// store rather than in an initialiser that would already be too late.
        static func resetThemesIfRequested() {
            guard ProcessInfo.processInfo.environment[resetThemesKey] != nil else { return }
            try? FileManager.default.removeItem(at: ThemeStore.url)
        }

        /// A seam that fails quietly is worse than no seam: the journey would land on the
        /// sign-in screen and report a missing button instead of the real cause. So the
        /// two ways this can go wrong — bad fixture, backend down — end the run loudly.
        static func mintSession(_ credentials: Credentials) async {
            do {
                let result = try await MyMindClient().signIn(
                    email: credentials.email,
                    password: credentials.password
                )
                guard result == .signedIn else {
                    fatalError("Test seam: \(credentials.email) rejected. Run Scripts/seed-test-data.sh.")
                }
            } catch {
                fatalError("Test seam: sign-in failed (\(error)). Is mymind-api running?")
            }
        }
    }

    /// Holds the app back until the session exists, so a journey never sees a frame of
    /// the sign-in screen. Absent the fixture credentials it is a pass-through — a
    /// developer running the Debug app sees the app they expect.
    struct TestSessionGate<Content: View>: View {
        @ViewBuilder let content: () -> Content
        @State private var minted = false

        var body: some View {
            Group {
                if let credentials = TestSession.requested, !minted {
                    ProgressView()
                        .task {
                            await TestSession.mintSession(credentials)
                            minted = true
                        }
                } else {
                    content()
                }
            }
        }
    }
#endif
