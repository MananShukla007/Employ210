//
//  SessionEvalTests.swift
//  Employ210Tests
//

import Testing
import Foundation
@testable import Employ210

// MARK: - Helpers

final class MockAPI: SessionEvalAPI, @unchecked Sendable {
    var results: [SessionEvalResult] = []          // consumed in order, last one repeats
    private(set) var calls: [(id: String, forceRefresh: Bool)] = []
    var perId: [String: SessionEvalResult] = [:]   // overrides by evaluation id

    func post(_ payload: SessionEvalPayload, forceRefresh: Bool) async -> SessionEvalResult {
        calls.append((payload.evaluation_id, forceRefresh))
        if let r = perId[payload.evaluation_id] { return r }
        if results.count > 1 { return results.removeFirst() }
        return results.first ?? .saved
    }
}

final class TestClock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ s: TimeInterval) { date = date.addingTimeInterval(s) }
}

final class UserBox: @unchecked Sendable { var id: String? = "user-A" }

func tempFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("sevq-\(UUID().uuidString).json")
}

func makeEval(id: String = UUID().uuidString, results: [String: Int] = [:]) -> EvaluationResult {
    EvaluationResult(id: id, programId: "prog-1", taskDescription: "t",
                     evaluatedAt: Date(timeIntervalSince1970: 1_799_999_999.7),
                     elapsedTimeSeconds: 185, passCount: 0, needsPromptingCount: 0,
                     notCompletedCount: 0, pendingCount: 0, stepResults: results)
}

let prog = SessionEvalProgramRef(id: "prog-1", traineeId: "trainee-1", taskDescription: "Make tea",
                                 highLevelSteps: ["Boil", "Pour"], lowLevelSteps: ["Fill kettle"])

func makeQueue(file: URL = tempFile(), api: MockAPI, clock: TestClock = TestClock(),
               user: UserBox = UserBox()) -> SessionEvalQueue {
    SessionEvalQueue(fileURL: file, api: api, userId: { user.id }, now: { clock.date })
}

func payload(_ id: String = UUID().uuidString.lowercased()) -> SessionEvalPayload {
    SessionEvalMapper.payload(evaluation: makeEval(id: id), program: prog, source: "live")
}

// MARK: - Mapping

struct SessionEvalMappingTests {

    @Test func mapsFields() {
        let e = makeEval(id: "ABC-DEF", results: ["high_0": 1, "high_1": 2, "low_0": 3])
        let p = SessionEvalMapper.payload(evaluation: e, program: prog, source: "live")
        #expect(p.phase == "save_session_eval")
        #expect(p.evaluation_id == "abc-def")
        #expect(p.trainee_id == "trainee-1")
        #expect(p.program_id == "prog-1")
        #expect(p.evaluated_at == 1_799_999_999)       // integer seconds
        #expect(p.elapsed_sec == 185)
        #expect(p.source == "live")
        #expect(p.steps == [
            SessionEvalStep(level: "high", idx: 0, text: "Boil", result: 1),
            SessionEvalStep(level: "high", idx: 1, text: "Pour", result: 2),
            SessionEvalStep(level: "low", idx: 0, text: "Fill kettle", result: 3),
        ])
    }

    @Test func missingResultDefaultsToPendingAndClamps() {
        let e = makeEval(results: ["high_1": 9, "low_0": -4])
        let p = SessionEvalMapper.payload(evaluation: e, program: prog, source: "live")
        #expect(p.steps.map(\.result) == [0, 3, 0])
    }

    @Test func truncatesTextAndDescription() {
        let long = SessionEvalProgramRef(id: "p", traineeId: "t",
                                         taskDescription: String(repeating: "d", count: 500),
                                         highLevelSteps: [String(repeating: "x", count: 900)],
                                         lowLevelSteps: [])
        let p = SessionEvalMapper.payload(evaluation: makeEval(), program: long, source: "live")
        #expect(p.task_description.count == 300)
        #expect(p.steps[0].text.count == 600)
    }

    @Test func blankStepsGetPlaceholderAndKeepIndex() {
        let ref = SessionEvalProgramRef(id: "p", traineeId: "t", taskDescription: "d",
                                        highLevelSteps: ["  a  ", "   ", ""], lowLevelSteps: [])
        let p = SessionEvalMapper.payload(evaluation: makeEval(), program: ref, source: "live")
        #expect(p.steps.map(\.text) == ["a", "(blank step)", "(blank step)"])
        #expect(p.steps.map(\.idx) == [0, 1, 2])
    }

    @Test func capsAt200StepsHighFirst() {
        let ref = SessionEvalProgramRef(id: "p", traineeId: "t", taskDescription: "d",
                                        highLevelSteps: (0..<150).map { "h\($0)" },
                                        lowLevelSteps: (0..<150).map { "l\($0)" })
        let p = SessionEvalMapper.payload(evaluation: makeEval(), program: ref, source: "live")
        #expect(p.steps.count == 200)
        #expect(p.steps.filter { $0.level == "high" }.count == 150)
        #expect(p.steps.filter { $0.level == "low" }.count == 50)
    }

    @Test func alignment() {
        #expect(SessionEvalMapper.isAligned(makeEval(results: ["high_1": 1, "low_0": 2]), program: prog))
        #expect(!SessionEvalMapper.isAligned(makeEval(results: ["high_2": 1]), program: prog))
        #expect(!SessionEvalMapper.isAligned(makeEval(results: ["low_1": 1]), program: prog))
        #expect(!SessionEvalMapper.isAligned(makeEval(results: ["weird": 1]), program: prog))
    }
}

// MARK: - Queue

struct SessionEvalQueueTests {

    @Test func savedAndExistsAreSuccess() async {
        for r in [SessionEvalResult.saved, .exists] {
            let api = MockAPI(); api.results = [r]
            let q = makeQueue(api: api)
            let p = payload()
            await q.enqueue(p)
            #expect(await q.entries.isEmpty)
            #expect(await q.knownIds.contains(p.evaluation_id))
        }
    }

    @Test func retryableBacksOffExponentiallyWithCap() async {
        let api = MockAPI(); api.results = [.retryable("HTTP 500")]
        let clock = TestClock()
        let q = makeQueue(api: api, clock: clock)
        await q.enqueue(payload())
        var e = await q.entries[0]
        #expect(e.attempts == 1 && e.state == .pending)
        #expect(e.nextAttemptAt == clock.date.addingTimeInterval(30))

        await q.process()                                  // not due yet: no new call
        #expect(api.calls.count == 1)

        clock.advance(30); await q.process()
        e = await q.entries[0]
        #expect(e.attempts == 2)
        #expect(e.nextAttemptAt == clock.date.addingTimeInterval(60))

        #expect(SessionEvalQueue.delay(forAttempt: 20) == 3600)   // cap
    }

    @Test func permanentFailureDoesNotBlockOthers() async {
        let api = MockAPI()
        let bad = payload("bad"), good = payload("good")
        api.perId["bad"] = .permanentFailure(404)
        api.perId["good"] = .saved
        let clock = TestClock()
        let q = makeQueue(api: api, clock: clock)
        await q.enqueue([bad, good])
        let entries = await q.entries
        #expect(entries.count == 1)
        #expect(entries[0].id == "bad" && entries[0].state == .failedPermanent)
        #expect(entries[0].lastError == "HTTP 404")
        #expect(await q.knownIds == ["bad", "good"])

        let before = api.calls.count
        clock.advance(10_000); await q.process()           // never retried
        #expect(api.calls.count == before)
    }

    @Test func unauthorizedRetriesOnceWithFreshToken() async {
        let api = MockAPI(); api.results = [.unauthorized, .saved]
        let q = makeQueue(api: api)
        await q.enqueue(payload())
        #expect(api.calls.map(\.forceRefresh) == [false, true])
        #expect(await q.entries.isEmpty)
    }

    @Test func unauthorizedTwiceBacksOffAndStaysPending() async {
        let api = MockAPI(); api.results = [.unauthorized]
        let q = makeQueue(api: api)
        await q.enqueue(payload())
        #expect(api.calls.count == 2)                      // exactly one extra try
        let e = await q.entries[0]
        #expect(e.state == .pending && e.attempts == 1 && e.lastError == "HTTP 401")
    }

    @Test func noTokenWaitsWithoutCountingAttempt() async {
        let api = MockAPI(); api.results = [.noToken]
        let q = makeQueue(api: api)
        await q.enqueue(payload())
        let e = await q.entries[0]
        #expect(e.attempts == 0 && e.state == .pending)
    }

    @Test func expiredEntryBecomesFailedPermanent() async {
        let api = MockAPI(); api.results = [.retryable("x")]
        let clock = TestClock()
        let q = makeQueue(api: api, clock: clock)
        await q.enqueue(payload())
        clock.advance(31 * 24 * 3600); await q.process()
        let e = await q.entries[0]
        #expect(e.state == .failedPermanent && e.lastError == "expired")
    }

    @Test func persistsAcrossRestart() async {
        let file = tempFile()
        let api = MockAPI(); api.results = [.retryable("HTTP 503")]
        let clock = TestClock()
        let q1 = makeQueue(file: file, api: api, clock: clock)
        let p = payload("persist-me")
        await q1.enqueue(p)

        let api2 = MockAPI(); api2.results = [.saved]
        let q2 = makeQueue(file: file, api: api2, clock: clock)   // "restart"
        #expect(await q2.entries.count == 1)
        #expect(await q2.entries[0].payload == p)
        #expect(await q2.entries[0].attempts == 1)

        clock.advance(30); await q2.process()
        #expect(await q2.entries.isEmpty)

        let q3 = makeQueue(file: file, api: api2, clock: clock)
        #expect(await q3.knownIds.contains("persist-me"))          // survives restart too
    }

    @Test func knownIdsAreNeverReuploaded() async {
        let api = MockAPI(); api.results = [.saved]
        let q = makeQueue(api: api)
        let p = payload("done-1")
        #expect(await q.enqueue(p) == true)
        #expect(await q.enqueue(p) == false)
        #expect(api.calls.count == 1)

        let failing = MockAPI(); failing.results = [.permanentFailure(403)]
        let q2 = makeQueue(api: failing)
        await q2.enqueue(payload("fail-1"))
        #expect(await q2.enqueue(payload("fail-1")) == false)      // failedPermanent id also skipped
        #expect(failing.calls.count == 1)
    }

    @Test func onlyCurrentUsersEntriesAreProcessed() async {
        let api = MockAPI(); api.results = [.retryable("net")]
        let user = UserBox(); user.id = "user-A"
        let clock = TestClock()
        let q = makeQueue(api: api, clock: clock, user: user)
        await q.enqueue(payload("owned-by-A"))              // A tries once, fails, stays queued
        #expect(api.calls.count == 1)

        clock.advance(10_000)                               // entry is now due
        user.id = "user-B"; await q.process()
        #expect(api.calls.count == 1)                       // B must not upload A's entry
        #expect(await q.entries[0].ownerUserId == "user-A")

        api.results = [.saved]
        user.id = "user-A"; await q.process()               // A can
        #expect(await q.entries.isEmpty)
    }

    @Test func unownedEntryIsClaimedByFirstProcessor() async {
        let api = MockAPI(); api.results = [.retryable("net")]
        let user = UserBox(); user.id = nil
        let q = makeQueue(api: api, user: user)
        await q.enqueue(payload("no-owner"))
        #expect(await q.entries[0].ownerUserId == nil)
        #expect(api.calls.isEmpty)               // signed out: nothing sent

        user.id = "user-B"; await q.process()
        #expect(await q.entries[0].ownerUserId == "user-B")
    }
}

// MARK: - Backfill

struct SessionEvalBackfillTests {

    @Test func skipsMisalignedAndCountsThem() {
        let ok = makeEval(id: "OK", results: ["high_0": 1])
        let bad = makeEval(id: "BAD", results: ["high_5": 1])
        let plan = SessionEvalBackfill.plan(programs: [prog], evaluations: { _ in [ok, bad] })
        #expect(plan.skippedMisaligned == 1)
        #expect(plan.payloads.count == 1)
        #expect(plan.payloads[0].evaluation_id == "ok")
        #expect(plan.payloads[0].source == "backfill")
    }

    @Test func skipsKnownIds() {
        let e = makeEval(id: "KNOWN")
        let plan = SessionEvalBackfill.plan(programs: [prog], evaluations: { _ in [e] },
                                            isKnown: { $0 == "known" })
        #expect(plan.payloads.isEmpty)
    }

    @Test func rerunDoesNotReuploadDoneEvaluations() async {
        let api = MockAPI(); api.results = [.saved]
        let q = makeQueue(api: api)
        let e = makeEval(id: "ONCE", results: ["high_0": 1])
        await SessionEvalBackfill.run(refs: [prog], queue: q, evaluations: { _ in [e] })
        await SessionEvalBackfill.run(refs: [prog], queue: q, evaluations: { _ in [e] })
        #expect(api.calls.count == 1)
        #expect(await q.knownIds.contains("once"))
    }
}
