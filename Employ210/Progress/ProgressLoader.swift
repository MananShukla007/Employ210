//
//  ProgressLoader.swift
//  Employ210
//
//  Pure helpers and the data fetch for the Progress screen.
//  Never logs tokens, URLs or server text.
//

import Foundation

/// Every signed-in user sees the Progress entry, with or without a role. Whose data
/// opens is decided by the server (trainee owner, shared_with, super_admin), never here.
enum ProgressAccess {
    static func canView(role: AuthenticationManager.UserRole?) -> Bool { true }
}

enum ProgressMessages {
    static let genericError = "Could not load progress. Check your connection and try again."
    static let emptyTitle = "No sessions yet"
    static let emptyDetail = "Record and analyze a session, and your progress graphs will appear here."
}

/// A JavaScript call: the script body is constant, and all data travels in
/// `arguments` (used with callAsyncJavaScript). No string concatenation.
struct ProgressJSCall {
    let script: String
    let arguments: [String: Any]

    static let loading = ProgressJSCall(script: "window.setProgressLoading();", arguments: [:])

    static func render(payload: String) -> ProgressJSCall {
        ProgressJSCall(script: "window.renderProgress(payload);", arguments: ["payload": payload])
    }

    /// True for the call that shows the page's error state.
    var isError: Bool { script == ProgressJSCall.error().script }

    /// True for a render whose payload holds zero sessions (the empty state, not an error).
    var hasNoSessions: Bool {
        guard script == ProgressJSCall.render(payload: "").script,
              let text = arguments["payload"] as? String,
              let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let sessions = obj["sessions"] as? [Any] else { return false }
        return sessions.isEmpty
    }

    static func error(_ message: String = ProgressMessages.genericError) -> ProgressJSCall {
        ProgressJSCall(script: "window.renderProgressError(message);", arguments: ["message": message])
    }
}

/// The page's "ready" message: {type:"ready"} or {type:"ready", webgl:false}.
enum ProgressReadyMessage {
    /// Returns nil if the body is not a ready message, else whether WebGL works
    /// (true unless the page says webgl:false).
    static func parse(_ body: Any) -> Bool? {
        guard let dict = body as? [String: Any], dict["type"] as? String == "ready" else { return nil }
        return (dict["webgl"] as? Bool) ?? true
    }
}

enum ProgressPayload {
    /// Builds {trainee_name, sessions} from a get_session_evals response.
    /// `truncated` and any other keys are intentionally dropped.
    /// Returns nil if the response has no "sessions" array.
    static func make(traineeName: String, responseData: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let sessions = obj["sessions"] as? [Any] else { return nil }
        let out: [String: Any] = ["trainee_name": traineeName, "sessions": sessions]
        guard let data = try? JSONSerialization.data(withJSONObject: out) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func isTruncated(responseData: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: responseData) as? [String: Any])?["truncated"] as? Bool) ?? false
    }
}

enum ProgressFetchError: Error { case failed }

protocol ProgressDataSource {
    /// Raw get_session_evals response body on HTTP 200, otherwise failure.
    func fetchSessions(traineeId: String) async -> Result<Data, ProgressFetchError>
}

struct ProgressClient: ProgressDataSource {
    var url: String = AWSConfig.lambdaURL
    var timeout: TimeInterval = 20

    func fetchSessions(traineeId: String) async -> Result<Data, ProgressFetchError> {
        guard let endpoint = URL(string: url),
              let body = try? JSONSerialization.data(withJSONObject: [
                  "phase": "get_session_evals", "trainee_id": traineeId]) else { return .failure(.failed) }

        for forceRefresh in [false, true] {              // one fresh-token retry on 401
            guard let token = await SessionEvalClient.idToken(forceRefresh: forceRefresh) else {
                return .failure(.failed)
            }
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.timeoutInterval = timeout
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.httpBody = body
            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  let http = response as? HTTPURLResponse else { return .failure(.failed) }
            if http.statusCode == 401 && !forceRefresh { continue }
            return http.statusCode == 200 ? .success(data) : .failure(.failed)
        }
        return .failure(.failed)
    }
}

enum ProgressFlow {
    /// Maps a fetch to the call to deliver. Any failure becomes the fixed
    /// generic message, never server text.
    static func call(traineeName: String, source: ProgressDataSource, traineeId: String) async -> ProgressJSCall {
        switch await source.fetchSessions(traineeId: traineeId) {
        case .success(let data):
            if let payload = ProgressPayload.make(traineeName: traineeName, responseData: data) {
                return .render(payload: payload)
            }
            return .error()
        case .failure:
            return .error()
        }
    }

    /// Runs `op`, but returns after `seconds` even if it is still running.
    /// `op` is not cancelled (an upload in flight keeps going).
    static func waitAtMost(_ seconds: TimeInterval, for op: @escaping @Sendable () async -> Void) async {
        let gate = ResumeOnce()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            Task { await op(); gate.resume(cont) }
            Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); gate.resume(cont) }
        }
    }
}

/// Resumes a continuation at most once, from whichever task finishes first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func resume(_ cont: CheckedContinuation<Void, Never>) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true
        cont.resume()
    }
}
