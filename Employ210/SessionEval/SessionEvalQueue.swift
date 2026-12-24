//
//  SessionEvalQueue.swift
//  Employ210
//
//  Persistent, serial, idempotent upload queue for session evaluations.
//  - Stored as JSON in Application Support (not UserDefaults).
//  - Entries are owned by a Cognito user id; only the current user's entries
//    are processed. An entry with no owner is claimed by the first user who
//    processes the queue.
//  - Uploaded and failedPermanent evaluation ids are remembered in
//    `knownIds` so reloads never re-upload them.
//  Never logs tokens or payload text.
//

import Foundation
import UIKit
import Amplify

struct SessionEvalQueueEntry: Codable, Equatable {
    enum State: String, Codable { case pending, failedPermanent }

    var id: String                  // evaluation_id
    var payload: SessionEvalPayload
    var attempts: Int
    var state: State
    var lastError: String?
    var nextAttemptAt: Date
    var createdAt: Date
    var ownerUserId: String?
}

struct SessionEvalQueueFile: Codable, Equatable {
    var entries: [SessionEvalQueueEntry] = []
    var knownIds: [String] = []     // uploaded or failedPermanent
}

actor SessionEvalQueue {

    static let shared = SessionEvalQueue()

    static let baseDelay: TimeInterval = 30
    static let maxDelay: TimeInterval = 3600
    static let maxAge: TimeInterval = 30 * 24 * 3600

    private let fileURL: URL
    private let api: SessionEvalAPI
    private let userId: @Sendable () async -> String?
    private let now: @Sendable () -> Date

    private var file: SessionEvalQueueFile
    private var known: Set<String>
    private var currentRun: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var started = false
    private var hubToken: UnsubscribeToken?

    init(fileURL: URL = SessionEvalQueue.defaultFileURL(),
         api: SessionEvalAPI = SessionEvalClient(),
         userId: @escaping @Sendable () async -> String? = { await SessionEvalIdentity.currentUserId() },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.fileURL = fileURL
        self.api = api
        self.userId = userId
        self.now = now
        let loaded = Self.load(fileURL)
        self.file = loaded
        self.known = Set(loaded.knownIds)
    }

    static func defaultFileURL() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("SessionEvalQueue.json")
    }

    // MARK: - Public API

    /// Fire-and-forget. Builds the payload synchronously, then enqueues in a
    /// Task. Never throws, never blocks the caller, never touches the local save.
    nonisolated func enqueueLive(_ evaluation: EvaluationResult, program: SavedHTAProgram) {
        let payload = SessionEvalMapper.payload(evaluation: evaluation,
                                                program: SessionEvalProgramRef(program),
                                                source: "live")
        Task { await self.enqueue(payload) }
    }

    func isKnown(_ evaluationId: String) -> Bool {
        known.contains(evaluationId) || file.entries.contains { $0.id == evaluationId }
    }

    /// Adds the payload unless its evaluation id is already uploaded,
    /// failed, or queued. Then triggers processing.
    @discardableResult
    func enqueue(_ payload: SessionEvalPayload) async -> Bool {
        let added = await add(payload)
        if added { await process() }
        return added
    }

    /// Adds several payloads, then processes once.
    @discardableResult
    func enqueue(_ payloads: [SessionEvalPayload]) async -> Int {
        var n = 0
        for p in payloads where await add(p) { n += 1 }
        if n > 0 { await process() }
        return n
    }

    var pendingCount: Int { file.entries.filter { $0.state == .pending }.count }
    var entries: [SessionEvalQueueEntry] { file.entries }
    var knownIds: Set<String> { known }

    // MARK: - Triggers

    /// Call once at launch (after Amplify is configured).
    nonisolated func start() {
        Task { await self.startObserving() }
    }

    private func startObserving() {
        guard !started else { return }
        started = true
        let nc = NotificationCenter.default
        for name in [UIApplication.willEnterForegroundNotification,
                     UIApplication.didBecomeActiveNotification] {
            nc.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                Task { await self.triggerDebounced() }
            }
        }
        hubToken = Amplify.Hub.listen(to: .auth) { [weak self] payload in
            guard payload.eventName == HubPayload.EventName.Auth.signedIn, let self else { return }
            Task { await self.triggerDebounced() }
        }
        triggerDebounced()   // covers a cold launch before the first notification
    }

    /// Several triggers within one second collapse into a single run.
    func triggerDebounced(delay: TimeInterval = 1.0) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.process()
        }
    }

    // MARK: - Processing

    /// Serial: handles due entries for the current user one at a time.
    /// If a run is already in flight, waits for it to finish (so callers such as
    /// the Progress screen can wait for an upload), then starts a fresh run only
    /// if more entries became due meanwhile.
    func process() async {
        if let run = currentRun { await run.value }
        guard currentRun == nil, hasDueEntries() else { return }
        let run = Task { await self.runOnce(); self.currentRun = nil }
        currentRun = run
        await run.value
    }

    private func hasDueEntries() -> Bool {
        let t = now()
        return file.entries.contains { $0.state == .pending && $0.nextAttemptAt <= t }
    }

    private func runOnce() async {
        guard let uid = await userId() else { return }   // signed out: wait

        while let index = nextDueIndex(for: uid) {
            if file.entries[index].ownerUserId == nil { file.entries[index].ownerUserId = uid }
            let entry = file.entries[index]

            if now().timeIntervalSince(entry.createdAt) > Self.maxAge {
                markPermanent(at: index, reason: "expired")
                continue
            }

            var result = await api.post(entry.payload, forceRefresh: false)
            if result == .unauthorized {
                result = await api.post(entry.payload, forceRefresh: true)   // one fresh-token retry
            }
            guard let i = file.entries.firstIndex(where: { $0.id == entry.id }) else { continue }

            switch result {
            case .saved, .exists:
                file.entries.remove(at: i)
                known.insert(entry.id)
            case .permanentFailure(let code):
                markPermanent(at: i, reason: "HTTP \(code)")
                continue
            case .unauthorized:
                backoff(at: i, error: "HTTP 401")
            case .retryable(let msg):
                backoff(at: i, error: msg)
            case .noToken:
                persist()
                return                                  // not signed in properly; wait
            }
            persist()
        }
    }

    // MARK: - Internals

    private func add(_ payload: SessionEvalPayload) async -> Bool {
        let id = payload.evaluation_id
        guard !isKnown(id) else { return false }
        let owner = await userId()                      // nil is claimed later
        guard !isKnown(id) else { return false }        // re-check after the await
        file.entries.append(SessionEvalQueueEntry(
            id: id, payload: payload, attempts: 0, state: .pending, lastError: nil,
            nextAttemptAt: now(), createdAt: now(), ownerUserId: owner))
        persist()
        return true
    }

    private func nextDueIndex(for uid: String) -> Int? {
        let t = now()
        return file.entries.firstIndex {
            $0.state == .pending && $0.nextAttemptAt <= t && ($0.ownerUserId == nil || $0.ownerUserId == uid)
        }
    }

    private func markPermanent(at i: Int, reason: String) {
        file.entries[i].state = .failedPermanent
        file.entries[i].lastError = reason
        known.insert(file.entries[i].id)
        persist()
    }

    private func backoff(at i: Int, error: String) {
        file.entries[i].attempts += 1
        file.entries[i].lastError = error
        let delay = min(Self.baseDelay * pow(2, Double(file.entries[i].attempts - 1)), Self.maxDelay)
        file.entries[i].nextAttemptAt = now().addingTimeInterval(delay)
    }

    static func delay(forAttempt attempts: Int) -> TimeInterval {
        min(baseDelay * pow(2, Double(max(attempts, 1) - 1)), maxDelay)
    }

    private func persist() {
        file.knownIds = known.sorted()
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private static func load(_ url: URL) -> SessionEvalQueueFile {
        guard let data = try? Data(contentsOf: url),
              let f = try? JSONDecoder().decode(SessionEvalQueueFile.self, from: data) else {
            return SessionEvalQueueFile()
        }
        return f
    }
}
