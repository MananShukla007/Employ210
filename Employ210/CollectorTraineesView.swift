//
//  CollectorTraineesView.swift
//  Employ210
//

import SwiftUI

private let ctBg = Color(red: 0.05, green: 0.10, blue: 0.15)

struct CollectorTrainee: Identifiable {
    let id: String      // trainee_id
    let firstName: String
    let lastName: String
    var fullName: String { "\(firstName) \(lastName)" }
    var initials: String {
        "\(firstName.prefix(1).uppercased())\(lastName.prefix(1).uppercased())"
    }
}

struct CollectorTraineesView: View {

    let collector: DataCollector

    @EnvironmentObject var authManager: AuthenticationManager
    @Environment(\.dismiss) private var dismiss

    @State private var trainees: [CollectorTrainee] = []
    @State private var isLoading = true
    @State private var loadFailed = false

    @State private var showAddSheet = false

    @State private var sharingTrainee: CollectorTrainee? = nil
    @State private var otherCollectors: [DataCollector] = []
    @State private var isLoadingOtherCollectors = true
    @State private var otherCollectorsFailed = false

    private let lambdaURL = AWSConfig.lambdaURL

    var isMyAccount: Bool { collector.id == authManager.userId }

    var body: some View {
        ZStack {
            ctBg.ignoresSafeArea()

            LoadStateView(
                state: .resolve(isLoading: isLoading, hasContent: !trainees.isEmpty,
                                error: loadFailed ? "Could not load trainees. Check your connection and try again." : nil),
                resultAnnouncement: { $0 == .content ? "\(trainees.count) trainees loaded" : SkeletonAnnouncer.defaultResult($0) },
                retry: { Task { await loadTrainees() } },
                skeleton: { RowListSkeleton(count: 7) { CircleRowSkeleton(circle: 40) } },
                empty: {
                    VStack(spacing: 12) {
                        Image(systemName: "person.3")
                            .font(.system(size: 44))
                            .foregroundStyle(.white.opacity(0.25))
                        Text("No trainees yet")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            ) {
                List {
                    ForEach(trainees) { trainee in
                        NavigationLink(destination:
                            HTAGeneratorView(
                                traineeId: trainee.id,
                                programStore: TraineeProgramStore(),
                                traineeName: trainee.fullName
                            )
                            .environmentObject(authManager)
                        ) {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(Color.blue.opacity(0.18))
                                        .frame(width: 40, height: 40)
                                    Text(trainee.initials)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.blue)
                                }
                                Text(trainee.fullName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                if isMyAccount {
                                    Button {
                                        sharingTrainee = trainee
                                    } label: {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.system(size: 15))
                                            .foregroundStyle(.teal)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(Color.white.opacity(0.05))
                        .listRowSeparatorTint(Color.white.opacity(0.1))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await loadTrainees() }
            }
        }
        .navigationTitle(collector.email)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            if isMyAccount {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "person.badge.plus")
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .task { await loadTrainees() }
        .sheet(isPresented: $showAddSheet) {
            AddCollectorTraineeSheet(collectorId: collector.id) {
                Task { await loadTrainees() }
            }
            .environmentObject(authManager)
        }
        .sheet(item: $sharingTrainee) { trainee in
            ShareTraineeSheet(
                trainee: trainee,
                collectors: otherCollectors,
                isLoading: isLoadingOtherCollectors,
                failed: otherCollectorsFailed,
                onRetry: { Task { await loadOtherCollectors() } },
                onShare: { targetId in
                    Task { await shareTrainee(traineeId: trainee.id, withUserId: targetId) }
                }
            )
            .onAppear { Task { await loadOtherCollectors() } }
        }
    }

    // MARK: - Network

    private func loadTrainees() async {
        isLoading = true
        loadFailed = false
        guard let url = URL(string: lambdaURL) else { isLoading = false; return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "phase": "get_collector_trainees",
            "collector_id": collector.id
        ])
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let items = json["trainees"] as? [[String: Any]] {
            trainees = items.compactMap { item in
                guard let tid = item["trainee_id"] as? String,
                      let fn  = item["firstName"] as? String,
                      let ln  = item["lastName"] as? String else { return nil }
                return CollectorTrainee(id: tid, firstName: fn, lastName: ln)
            }
        } else {
            loadFailed = true
        }
        isLoading = false
    }

    private func loadOtherCollectors() async {
        isLoadingOtherCollectors = true
        otherCollectorsFailed = false
        guard let url = URL(string: lambdaURL) else { isLoadingOtherCollectors = false; return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["phase": "list_data_collectors"])
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let users = json["collectors"] as? [[String: Any]] {
            otherCollectors = users.compactMap { u in
                guard let uid   = u["user_id"] as? String,
                      let email = u["email"] as? String,
                      uid != collector.id else { return nil }
                return DataCollector(id: uid, email: email, role: "data_collector")
            }
        } else {
            otherCollectorsFailed = true
        }
        isLoadingOtherCollectors = false
    }

    private func shareTrainee(traineeId: String, withUserId: String) async {
        guard let url = URL(string: lambdaURL) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "phase": "share_trainee",
            "owner_id": authManager.userId,
            "trainee_id": traineeId,
            "share_with_user_id": withUserId
        ])
        _ = try? await URLSession.shared.data(for: req)
    }
}

// MARK: - Add Trainee Sheet

private struct AddCollectorTraineeSheet: View {
    let collectorId: String
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var authManager: AuthenticationManager
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var isSaving = false

    private let lambdaURL = AWSConfig.lambdaURL

    var isValid: Bool {
        !firstName.trimmingCharacters(in: .whitespaces).isEmpty &&
        !lastName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ctBg.ignoresSafeArea()
                VStack(spacing: 24) {
                    VStack(spacing: 16) {
                        TextField("First Name", text: $firstName)
                            .padding(14)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                            .tint(.white)
                        TextField("Last Name", text: $lastName)
                            .padding(14)
                            .background(Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                            .tint(.white)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)

                    Button {
                        Task {
                            isSaving = true
                            await save()
                            isSaving = false
                            onDone()
                            dismiss()
                        }
                    } label: {
                        Text(isSaving ? "Adding..." : "Add Trainee")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .background(isValid ? Color.blue : Color.gray.opacity(0.3))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(!isValid || isSaving)
                    .padding(.horizontal, 24)

                    Spacer()
                }
            }
            .navigationTitle("Add Trainee")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }

    private func save() async {
        guard let url = URL(string: lambdaURL) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "phase": "create_trainee",
            "owner_id": collectorId,
            "firstName": firstName.trimmingCharacters(in: .whitespaces),
            "lastName": lastName.trimmingCharacters(in: .whitespaces)
        ])
        _ = try? await URLSession.shared.data(for: req)
    }
}

// MARK: - Share Trainee Sheet

private struct ShareTraineeSheet: View {
    let trainee: CollectorTrainee
    let collectors: [DataCollector]
    let isLoading: Bool
    let failed: Bool
    let onRetry: () -> Void
    let onShare: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                ctBg.ignoresSafeArea()
                LoadStateView(
                    state: .resolve(isLoading: isLoading, hasContent: !collectors.isEmpty,
                                    error: failed ? "Could not load data collectors. Check your connection and try again." : nil),
                    retry: onRetry,
                    skeleton: { RowListSkeleton(count: 4) { CircleRowSkeleton(circle: 36) } },
                    empty: {
                        Text("No other data collectors available")
                            .foregroundStyle(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .padding(40)
                    }
                ) {
                    List(collectors) { c in
                        Button {
                            onShare(c.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(Color.teal.opacity(0.18))
                                        .frame(width: 36, height: 36)
                                    Text(String(c.email.prefix(1)).uppercased())
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.teal)
                                }
                                Text(c.email)
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.3))
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(Color.white.opacity(0.05))
                        .listRowSeparatorTint(Color.white.opacity(0.1))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Share \(trainee.firstName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }
}
