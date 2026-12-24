//
//  HTASave.swift
//  Employ210
//
//  Save-flow logic for generated HTAs, kept free of UI so it can be unit tested:
//    - IdentityGate: only the user id (Cognito sub) must be non-empty; email is optional.
//    - ProgramSaveSession: save_program with one attribute refresh, one retry,
//      and a duplicate check (a timeout does not prove the server failed).
//    - SaveAlert: exact alert wording.
//  Never logs tokens, emails or payload text.
//

import Foundation

// MARK: - Identity gate

@MainActor
enum IdentityGate {
    /// True when the user id is non-empty. A missing email does not block a save.
    /// If the id is empty, the user attributes are refreshed once and checked again.
    static func ensure(read: () -> (id: String, email: String),
                       refresh: () async -> Void) async -> Bool {
        if isComplete(read()) { return true }
        await refresh()
        return isComplete(read())
    }

    private static func isComplete(_ v: (id: String, email: String)) -> Bool {
        !v.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// How a duration goes over the wire. The server stores it in DynamoDB, which
/// rejects floats, so it is sent as a whole number of seconds.
enum DurationWire {
    /// Rounded whole seconds, or nil for nil / non-finite input.
    static func seconds(_ d: Double?) -> Int? {
        guard let d, d.isFinite, abs(d) < 1e12 else { return nil }
        return Int(d.rounded())
    }
    /// For update bodies that always carry the key: a whole number, or JSON null.
    static func jsonValue(_ d: Double?) -> Any { seconds(d).map { $0 as Any } ?? NSNull() }
}

/// Debug-only description of a failed save_program. Holds the HTTP status and the
/// server's "error" text only: never the request, an email or a user id.
enum SaveDebugLog {
    static func line(status: Int?, body: Data?) -> String {
        guard let status else { return "save_program failed: no response (network error or timeout)" }
        let text = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["error"] as? String
        return "save_program failed: HTTP \(status), error: \(String((text ?? "none").prefix(200)))"
    }
}

/// The author written into the cloud HTA file.
enum CloudHTAAuthor {
    /// The email when present; otherwise a labelled placeholder that can never equal
    /// an email address (so My HTAs, which matches on email, will not list the file).
    static func value(email: String, userId: String) -> String {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return e.isEmpty ? "unknown-author-\(userId)" : email
    }
    static func hasEmail(_ email: String) -> Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Program save

struct ProgramContent: Equatable {
    var taskDescription: String
    var highLevelSteps: [String]
    var lowLevelSteps: [String]
    var observations: [String]
    var durationSec: Double?
}

struct ProgramSaveRequest {
    var traineeId: String
    var performedBy: String
    var performedByName: String
    var content: ProgramContent
}

struct ExistingProgram: Equatable {
    var id: String
    var performedBy: String
    var content: ProgramContent
    var createdAt: Double          // epoch seconds (server clock)
}

enum ProgramSaveFailure: Error { case failed }

protocol ProgramSaving {
    /// Returns the new program id on success.
    func save(_ request: ProgramSaveRequest) async -> Result<String, ProgramSaveFailure>
    func existingPrograms(traineeId: String) async -> Result<[ExistingProgram], ProgramSaveFailure>
}

enum ProgramSaveOutcome: Equatable {
    case saved(programId: String)
    case failed
}

/// One logical "add this HTA to the trainee's programs" action.
///
/// The Lambda has no idempotency support (server picks the program id, extra
/// body fields are dropped), and a client timeout does not prove the server
/// failed. So before any second attempt we read the trainee's programs and look
/// for the one we may already have saved: same author, same content, created
/// after our first attempt started (small clock-skew allowance).
@MainActor
final class ProgramSaveSession {
    static let clockSkewSeconds: Double = 120

    private let traineeId: String
    private let content: ProgramContent
    private let client: ProgramSaving
    private let identity: () -> (id: String, email: String)
    private let refresh: () async -> Void
    private let now: () -> Date
    private var firstAttempt: Date?

    init(traineeId: String, content: ProgramContent, client: ProgramSaving,
         identity: @escaping () -> (id: String, email: String),
         refresh: @escaping () async -> Void,
         now: @escaping () -> Date = { Date() }) {
        self.traineeId = traineeId
        self.content = content
        self.client = client
        self.identity = identity
        self.refresh = refresh
        self.now = now
    }

    /// First call: attempt, refresh attributes once, retry once.
    /// Later calls (the Retry button): check for an earlier save first.
    func run() async -> ProgramSaveOutcome {
        if firstAttempt != nil, let found = await findExisting() { return .saved(programId: found) }
        if firstAttempt == nil { firstAttempt = now() }

        if case .success(let id) = await attempt() { return .saved(programId: id) }

        await refresh()
        if let found = await findExisting() { return .saved(programId: found) }

        if case .success(let id) = await attempt() { return .saved(programId: id) }

        if let found = await findExisting() { return .saved(programId: found) }
        return .failed
    }

    private func attempt() async -> Result<String, ProgramSaveFailure> {
        let who = identity()
        return await client.save(ProgramSaveRequest(traineeId: traineeId, performedBy: who.id,
                                                    performedByName: who.email, content: content))
    }

    /// If the check itself fails we cannot rule out an earlier save. We still
    /// go on to save (a duplicate can be deleted; a blocked save loses work).
    private func findExisting() async -> String? {
        guard case .success(let list) = await client.existingPrograms(traineeId: traineeId) else { return nil }
        let me = identity().id
        let since = (firstAttempt ?? now()).timeIntervalSince1970 - Self.clockSkewSeconds
        return list.first { $0.performedBy == me && $0.content.sameSteps(as: content) && $0.createdAt >= since }?.id
    }
}

extension ProgramContent {
    /// Match on what the user wrote, not on duration (a float round trip).
    func sameSteps(as other: ProgramContent) -> Bool {
        taskDescription == other.taskDescription &&
        highLevelSteps == other.highLevelSteps &&
        lowLevelSteps == other.lowLevelSteps &&
        observations == other.observations
    }
}

// MARK: - Real network client (same call as before, 15 s timeout)

struct LambdaProgramSaver: ProgramSaving {
    var url: String = AWSConfig.lambdaURL
    var timeout: TimeInterval = 15

    /// The save_program request body.
    static func body(for r: ProgramSaveRequest) -> [String: Any] {
        var body: [String: Any] = [
            "phase": "save_program",
            "trainee_id": r.traineeId,
            "performed_by": r.performedBy,
            "performed_by_name": r.performedByName,
            "taskDescription": r.content.taskDescription,
            "highLevelSteps": r.content.highLevelSteps,
            "lowLevelSteps": r.content.lowLevelSteps,
            "observations": r.content.observations,
        ]
        if let secs = DurationWire.seconds(r.content.durationSec) { body["durationSec"] = secs }   // omitted when nil
        return body
    }

    func save(_ r: ProgramSaveRequest) async -> Result<String, ProgramSaveFailure> {
        let body = Self.body(for: r)
        let result = await post(body)
        guard let data = result.data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let program = json["program"] as? [String: Any],
              let pid = program["program_id"] as? String else {
            #if DEBUG
            print("🔴 " + SaveDebugLog.line(status: result.status, body: result.data))
            #endif
            return .failure(.failed)
        }
        return .success(pid)
    }

    func existingPrograms(traineeId: String) async -> Result<[ExistingProgram], ProgramSaveFailure> {
        guard let data = await post(["phase": "get_programs", "trainee_id": traineeId]).data,
              let list = ProgramListParser.parse(data) else { return .failure(.failed) }
        return .success(list)
    }

    private func post(_ body: [String: Any]) async -> (data: Data?, status: Int?) {
        guard let endpoint = URL(string: url),
              let payload = try? JSONSerialization.data(withJSONObject: body) else { return (nil, nil) }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = timeout
        req.httpBody = payload
        guard let (data, response) = try? await URLSession.shared.data(for: req) else { return (nil, nil) }
        return (data, (response as? HTTPURLResponse)?.statusCode)
    }
}

enum ProgramListParser {
    /// Parses a get_programs response ({"programs": [...]}). Nil if malformed.
    static func parse(_ data: Data) -> [ExistingProgram]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["programs"] as? [[String: Any]] else { return nil }
        return items.compactMap { i in
            guard let id = i["program_id"] as? String else { return nil }
            return ExistingProgram(
                id: id,
                performedBy: i["performed_by"] as? String ?? "",
                content: ProgramContent(
                    taskDescription: i["taskDescription"] as? String ?? "",
                    highLevelSteps: i["highLevelSteps"] as? [String] ?? [],
                    lowLevelSteps: i["lowLevelSteps"] as? [String] ?? [],
                    observations: i["observations"] as? [String] ?? [],
                    durationSec: (i["durationSec"] as? NSNumber)?.doubleValue),
                createdAt: (i["createdAt"] as? NSNumber)?.doubleValue ?? 0)
        }
    }
}

// MARK: - Alert wording

enum SaveAlert: Equatable, Identifiable {
    case identity                    // user id still empty after a refresh
    case programNotCreated           // save_program failed at generation (alert C)
    case savedNotAdded               // file saved, program save failed (alert B)
    case savedAdded                  // trainee flow success (alert D)
    case partlySaved                 // program saved, file upload failed (alert G)
    case savedStandalone             // New Program path, file only (alert E)
    case savedNoEmail                // file saved, but the account has no email (note replaces the success text)

    /// The success alert to show once the file is saved: the plain one, or the
    /// no-email note when the account has no email.
    static func afterFileSaved(_ base: SaveAlert, email: String) -> SaveAlert {
        CloudHTAAuthor.hasEmail(email) ? base : .savedNoEmail
    }

    var id: String { String(describing: self) }

    static func who(_ name: String?) -> String {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? "this trainee" : n
    }

    var title: String {
        switch self {
        case .identity:          return "Can't Save"
        case .programNotCreated: return "Program Not Created"
        case .savedNotAdded:     return "Saved, but Not Added"
        case .savedAdded:        return "Saved"
        case .partlySaved:       return "Partly Saved"
        case .savedStandalone:   return "Saved"
        case .savedNoEmail:      return "Saved"
        }
    }

    func message(trainee: String?) -> String {
        let t = Self.who(trainee)
        let poss = t == "this trainee" ? "this trainee's" : "\(t)'s"
        switch self {
        case .identity:
            return "We couldn't confirm your account. Please sign out and sign in again."
        case .programNotCreated:
            return "We couldn't add this HTA to \(poss) programs. Tap Retry."
        case .savedNotAdded:
            return "Your HTA was saved, but it could not be added to \(poss) programs. Tap Retry."
        case .savedAdded:
            return "Your HTA was saved and added to \(poss) programs."
        case .partlySaved:
            return "Your HTA was added to \(poss) programs, but the backup file could not be saved."
        case .savedStandalone:
            return "Your HTA was saved to cloud storage. It was not added to any trainee's program."
        case .savedNoEmail:
            return "Saved. Add an email to your account to see this in My HTAs."
        }
    }

    var hasRetry: Bool { self == .programNotCreated || self == .savedNotAdded }
    var dismissesScreen: Bool { self == .savedAdded || self == .savedStandalone || self == .partlySaved || self == .savedNoEmail }
}
