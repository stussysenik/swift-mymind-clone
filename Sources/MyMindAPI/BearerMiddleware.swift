import Foundation
import HTTPTypes
import OpenAPIRuntime

public enum MyMindError: Error, Equatable {
    /// The backend rejected our token. It has been cleared; the app must re-authenticate.
    /// Never retried unauthenticated — an unauthorized call must not silently degrade
    /// into showing someone else's (or stale) data.
    case unauthorized

    /// OpenAPIRuntime wraps anything a middleware throws in a `ClientError`, so callers
    /// never see our error bare. Reducers ask this instead of unwrapping by hand.
    public static func isUnauthorized(_ error: any Error) -> Bool {
        if let mine = error as? MyMindError { return mine == .unauthorized }
        if let wrapped = error as? ClientError {
            return isUnauthorized(wrapped.underlyingError)
        }
        return false
    }

    /// The backend was never reached: dead server, wrong `MYMIND_API_BASE_URL`, no
    /// network. Distinct from a rejected credential — the UI must not blame the user
    /// for a server that never answered.
    public static func isUnreachable(_ error: any Error) -> Bool {
        if error is URLError { return true }
        if let wrapped = error as? ClientError {
            return isUnreachable(wrapped.underlyingError)
        }
        return false
    }
}

/// Attaches the Surreal JWT to every `/v1` request, and treats a 401 as the end of
/// the session rather than something to paper over.
public struct BearerMiddleware: ClientMiddleware {
    private let tokens: any TokenStore
    private let onUnauthorized: @Sendable () -> Void

    public init(tokens: any TokenStore, onUnauthorized: @escaping @Sendable () -> Void = {}) {
        self.tokens = tokens
        self.onUnauthorized = onUnauthorized
    }

    /// `/v1/auth/*` is how you *get* a token, so it carries none — and its own 401
    /// means "wrong credentials", a normal documented outcome the sign-in screen
    /// renders. Only an authenticated route's 401 invalidates a session.
    private func isAuthRoute(_ request: HTTPRequest) -> Bool {
        request.path?.hasPrefix("/v1/auth") ?? false
    }

    public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard !isAuthRoute(request) else {
            return try await next(request, body, baseURL)
        }

        var request = request
        if let token = tokens.token() {
            request.headerFields[.authorization] = "Bearer \(token)"
        }

        let (response, responseBody) = try await next(request, body, baseURL)

        guard response.status != .unauthorized else {
            try? tokens.clear()
            onUnauthorized()
            throw MyMindError.unauthorized
        }

        return (response, responseBody)
    }
}
