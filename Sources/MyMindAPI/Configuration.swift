import Foundation

/// Where `mymind-api` lives. A local self-hosted backend and the cloud deployment
/// differ only by this value — never by code.
///
/// Resolution order: `MYMIND_API_BASE_URL` in the environment (tests, CLI, schemes),
/// then the same key in the app's Info.plist (shipped builds), then local dev.
public enum MyMindConfiguration {
    public static let baseURLKey = "MYMIND_API_BASE_URL"

    /// The `mymind-api` origin. Dev default matches `bun run start`.
    public static let localDevelopmentURL = URL(string: "http://localhost:3001")!

    public static func serverURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main
    ) -> URL {
        resolve(
            environmentValue: environment[baseURLKey],
            plistValue: bundle.object(forInfoDictionaryKey: baseURLKey) as? String
        )
    }

    /// The pure resolution the app ships on: the environment overrides the Info.plist
    /// injection, and a missing *or blank* value — an unexpanded `$(MYMIND_API_BASE_URL)`
    /// in a mis-configured archive — falls back to local dev. That fallback is the exact
    /// WS0 hazard: a Release build silently pointed at a server the tester's phone has
    /// no localhost for. Kept a distinct function so the fallback is reachable by a test
    /// without an app bundle; the guard against it actually reaching a shipped build
    /// lives in `project.yml` (Release → the live origin) and is covered by test.
    static func resolve(environmentValue: String?, plistValue: String?) -> URL {
        let configured = (environmentValue ?? plistValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let configured, !configured.isEmpty, let url = URL(string: configured) else {
            return localDevelopmentURL
        }
        return url
    }
}
