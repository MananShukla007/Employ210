//
//  SessionEvalBackfill.swift
//  Employ210
//
//  Best-effort upload of evaluations that exist only on this device.
//  No extra network calls: it reuses the programs TraineeDetailView just loaded.
//  Idempotent: the queue skips evaluation ids it has already uploaded,
//  failed permanently, or queued.
//

import Foundation

enum SessionEvalBackfill {

    struct Plan: Equatable {
        var payloads: [SessionEvalPayload] = []
        var skippedMisaligned = 0
    }

    /// Pure: decides what to enqueue. `isKnown` lets the caller drop ids that
    /// are already uploaded, failed, or queued.
    static func plan(programs: [SessionEvalProgramRef],
                     evaluations: (String) -> [EvaluationResult],
                     isKnown: (String) -> Bool = { _ in false }) -> Plan {
        var plan = Plan()
        for program in programs {
            for evaluation in evaluations(program.id) {
                if isKnown(evaluation.id.lowercased()) { continue }
                guard SessionEvalMapper.isAligned(evaluation, program: program) else {
                    plan.skippedMisaligned += 1
                    continue
                }
                plan.payloads.append(SessionEvalMapper.payload(evaluation: evaluation,
                                                               program: program,
                                                               source: "backfill"))
            }
        }
        return plan
    }

    /// Fire-and-forget hook for TraineeDetailView after programs are loaded.
    static func run(programs: [AdminHTAProgram]) {
        let refs = programs.map(SessionEvalProgramRef.init)
        Task { await run(refs: refs, queue: .shared) }
    }

    static func run(refs: [SessionEvalProgramRef],
                    queue: SessionEvalQueue,
                    evaluations: @escaping (String) -> [EvaluationResult] = {
                        EvaluationStore.shared.evaluationsForProgram(id: $0)
                    }) async {
        let known = await queue.knownIds
        let queued = await Set(queue.entries.map(\.id))
        let plan = plan(programs: refs, evaluations: evaluations,
                        isKnown: { known.contains($0) || queued.contains($0) })
        let added = await queue.enqueue(plan.payloads)    // also skips known ids

        #if DEBUG
        print("SessionEval backfill: enqueued=\(added) skippedMisaligned=\(plan.skippedMisaligned)")
        for traineeId in Set(refs.map(\.traineeId)) { await debugVerify(traineeId: traineeId) }
        #endif
    }

    #if DEBUG
    private static var verifiedTrainees = Set<String>()

    /// DEBUG only, at most once per launch per trainee: prints HTTP status and
    /// session count from get_session_evals. Nothing else.
    @MainActor
    private static func debugVerify(traineeId: String) async {
        guard verifiedTrainees.insert(traineeId).inserted else { return }
        if let r = await SessionEvalClient().debugGetSessionEvals(traineeId: traineeId) {
            print("SessionEval DEBUG get_session_evals: status=\(r.status) sessions=\(r.count)")
        } else {
            print("SessionEval DEBUG get_session_evals: no token or no response")
        }
    }
    #endif
}
