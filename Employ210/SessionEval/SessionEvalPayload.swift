//
//  SessionEvalPayload.swift
//  Employ210
//
//  Wire format and mapping for the save_session_eval phase.
//  Pure functions only: no network, no storage, easy to unit test.
//

import Foundation

struct SessionEvalStep: Codable, Equatable {
    let level: String   // "high" or "low"
    let idx: Int
    let text: String
    let result: Int     // 0 pending, 1 pass, 2 needs prompting, 3 not completed
}

struct SessionEvalPayload: Codable, Equatable {
    var phase: String = "save_session_eval"
    let trainee_id: String
    let program_id: String
    let evaluation_id: String
    let task_description: String
    let evaluated_at: Int
    let elapsed_sec: Int
    let source: String  // "live" or "backfill"
    let steps: [SessionEvalStep]
}

/// The few program fields the mapper needs, so it works for both
/// SavedHTAProgram and AdminHTAProgram.
struct SessionEvalProgramRef: Equatable {
    let id: String
    let traineeId: String
    let taskDescription: String
    let highLevelSteps: [String]
    let lowLevelSteps: [String]
}

extension SessionEvalProgramRef {
    init(_ p: SavedHTAProgram) {
        self.init(id: p.id, traineeId: p.traineeId, taskDescription: p.taskDescription,
                  highLevelSteps: p.highLevelSteps, lowLevelSteps: p.lowLevelSteps)
    }
    init(_ p: AdminHTAProgram) {
        self.init(id: p.id, traineeId: p.traineeId, taskDescription: p.taskDescription,
                  highLevelSteps: p.highLevelSteps, lowLevelSteps: p.lowLevelSteps)
    }
}

enum SessionEvalMapper {
    static let maxSteps = 200
    static let maxStepText = 600
    static let maxDescription = 300
    static let blankPlaceholder = "(blank step)"

    static func payload(evaluation: EvaluationResult,
                        program: SessionEvalProgramRef,
                        source: String) -> SessionEvalPayload {
        var steps: [SessionEvalStep] = []
        func add(_ level: String, _ texts: [String]) {
            for (i, raw) in texts.enumerated() where steps.count < maxSteps {
                let result = evaluation.stepResults["\(level)_\(i)"] ?? 0
                steps.append(SessionEvalStep(level: level, idx: i, text: cleanText(raw),
                                             result: min(max(result, 0), 3)))
            }
        }
        add("high", program.highLevelSteps)
        add("low", program.lowLevelSteps)

        return SessionEvalPayload(
            trainee_id: program.traineeId,
            program_id: program.id,
            evaluation_id: evaluation.id.lowercased(),
            task_description: String(program.taskDescription.prefix(maxDescription)),
            evaluated_at: Int(evaluation.evaluatedAt.timeIntervalSince1970),
            elapsed_sec: evaluation.elapsedTimeSeconds,
            source: source,
            steps: steps
        )
    }

    /// Trim, replace empty with a placeholder, then truncate.
    static func cleanText(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? blankPlaceholder : String(t.prefix(maxStepText))
    }

    /// False when stepResults has a key that does not fit the program's
    /// current step arrays (bad format or index out of range).
    static func isAligned(_ evaluation: EvaluationResult, program: SessionEvalProgramRef) -> Bool {
        for key in evaluation.stepResults.keys {
            let parts = key.split(separator: "_")
            guard parts.count == 2, let i = Int(parts[1]), i >= 0 else { return false }
            switch parts[0] {
            case "high": if i >= program.highLevelSteps.count { return false }
            case "low":  if i >= program.lowLevelSteps.count { return false }
            default:     return false
            }
        }
        return true
    }
}
