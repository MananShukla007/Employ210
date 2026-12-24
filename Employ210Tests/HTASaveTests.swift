//
//  HTASaveTests.swift
//  Employ210Tests
//
//  Retry, duplicate-check and empty-identity tests with a mocked server.
//

import Testing
import Foundation
@testable import Employ210

/// In-memory stand-in for the Lambda. `plan` says what each save call does.
@MainActor
final class MockServer: ProgramSaving {
    enum Step { case ok, failNothingStored, timeoutButStored }
    var plan: [Step]
    private(set) var saveCalls = 0
    private(set) var listCalls = 0
    var programs: [ExistingProgram] = []
    var listFails = false
    private(set) var lastRequest: ProgramSaveRequest?
    let clock: () -> Double

    init(plan: [Step], clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        self.plan = plan
        self.clock = clock
    }

    func save(_ r: ProgramSaveRequest) async -> Result<String, ProgramSaveFailure> {
        saveCalls += 1
        lastRequest = r
        let step = plan.isEmpty ? .ok : plan.removeFirst()
        let id = "p\(saveCalls)"
        switch step {
        case .ok:
            programs.append(ExistingProgram(id: id, performedBy: r.performedBy, content: r.content, createdAt: clock()))
            return .success(id)
        case .failNothingStored:
            return .failure(.failed)
        case .timeoutButStored:                       // client sees a failure, server did save
            programs.append(ExistingProgram(id: id, performedBy: r.performedBy, content: r.content, createdAt: clock()))
            return .failure(.failed)
        }
    }

    func seed(by author: String, createdAt: Double) {
        programs.append(ExistingProgram(id: "seed", performedBy: author, content: sample, createdAt: createdAt))
    }

    func existingPrograms(traineeId: String) async -> Result<[ExistingProgram], ProgramSaveFailure> {
        listCalls += 1
        return listFails ? .failure(.failed) : .success(programs)
    }
}

let sample = ProgramContent(taskDescription: "Make lemonade", highLevelSteps: ["Prepare"],
                            lowLevelSteps: ["Cut lemons"], observations: [], durationSec: 3.5)

@MainActor
func makeSession(_ server: MockServer, refresh: @escaping () async -> Void = {},
                 id: String = "u1", content: ProgramContent = sample) -> ProgramSaveSession {
    ProgramSaveSession(traineeId: "t1", content: content, client: server,
                       identity: { (id, "a@b.c") }, refresh: refresh)
}

@MainActor
struct ProgramSaveRetryTests {

    @Test func firstAttemptSucceedsWithNoRefreshOrCheck() async {
        let server = MockServer(plan: [.ok])
        var refreshes = 0
        let out = await makeSession(server, refresh: { refreshes += 1 }).run()
        #expect(out == .saved(programId: "p1"))
        #expect(server.saveCalls == 1 && server.listCalls == 0 && refreshes == 0)
    }

    @Test func failureRefreshesOnceThenRetriesOnce() async {
        let server = MockServer(plan: [.failNothingStored, .ok])
        var refreshes = 0
        let out = await makeSession(server, refresh: { refreshes += 1 }).run()
        #expect(out == .saved(programId: "p2"))
        #expect(refreshes == 1)
        #expect(server.saveCalls == 2)
        #expect(server.programs.count == 1)
    }

    @Test func timeoutThenRetryMustNotCreateDuplicate() async {
        // Attempt 1 times out on the client but the server saved it.
        let server = MockServer(plan: [.timeoutButStored])
        var refreshes = 0
        let out = await makeSession(server, refresh: { refreshes += 1 }).run()
        #expect(out == .saved(programId: "p1"))        // found the earlier save
        #expect(server.saveCalls == 1)                  // no second save_program
        #expect(server.programs.count == 1)             // no duplicate
        #expect(refreshes == 1)
    }

    @Test func secondAttemptTimingOutButStoredIsFoundNotReported() async {
        let server = MockServer(plan: [.failNothingStored, .timeoutButStored])
        let out = await makeSession(server).run()
        #expect(out == .saved(programId: "p2"))
        #expect(server.saveCalls == 2)
        #expect(server.programs.count == 1)
    }

    @Test func bothFailThenRetryButtonChecksBeforeSaving() async {
        let server = MockServer(plan: [.failNothingStored, .failNothingStored, .ok])
        let session = makeSession(server)
        #expect(await session.run() == .failed)
        #expect(server.saveCalls == 2)
        let listsBefore = server.listCalls
        #expect(await session.run() == .saved(programId: "p3"))     // Retry button
        #expect(server.listCalls > listsBefore)                      // looked first
        #expect(server.programs.count == 1)
    }

    @Test func retryButtonAfterHiddenSuccessDoesNotDuplicate() async {
        // Both attempts "failed" on the client, but the first one actually saved.
        // Make the existence check unavailable at first, so we cannot see it.
        let server = MockServer(plan: [.timeoutButStored, .failNothingStored, .ok])
        server.listFails = true
        let session = makeSession(server)
        #expect(await session.run() == .failed)       // check unavailable: second attempt also failed
        server.listFails = false
        let out = await session.run()                  // Retry: now the check works
        #expect(out == .saved(programId: "p1"))
        #expect(server.programs.count == 1)
        #expect(server.saveCalls == 2)
    }

    @Test func oldIdenticalProgramFromBeforeThisAttemptIsNotAMatch() async {
        let now = Date().timeIntervalSince1970
        let server = MockServer(plan: [.failNothingStored, .ok], clock: { now })
        server.seed(by: "u1", createdAt: now - 3600)       // same author and content, an hour ago
        let out = await makeSession(server).run()
        #expect(out == .saved(programId: "p2"))            // a real new program, not the old one
        #expect(server.programs.count == 2 && server.saveCalls == 2)
    }

    @Test func differentAuthorIsNotAMatch() async {
        let server = MockServer(plan: [.failNothingStored, .ok])
        server.seed(by: "someone-else", createdAt: Date().timeIntervalSince1970)
        let out = await makeSession(server).run()
        #expect(out == .saved(programId: "p2"))
        #expect(server.programs.count == 2 && server.saveCalls == 2)
    }

    @Test func differentContentIsNotAMatch() async {
        let server = MockServer(plan: [.failNothingStored, .ok])
        server.seed(by: "u1", createdAt: Date().timeIntervalSince1970)      // sample content
        var other = sample; other.lowLevelSteps = ["Squeeze lemons"]
        let out = await makeSession(server, content: other).run()
        #expect(out == .saved(programId: "p2"))
        #expect(server.programs.count == 2)
    }

    @Test func existenceCheckFailureStillAttemptsSecondSave() async {
        let server = MockServer(plan: [.failNothingStored, .ok])
        server.listFails = true
        let out = await makeSession(server).run()
        #expect(out == .saved(programId: "p2"))
    }

    @Test func listParserReadsServerShape() throws {
        let body = try JSONSerialization.data(withJSONObject: ["programs": [[
            "program_id": "x", "performed_by": "u1", "taskDescription": "T",
            "highLevelSteps": ["a"], "lowLevelSteps": ["b"], "observations": [], "createdAt": 1700000000,
        ]]])
        let list = try #require(ProgramListParser.parse(body))
        #expect(list.count == 1 && list[0].id == "x" && list[0].createdAt == 1700000000)
        #expect(ProgramListParser.parse(Data("nope".utf8)) == nil)
    }
}

@MainActor
struct IdentityGateTests {

    @Test func completeIdentityNeedsNoRefresh() async {
        var refreshes = 0
        let ok = await IdentityGate.ensure(read: { ("u1", "a@b.c") }, refresh: { refreshes += 1 })
        #expect(ok && refreshes == 0)
    }

    @Test func userIdWithNoEmailPassesWithoutRefresh() async {
        var refreshes = 0
        let ok = await IdentityGate.ensure(read: { ("u1", "") }, refresh: { refreshes += 1 })
        #expect(ok && refreshes == 0)
    }

    @Test func emptyUserIdIsRefreshedOnceAndPassesIfFilled() async {
        var id = ""
        var refreshes = 0
        let ok = await IdentityGate.ensure(read: { (id, "") }, refresh: { refreshes += 1; id = "u1" })
        #expect(ok && refreshes == 1)
    }

    @Test func userIdStillEmptyAfterOneRetryBlocks() async {
        var refreshes = 0
        let ok = await IdentityGate.ensure(read: { ("", "a@b.c") }, refresh: { refreshes += 1 })
        #expect(!ok && refreshes == 1)                  // refreshed exactly once, then blocked
    }

    @Test func whitespaceOnlyUserIdCountsAsEmpty() async {
        let ok = await IdentityGate.ensure(read: { ("   ", "a@b.c") }, refresh: {})
        #expect(!ok)
    }
}

@MainActor
struct CloudAuthorAndNoteTests {
    @Test func emailIsUsedWhenPresent() {
        #expect(CloudHTAAuthor.value(email: "a@b.c", userId: "u1") == "a@b.c")
    }
    @Test func placeholderWhenEmailEmptyOrBlank() {
        #expect(CloudHTAAuthor.value(email: "", userId: "u1") == "unknown-author-u1")
        #expect(CloudHTAAuthor.value(email: "  ", userId: "u1") == "unknown-author-u1")
        #expect(!CloudHTAAuthor.value(email: "", userId: "u1").contains("@"))   // never matches an email
    }
    @Test func noteAppearsOnlyWhenThereIsNoEmail() {
        #expect(SaveAlert.afterFileSaved(.savedAdded, email: "") == .savedNoEmail)
        #expect(SaveAlert.afterFileSaved(.savedStandalone, email: " ") == .savedNoEmail)
        #expect(SaveAlert.afterFileSaved(.savedAdded, email: "a@b.c") == .savedAdded)
        #expect(SaveAlert.afterFileSaved(.savedStandalone, email: "a@b.c") == .savedStandalone)
    }
    @Test func noteWording() {
        #expect(SaveAlert.savedNoEmail.message(trainee: "Jo") == "Saved. Add an email to your account to see this in My HTAs.")
        #expect(SaveAlert.savedNoEmail.title == "Saved")
        #expect(SaveAlert.savedNoEmail.dismissesScreen && !SaveAlert.savedNoEmail.hasRetry)
    }
    @Test func programSaveSendsEmptyNameWhenNoEmail() async {
        let server = MockServer(plan: [.ok])
        let session = ProgramSaveSession(traineeId: "t1", content: sample, client: server,
                                         identity: { ("u1", "") }, refresh: {})
        _ = await session.run()
        #expect(server.lastRequest?.performedBy == "u1")
        #expect(server.lastRequest?.performedByName == "")
    }
}

@MainActor
struct AttributesFetchFailedTests {
    struct Boom: Error {}
    @Test func thrownFetchSetsTheFlag() async {
        let m = AuthenticationManager()
        m.fetchAttributes = { throw Boom() }
        await m.refreshUserAttributes()
        #expect(m.attributesFetchFailed)
    }
    @Test func emptyValuesDoNotSetTheFlag() async {
        let m = AuthenticationManager()
        m.fetchAttributes = { [] }                      // fetch worked, nothing came back
        await m.refreshUserAttributes()
        #expect(!m.attributesFetchFailed)
        #expect(m.userEmail.isEmpty)
    }
    @Test func laterSuccessClearsTheFlag() async {
        let m = AuthenticationManager()
        m.fetchAttributes = { throw Boom() }
        await m.refreshUserAttributes()
        m.fetchAttributes = { [] }
        await m.refreshUserAttributes()
        #expect(!m.attributesFetchFailed)
    }
}

struct SaveAlertWordingTests {
    @Test func wordingMatchesTheApprovedText() {
        #expect(SaveAlert.identity.title == "Can't Save")
        #expect(SaveAlert.identity.message(trainee: nil) == "We couldn't confirm your account. Please sign out and sign in again.")
        #expect(SaveAlert.programNotCreated.message(trainee: "Jo Doe") == "We couldn't add this HTA to Jo Doe's programs. Tap Retry.")
        #expect(SaveAlert.savedNotAdded.message(trainee: "Jo Doe") == "Your HTA was saved, but it could not be added to Jo Doe's programs. Tap Retry.")
        #expect(SaveAlert.savedAdded.message(trainee: "Jo Doe") == "Your HTA was saved and added to Jo Doe's programs.")
        #expect(SaveAlert.partlySaved.message(trainee: "Jo Doe") == "Your HTA was added to Jo Doe's programs, but the backup file could not be saved.")
        #expect(SaveAlert.savedStandalone.message(trainee: nil) == "Your HTA was saved to cloud storage. It was not added to any trainee's program.")
    }

    @Test func missingNameFallsBackToThisTrainee() {
        #expect(SaveAlert.savedAdded.message(trainee: nil) == "Your HTA was saved and added to this trainee's programs.")
        #expect(SaveAlert.savedAdded.message(trainee: "  ") == "Your HTA was saved and added to this trainee's programs.")
    }

    @Test func onlyTheTwoRetryAlertsHaveRetry() {
        #expect(SaveAlert.programNotCreated.hasRetry && SaveAlert.savedNotAdded.hasRetry)
        #expect(!SaveAlert.savedAdded.hasRetry && !SaveAlert.identity.hasRetry && !SaveAlert.savedStandalone.hasRetry)
    }
}

struct DurationWireTests {
    private func req(_ d: Double?) -> ProgramSaveRequest {
        ProgramSaveRequest(traineeId: "t1", performedBy: "u1", performedByName: "",
                           content: ProgramContent(taskDescription: "x", highLevelSteps: [], lowLevelSteps: [],
                                                   observations: [], durationSec: d))
    }
    @Test func fractionalDurationIsSentAsWholeNumber() {
        let body = LambdaProgramSaver.body(for: req(12.5))
        #expect(body["durationSec"] as? Int == 13)
        #expect(!(body["durationSec"] is Double))
        let data = try? JSONSerialization.data(withJSONObject: body)
        #expect(data.flatMap { String(data: $0, encoding: .utf8) }?.contains("\"durationSec\":13") == true)
    }
    @Test func nilDurationIsOmitted() {
        #expect(LambdaProgramSaver.body(for: req(nil))["durationSec"] == nil)
        #expect(LambdaProgramSaver.body(for: req(.nan))["durationSec"] == nil)
    }
    @Test func updateBodiesGetWholeNumberOrNull() {
        #expect(DurationWire.jsonValue(3.4) as? Int == 3)
        #expect(DurationWire.jsonValue(nil) is NSNull)
    }
    @Test func debugLogHasStatusAndErrorOnly() {
        let body = Data("{\"error\":\"Float types are not supported\",\"performed_by\":\"SECRET-ID\",\"performed_by_name\":\"me@x.y\"}".utf8)
        let line = SaveDebugLog.line(status: 500, body: body)
        #expect(line == "save_program failed: HTTP 500, error: Float types are not supported")
        #expect(!line.contains("SECRET-ID") && !line.contains("me@x.y"))
        #expect(SaveDebugLog.line(status: nil, body: nil).contains("no response"))
    }
}
