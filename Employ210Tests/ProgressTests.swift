//
//  ProgressTests.swift
//  Employ210Tests
//

import Testing
import Foundation
@testable import Employ210

struct ProgressAccessTests {
    @Test func everyRoleAndNoRoleSeesProgress() {
        let roles: [AuthenticationManager.UserRole?] = [.trainee, .trainer, .data_collector, .super_admin, nil]
        for role in roles { #expect(ProgressAccess.canView(role: role)) }
    }
    @Test func noSessionsIsTheEmptyStateNotAnError() {
        let empty = ProgressJSCall.render(payload: "{\"trainee_name\":\"A\",\"sessions\":[]}")
        let some = ProgressJSCall.render(payload: "{\"trainee_name\":\"A\",\"sessions\":[{\"x\":1}]}")
        #expect(empty.hasNoSessions && !empty.isError)
        #expect(!some.hasNoSessions)
        #expect(!ProgressJSCall.error().hasNoSessions)
        #expect(!ProgressJSCall.loading.hasNoSessions)
    }
}

struct ProgressJSTests {

    // Quotes, backslashes, U+2028/2029 and a closing script tag inside the data.
    let nasty = "He said \"hi\" \\ back\\slash \u{2028} line \u{2029} para </script><script>alert(1)</script> ' ` ${x}"

    @Test func dataTravelsAsArgumentNotInScript() {
        let payload = "{\"trainee_name\":\"\(nasty.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\",\"sessions\":[]}"
        let call = ProgressJSCall.render(payload: payload)
        #expect(call.script == "window.renderProgress(payload);")        // constant text
        #expect(call.arguments["payload"] as? String == payload)          // byte for byte
        #expect(!call.script.contains("alert"))
        #expect(!call.script.contains("</script>"))
        #expect(!call.script.contains("\u{2028}"))
    }

    @Test func payloadRoundTripsNastyStrings() throws {
        let response = try JSONSerialization.data(withJSONObject: [
            "sessions": [["task_description": nasty, "evaluation_id": "e1"]],
            "truncated": true,
        ])
        let str = try #require(ProgressPayload.make(traineeName: nasty, responseData: response))
        let back = try #require(try JSONSerialization.jsonObject(with: Data(str.utf8)) as? [String: Any])
        #expect(back["trainee_name"] as? String == nasty)
        let sessions = try #require(back["sessions"] as? [[String: Any]])
        #expect(sessions[0]["task_description"] as? String == nasty)
        #expect(back["truncated"] == nil)                                 // left out on purpose
        #expect(Set(back.keys) == ["trainee_name", "sessions"])
    }

    @Test func truncatedFlagIsReadable() throws {
        let t = try JSONSerialization.data(withJSONObject: ["sessions": [], "truncated": true])
        let f = try JSONSerialization.data(withJSONObject: ["sessions": []])
        #expect(ProgressPayload.isTruncated(responseData: t))
        #expect(!ProgressPayload.isTruncated(responseData: f))
    }

    @Test func missingSessionsArrayIsNil() throws {
        let bad = try JSONSerialization.data(withJSONObject: ["error": "secret server text"])
        #expect(ProgressPayload.make(traineeName: "n", responseData: bad) == nil)
        #expect(ProgressPayload.make(traineeName: "n", responseData: Data("not json".utf8)) == nil)
    }

    @Test func loadingAndErrorCallsAreConstant() {
        #expect(ProgressJSCall.loading.script == "window.setProgressLoading();")
        #expect(ProgressJSCall.loading.arguments.isEmpty)
        let e = ProgressJSCall.error()
        #expect(e.script == "window.renderProgressError(message);")
        #expect(e.arguments["message"] as? String == ProgressMessages.genericError)
    }
}

struct ProgressFlowTests {
    @Test func userWithNoDataGetsEmptyStateThroughTheFlow() async {
        let body = Data("{\"sessions\":[],\"truncated\":false}".utf8)
        let call = await ProgressFlow.call(traineeName: "n", source: ProgressFlowTests.StubSource(result: .success(body)), traineeId: "t")
        #expect(call.hasNoSessions)
    }


    struct StubSource: ProgressDataSource {
        let result: Result<Data, ProgressFetchError>
        func fetchSessions(traineeId: String) async -> Result<Data, ProgressFetchError> { result }
    }

    @Test func failureMapsToFixedGenericMessage() async {
        let call = await ProgressFlow.call(traineeName: "n", source: StubSource(result: .failure(.failed)),
                                           traineeId: "t")
        #expect(call.script == "window.renderProgressError(message);")
        #expect(call.arguments["message"] as? String == "Could not load progress. Check your connection and try again.")
    }

    @Test func badBodyNeverLeaksServerText() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["error": "Bearer abc https://x.example/leak"])
        let call = await ProgressFlow.call(traineeName: "n", source: StubSource(result: .success(body)),
                                           traineeId: "t")
        let msg = call.arguments["message"] as? String
        #expect(msg == ProgressMessages.genericError)
        #expect(!(msg ?? "").contains("Bearer"))
    }

    @Test func successRendersPayload() async throws {
        let body = try JSONSerialization.data(withJSONObject: ["sessions": [["evaluation_id": "e1"]]])
        let call = await ProgressFlow.call(traineeName: "Jo Doe", source: StubSource(result: .success(body)),
                                           traineeId: "t")
        #expect(call.script == "window.renderProgress(payload);")
        let payload = try #require(call.arguments["payload"] as? String)
        #expect(payload.contains("Jo Doe"))
    }

    @Test func waitAtMostReturnsEarlyWithoutCancellingWork() async {
        let started = Date()
        await ProgressFlow.waitAtMost(0.2) { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        #expect(Date().timeIntervalSince(started) < 2.0)
    }

    @Test func waitAtMostReturnsWhenWorkFinishesFirst() async {
        let started = Date()
        await ProgressFlow.waitAtMost(5) { }
        #expect(Date().timeIntervalSince(started) < 2.0)
    }
}

struct ProgressWebTests {
    @Test func readyMessageParsing() {
        #expect(ProgressReadyMessage.parse(["type": "ready"]) == true)
        #expect(ProgressReadyMessage.parse(["type": "ready", "webgl": false]) == false)
        #expect(ProgressReadyMessage.parse(["type": "ready", "webgl": true]) == true)
        #expect(ProgressReadyMessage.parse(["type": "other"]) == nil)
        #expect(ProgressReadyMessage.parse("ready") == nil)
    }

    @Test func navigationAllowsOnlyBundledFile() {
        let file = URL(fileURLWithPath: "/App/Employ210.app/progress3d.html")
        #expect(ProgressNavigationPolicy.allows(file, bundledFile: file))
        #expect(ProgressNavigationPolicy.allows(URL(string: "file:///App/Employ210.app/progress3d.html?demo"),
                                                bundledFile: file))
        #expect(!ProgressNavigationPolicy.allows(URL(string: "https://example.com/"), bundledFile: file))
        #expect(!ProgressNavigationPolicy.allows(URL(string: "http://localhost/progress3d.html"), bundledFile: file))
        #expect(!ProgressNavigationPolicy.allows(URL(fileURLWithPath: "/etc/passwd"), bundledFile: file))
        #expect(!ProgressNavigationPolicy.allows(URL(string: "about:blank"), bundledFile: file))
        #expect(!ProgressNavigationPolicy.allows(nil, bundledFile: file))
        #expect(!ProgressNavigationPolicy.allows(file, bundledFile: nil))
    }
}

struct QueueWaitTests {
    @Test func processWaitsForInFlightRun() async {
        let api = SlowAPI()
        let q = SessionEvalQueue(fileURL: tempFile(), api: api, userId: { "user-A" }, now: { Date() })
        let p = payload("slow-1")
        async let first: Bool = q.enqueue(p)                 // starts a run that takes ~0.3s
        try? await Task.sleep(nanoseconds: 50_000_000)
        await q.process()                                    // must not return before the run finishes
        #expect(await q.knownIds.contains("slow-1"))
        _ = await first
    }
}

final class SlowAPI: SessionEvalAPI, @unchecked Sendable {
    func post(_ payload: SessionEvalPayload, forceRefresh: Bool) async -> SessionEvalResult {
        try? await Task.sleep(nanoseconds: 300_000_000)
        return .saved
    }
}
