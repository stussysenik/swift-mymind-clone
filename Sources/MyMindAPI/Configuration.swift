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
        let configured = environment[baseURLKey]
            ?? bundle.object(forInfoDictionaryKey: baseURLKey) as? String

        guard let configured, let url = URL(string: configured) else {
            return localDevelopmentURL
        }
        return url
    }
}
