//
//  TraineeStore.swift
//  Employ210
//
//  Created by Manan Shukla
//
//  Data models and store for Trainers and Trainees with persistence
//

import Foundation

// MARK: - TRAINEE MODEL

struct Trainee: Identifiable, Codable, Equatable {
    var id: String
    var firstName: String
    var lastName: String
    var createdAt: Date
    
    var fullName: String {
        "\(firstName) \(lastName)"
    }
    
    var initials: String {
        let first = firstName.prefix(1).uppercased()
        let last = lastName.prefix(1).uppercased()
        return "\(first)\(last)"
    }
}

// MARK: - TRAINER MODEL

struct Trainer: Identifiable, Codable, Equatable {
    var id: String
    var firstName: String
    var lastName: String
    var createdAt: Date
    var trainees: [Trainee]
    
    var fullName: String {
        "\(firstName) \(lastName)"
    }
    
    var initials: String {
        let first = firstName.prefix(1).uppercased()
        let last = lastName.prefix(1).uppercased()
        return "\(first)\(last)"
    }
}


@MainActor
final class TraineeStore: ObservableObject {

    // Published lists for UI
    @Published private(set) var trainers: [Trainer] = []

    var userId: String = ""

    /// Replaces the network call in unit tests. Nil in the app (the real call is used).
    private let lambdaOverride: (([String: Any]) async -> [String: Any]?)?

    // MARK: - Init

    init(userId: String = "", lambda: (([String: Any]) async -> [String: Any]?)? = nil) {
        self.userId = userId
        self.lambdaOverride = lambda
    }

    // MARK: - Lambda Helper

    private func callLambda(_ body: [String: Any]) async -> [String: Any]? {
        if let lambdaOverride { return await lambdaOverride(body) }
        guard let url = URL(string: AWSConfig.lambdaURL) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: - Load from Server

    /// Returns true when the server answered with a trainee list (even an empty one),
    /// false when the call failed or the answer was not a list. A failed load must
    /// never look like an empty list.
    @discardableResult
    func loadFromServer() async -> Bool {
        let response = await callLambda(["phase": "get_my_trainees", "user_id": userId])
        guard let items = response?["trainees"] as? [[String: Any]] else { return false }

        trainers = items.compactMap { item in
            guard let id = item["trainee_id"] as? String,
                  let firstName = item["firstName"] as? String,
                  let lastName = item["lastName"] as? String else { return nil }
            let createdAt = (item["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            return Trainer(id: id, firstName: firstName, lastName: lastName, createdAt: createdAt, trainees: [])
        }
        return true
    }

    @discardableResult
    func loadTraineesForTrainer(trainerId: String) async -> Bool {
        let response = await callLambda(["phase": "get_my_trainees", "user_id": trainerId])
        guard let items = response?["trainees"] as? [[String: Any]] else { return false }

        let fetched: [Trainee] = items.compactMap { item in
            guard let id = item["trainee_id"] as? String,
                  let firstName = item["firstName"] as? String,
                  let lastName = item["lastName"] as? String else { return nil }
            let createdAt = (item["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            return Trainee(id: id, firstName: firstName, lastName: lastName, createdAt: createdAt)
        }

        if let index = trainers.firstIndex(where: { $0.id == trainerId }) {
            trainers[index].trainees = fetched
        }
        return true
    }

    // MARK: - Trainer Operations

    func addTrainer(firstName: String, lastName: String) async {
        print("🔵 [addTrainer] called — userId: '\(userId)'")
        guard !userId.isEmpty else {
            print("🔴 [addTrainer] ABORTED — userId is empty")
            return
        }

        // Optimistic insert so the UI updates immediately
        let tempId = UUID().uuidString
        trainers.append(Trainer(id: tempId, firstName: firstName, lastName: lastName, createdAt: Date(), trainees: []))

        let body: [String: Any] = [
            "phase": "create_trainee",
            "owner_id": userId,
            "firstName": firstName,
            "lastName": lastName
        ]
        print("🔵 [addTrainer] sending body: \(body)")

        let response = await callLambda(body)
        print("🔵 [addTrainer] raw response: \(String(describing: response))")

        if let item = response?["trainee"] as? [String: Any],
           let serverId = item["trainee_id"] as? String,
           let index = trainers.firstIndex(where: { $0.id == tempId }) {
            print("✅ [addTrainer] Lambda success — serverId: \(serverId)")
            let createdAt = (item["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            trainers[index] = Trainer(id: serverId, firstName: firstName, lastName: lastName, createdAt: createdAt, trainees: [])
        } else {
            print("🔴 [addTrainer] Lambda response did not contain expected trainee/trainee_id — trainer stays with tempId")
        }
    }

    func removeTrainer(_ trainer: Trainer) {
        trainers.removeAll { $0.id == trainer.id }
    }

    func removeTrainer(id: String) {
        trainers.removeAll { $0.id == id }
    }

    // MARK: - Trainee Operations (within a Trainer)

    func addTrainee(to trainerId: String, firstName: String, lastName: String) async {
        print("🔵 [addTrainee] called — userId: '\(userId)' trainerId: '\(trainerId)'")
        guard let index = trainers.firstIndex(where: { $0.id == trainerId }) else {
            print("🔴 [addTrainee] ABORTED — trainerId '\(trainerId)' not found in trainers")
            return
        }

        // Optimistic insert
        let tempId = UUID().uuidString
        trainers[index].trainees.append(Trainee(id: tempId, firstName: firstName, lastName: lastName, createdAt: Date()))

        let body: [String: Any] = [
            "phase": "create_trainee",
            "owner_id": trainerId,
            "firstName": firstName,
            "lastName": lastName
        ]
        print("🔵 [addTrainee] sending body: \(body)")

        let response = await callLambda(body)
        print("🔵 [addTrainee] raw response: \(String(describing: response))")

        if let item = response?["trainee"] as? [String: Any],
           let serverId = item["trainee_id"] as? String,
           let i = trainers.firstIndex(where: { $0.id == trainerId }),
           let j = trainers[i].trainees.firstIndex(where: { $0.id == tempId }) {
            print("✅ [addTrainee] Lambda success — serverId: \(serverId)")
            let createdAt = (item["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            trainers[i].trainees[j] = Trainee(id: serverId, firstName: firstName, lastName: lastName, createdAt: createdAt)
        } else {
            print("🔴 [addTrainee] Lambda response did not contain expected trainee/trainee_id — trainee stays with tempId")
            print("🔴 [addTrainee] response keys: \(response?.keys.map { $0 } ?? [])")
        }
    }

    func removeTrainee(from trainerId: String, traineeId: String) {
        guard let index = trainers.firstIndex(where: { $0.id == trainerId }) else { return }
        trainers[index].trainees.removeAll { $0.id == traineeId }
    }

    func getTrainer(by id: String) -> Trainer? {
        return trainers.first { $0.id == id }
    }

    // MARK: - Reset

    func reset() {
        trainers.removeAll()
    }
}
