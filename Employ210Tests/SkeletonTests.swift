//
//  SkeletonTests.swift
//  Employ210Tests
//
//  Loading-state logic: state mapping, minimum display time, announcements,
//  the generation wait messages, TraineeStore success/failure, and the
//  super admin HTAs tab reading the live list.
//

import Testing
import SwiftUI
@testable import Employ210

struct LoadViewStateTests {
    @Test func loadingWithNothingYetIsLoading() {
        #expect(LoadViewState.resolve(isLoading: true, hasContent: false, error: nil) == .loading)
    }
    @Test func refreshWithDataKeepsContentNotSkeleton() {
        #expect(LoadViewState.resolve(isLoading: true, hasContent: true, error: nil) == .content)
    }
    @Test func emptyResultIsEmptyNeverLoading() {
        #expect(LoadViewState.resolve(isLoading: false, hasContent: false, error: nil) == .empty)
    }
    @Test func failureWithNothingToShowIsFailed() {
        #expect(LoadViewState.resolve(isLoading: false, hasContent: false, error: "x") == .failed("x"))
    }
    @Test func failureNeverLooksLikeEmpty() {
        #expect(LoadViewState.resolve(isLoading: false, hasContent: false, error: "x") != .empty)
    }
    @Test func staleErrorDoesNotHideData() {
        #expect(LoadViewState.resolve(isLoading: false, hasContent: true, error: "x") == .content)
    }
    @Test func retryAfterFailureShowsSkeletonAgain() {
        #expect(LoadViewState.resolve(isLoading: true, hasContent: false, error: nil) == .loading)
    }
}

struct MinimumDisplayGateTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func fastResultWaitsForTheMinimum() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        let r = gate.submit(.content, now: t0.addingTimeInterval(0.1))
        #expect(r.displayed == .loading)
        #expect(abs((r.recheckAfter ?? 0) - 0.2) < 0.0001)
    }
    @Test func appliesAfterTheMinimumHasPassed() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        _ = gate.submit(.content, now: t0.addingTimeInterval(0.1))
        let r = gate.submit(.content, now: t0.addingTimeInterval(0.31))
        #expect(r.displayed == .content && r.recheckAfter == nil)
    }
    @Test func slowResultIsShownImmediately() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        let r = gate.submit(.content, now: t0.addingTimeInterval(5))
        #expect(r.displayed == .content && r.recheckAfter == nil)
    }
    @Test func errorAlsoWaitsForTheMinimum() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        let r = gate.submit(.failed("x"), now: t0.addingTimeInterval(0.05))
        #expect(r.displayed == .loading && r.recheckAfter != nil)
    }
    @Test func emptyAlsoWaitsForTheMinimum() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        let r = gate.submit(.empty, now: t0.addingTimeInterval(0.05))
        #expect(r.displayed == .loading && r.recheckAfter != nil)
    }
    @Test func startingStraightInContentNeverShowsASkeleton() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .content, now: t0)
        let r = gate.submit(.content, now: t0)
        #expect(r.displayed == .content)
    }
    @Test func loadingAgainRestartsTheClock() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        _ = gate.submit(.content, now: t0.addingTimeInterval(1))              // shown content
        _ = gate.submit(.loading, now: t0.addingTimeInterval(2))              // loading again at t=2
        let r = gate.submit(.content, now: t0.addingTimeInterval(2.1))
        #expect(r.displayed == .loading)                                       // 0.1 s into the new episode
        #expect(abs((r.recheckAfter ?? 0) - 0.2) < 0.0001)
    }
    @Test func repeatedLoadingDoesNotExtendTheMinimum() {
        var gate = MinimumDisplayGate(minimum: 0.3, initial: .loading, now: t0)
        _ = gate.submit(.loading, now: t0.addingTimeInterval(0.2))
        let r = gate.submit(.content, now: t0.addingTimeInterval(0.31))
        #expect(r.displayed == .content)
    }
}

struct SkeletonAnnouncerTests {
    private func msg(_ old: LoadViewState?, _ new: LoadViewState) -> String? {
        SkeletonAnnouncer.message(from: old, to: new, loadingLabel: "Loading", result: SkeletonAnnouncer.defaultResult)
    }
    @Test func announcesLoadingOnceWhenAnEpisodeStarts() {
        #expect(msg(nil, .loading) == "Loading")
        #expect(msg(.loading, .loading) == nil)
    }
    @Test func announcesTheResultWhenLoadingEnds() {
        #expect(msg(.loading, .content) == "Loaded")
        #expect(msg(.loading, .empty) == "Nothing to show")
        #expect(msg(.loading, .failed("Could not load")) == "Could not load")
    }
    @Test func saysNothingWhenThereWasNoLoadingEpisode() {
        #expect(msg(nil, .content) == nil)
        #expect(msg(.content, .empty) == nil)
    }
    @Test func eachEpisodeAnnouncesAgain() {
        #expect(msg(.content, .loading) == "Loading")
    }
}

struct SkeletonMotionTests {
    @Test func shimmerOnlyWhenReduceMotionIsOff() {
        #expect(SkeletonMotion.shouldAnimate(reduceMotion: false))
        #expect(!SkeletonMotion.shouldAnimate(reduceMotion: true))
    }
}

struct GenerationWaitMessageTests {
    @Test func clarifyShowsOnlyTheOneLine() {
        #expect(HTAWaitPhase.clarify.message == "Checking your request.")
        #expect(!HTAWaitPhase.clarify.showsStepCards)
    }
    @Test func runShowsItsLineAndTheStepCards() {
        #expect(HTAWaitPhase.run.message == "Building your task analysis. This usually takes 15 to 30 seconds.")
        #expect(HTAWaitPhase.run.showsStepCards)
    }
    @Test func idleShowsNothing() {
        #expect(HTAWaitPhase.idle.message == nil)
        #expect(!HTAWaitPhase.idle.showsStepCards)
    }
    @MainActor @Test func viewModelPhaseFollowsRunningState() {
        let vm = HTAViewModel()
        #expect(vm.phase == .idle)
        vm.isRunning = true
        vm.phase = .run
        #expect(vm.phase == .run)
        vm.isRunning = false
        #expect(vm.phase == .idle)               // phase clears whenever the wait ends
    }
}

@MainActor
struct TraineeStoreLoadResultTests {
    private func store(_ reply: [String: Any]?) -> TraineeStore {
        TraineeStore(userId: "u1", lambda: { _ in reply })
    }

    @Test func trainersLoadSuccessReturnsTrue() async {
        let s = store(["trainees": [["trainee_id": "t1", "firstName": "A", "lastName": "B", "createdAt": 1.0]]])
        #expect(await s.loadFromServer() == true)
        #expect(s.trainers.count == 1)
    }
    @Test func emptyListIsStillSuccess() async {
        let s = store(["trainees": [[String: Any]]()])
        #expect(await s.loadFromServer() == true)
        #expect(s.trainers.isEmpty)
    }
    @Test func networkFailureReturnsFalse() async {
        #expect(await store(nil).loadFromServer() == false)
    }
    @Test func serverErrorBodyReturnsFalse() async {
        #expect(await store(["error": "boom"]).loadFromServer() == false)
    }
    @Test func failedReloadKeepsWhatWasAlreadyLoaded() async {
        var reply: [String: Any]? = ["trainees": [["trainee_id": "t1", "firstName": "A", "lastName": "B"]]]
        let s = TraineeStore(userId: "u1", lambda: { _ in reply })
        #expect(await s.loadFromServer() == true)
        reply = nil
        #expect(await s.loadFromServer() == false)
        #expect(s.trainers.count == 1)            // not wiped to an empty list
    }
    @Test func traineesForTrainerReportsSuccessAndFailure() async {
        var reply: [String: Any]? = ["trainees": [["trainee_id": "t1", "firstName": "A", "lastName": "B"]]]
        let s = TraineeStore(userId: "u1", lambda: { _ in reply })
        _ = await s.loadFromServer()
        #expect(await s.loadTraineesForTrainer(trainerId: "t1") == true)
        reply = nil
        #expect(await s.loadTraineesForTrainer(trainerId: "t1") == false)
    }
}

/// Holds the parent's list so a Binding can point at it.
@MainActor
final class ListBox { var items: [AdminHTA] = [] }

@MainActor
struct HTAsTabLiveListTests {
    private func hta(_ id: String) -> AdminHTA {
        AdminHTA(id: id, folder: "f", s3Key: "f/\(id).json", lastModified: "2026-01-01T00:00:00Z")
    }

    @Test func viewSeesItemsThatArriveAfterItWasCreated() {
        let box = ListBox()
        let binding = Binding(get: { box.items }, set: { box.items = $0 })
        let tab = HTAsTabView(htaItems: binding, adminService: AdminService())
        #expect(tab.items.isEmpty)                       // created before the first load finished
        box.items = [hta("a"), hta("b")]                 // the first load arrives
        #expect(tab.items.map(\.id) == ["a", "b"])       // no pull-to-refresh needed
    }

    @Test func refreshWritesBackToTheParentList() {
        let box = ListBox()
        let binding = Binding(get: { box.items }, set: { box.items = $0 })
        let tab = HTAsTabView(htaItems: binding, adminService: AdminService())
        tab.items = [hta("x")]                           // what pull-to-refresh assigns
        #expect(box.items.map(\.id) == ["x"])
    }
}
