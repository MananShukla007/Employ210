//
//  SessionEvalAPI.swift
//  Employ210
//
//  Network layer for save_session_eval / get_session_evals.
//  The queue talks to the SessionEvalAPI protocol so tests can mock it.
//  Never logs tokens or payload text.
//

import Foundation
import Amplify
import AWSPluginsCore

enum SessionEvalResult: Equatable {
    case saved
    case exists
    case unauthorized               // 401
    case permanentFailure(Int)      // 400, 403, 404 and other non-retryable 4xx
    case retryable(String)          // network error, 5xx, 408, 429, unexpected body
    case noToken                    // signed out or token could not be read
}

protocol SessionEvalAPI {
    func post(_ payload: SessionEvalPayload, forceRefresh: Bool) async -> SessionEvalResult
}

/// Single place that knows how to get the current user id. Used at enqueue
/// time and at processing time so both sides see the same value.
enum SessionEvalIdentity {
    static func currentUserId() async -> String? {
        try? await Amplify.Auth.getCurrentUser().userId
    }
}

struct SessionEvalClient: SessionEvalAPI {
    var url: String = AWSConfig.lambdaURL
    var timeout: TimeInterval = 20

    /// Cognito ID token (not the access token). forceRefresh skips the cache.
    static func idToken(forceRefresh: Bool) async -> String? {
        do {
            let options: AuthFetchSessionRequest.Options = forceRefresh ? .forceRefresh() : .init()
            let session = try await Amplify.Auth.fetchAuthSession(options: options)
            guard session.isSignedIn,
                  let provider = session as? AuthCognitoTokensProvider else { return nil }
            return try provider.getCognitoTokens().get().idToken
        } catch {
            return nil
        }
    }

    func post(_ payload: SessionEvalPayload, forceRefresh: Bool) async -> SessionEvalResult {
        guard let token = await Self.idToken(forceRefresh: forceRefresh) else { return .noToken }
        guard let endpoint = URL(string: url),
              let body = try? JSONEncoder().encode(payload) else {
            return .permanentFailure(0)
        }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .retryable("no http response") }
            return Self.classify(status: http.statusCode, body: data)
        } catch {
            return .retryable("network: \((error as NSError).code)")
        }
    }

    static func classify(status: Int, body: Data) -> SessionEvalResult {
        switch status {
        case 200:
            let s = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["status"] as? String
            switch s {
            case "saved":  return .saved
            case "exists": return .exists
            default:       return .retryable("unexpected 200 body")
            }
        case 401:           return .unauthorized
        case 408, 429:      return .retryable("HTTP \(status)")
        case 400..<500:     return .permanentFailure(status)
        default:            return .retryable("HTTP \(status)")
        }
    }
}

#if DEBUG
extension SessionEvalClient {
    /// DEBUG only: calls get_session_evals and returns HTTP status and session
    /// count. Never returns or prints the token or session contents.
    func debugGetSessionEvals(traineeId: String) async -> (status: Int, count: Int)? {
        guard let token = await Self.idToken(forceRefresh: false),
              let endpoint = URL(string: url) else { return nil }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "phase": "get_session_evals", "trainee_id": traineeId
        ])
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse else { return nil }
        let sessions = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["sessions"] as? [Any]
        return (http.statusCode, sessions?.count ?? 0)
    }
}
#endif
