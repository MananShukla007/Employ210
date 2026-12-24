//
//  DataCollectorHomeView.swift
//  Employ210
//
//  Shown as a sheet when a data_collector taps "Shared HTAs".
//  Tab 0: My HTAs  — list_my_htas phase, with publish toggle
//  Tab 1: Shared Pool — list_shared_pool phase, grouped by collector
//

import SwiftUI

// MARK: - Domain models

struct MyHTA: Identifiable {
    let id: String        // session_id
    let taskDescription: String
    let createdAt: String
    let stepCount: Int
    var published: Bool
    let s3Key: String
}

struct SharedHTA: Identifiable {
    let id: String        // session_id
    let taskDescription: String
    let createdAt: String
    let stepCount: Int
    let authorEmail: String
    let s3Key: String
}

struct CollectorPool: Identifiable {
    let id: String        // email
    let email: String
    var items: [SharedHTA]
}

// MARK: - Private decodable helpers

private struct MyHTAsResponse: Decodable {
    let items: [MyHTARaw]?
}

private struct MyHTARaw: Decodable {
    let session_id: String
    let task_description: String
    let created_at: String
    let step_count: Int
    let published: Bool
    let s3_key: String
}

private struct SharedPoolResponse: Decodable {
    let collectors: [String: CollectorItems]?
}

private struct CollectorItems: Decodable {
    let items: [SharedHTARaw]
}

private struct SharedHTARaw: Decodable {
    let session_id: String
    let task_description: String
    let created_at: String
    let step_count: Int
    let s3_key: String
}

private struct PublishRequest: Encodable {
    let phase: String
    let session_id: String
    let author_email: String
    let published: Bool
}

private struct PublishResult: Decodable {
    let session_id: String
    let published: Bool
}

struct DataCollector: Identifiable {
    let id: String      // from user_id (Cognito sub)
    let email: String
    let role: String
}

// MARK: - Main view

struct DataCollectorHomeView: View {

    @EnvironmentObject var authManager: AuthenticationManager
    @Environment(\.dismiss) private var dismiss

    @State private var scope = 0
    @State private var myHTAs: [MyHTA] = []
    @State private var sharedPool: [CollectorPool] = []
    @State private var isLoadingMyHTAs = true
    @State private var isLoadingPool = true
    @State private var collectors: [DataCollector] = []
    @State private var isLoadingCollectors = true
    @State private var poolError: String? = nil
    @State private var collectorsError: String? = nil
    @State private var errorMessage: String? = nil
    @State private var publishingID: String? = nil
    @State private var downloadAlertHTA: SharedHTA? = nil

    private let lambdaURL = "https://xffcegrfxt473ioepcjgqib5sm0hmggq.lambda-url.us-east-1.on.aws/"

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.05, green: 0.10, blue: 0.15)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    Picker("Scope", selection: $scope) {
                        Text("My HTAs").tag(0)
                        Text("Shared Pool").tag(1)
                        Text("Trainees").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)

                    if scope == 0 {
                        myHTAsTab
                    } else if scope == 1 {
                        sharedPoolTab
                    } else {
                        trainerScopeTab
                    }
                }
            }
            .navigationTitle("Data Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
        .task { await loadData() }
        .alert("Download HTA", isPresented: .constant(downloadAlertHTA != nil), presenting: downloadAlertHTA) { hta in
            Button("Cancel", role: .cancel) { downloadAlertHTA = nil }
            Button("OK") { downloadAlertHTA = nil }
        } message: { hta in
            Text("PDF export coming soon for:\n\(hta.taskDescription)")
        }
    }

    // MARK: - My HTAs tab

    @ViewBuilder
    private var myHTAsTab: some View {
        LoadStateView(
            state: .resolve(isLoading: isLoadingMyHTAs, hasContent: !myHTAs.isEmpty,
                            error: errorMessage == nil ? nil : "Could not load your HTAs. Check your connection and try again."),
            resultAnnouncement: { $0 == .content ? "\(myHTAs.count) HTAs loaded" : SkeletonAnnouncer.defaultResult($0) },
            retry: { Task { await loadData() } },
            skeleton: { RowListSkeleton(count: 7) { HTARowSkeleton(trailingButton: true) } },
            empty: { emptyView(icon: "doc.text.magnifyingglass", message: "No HTAs yet") }
        ) {
            List {
                ForEach($myHTAs) { $hta in
                    let isBusy = publishingID == hta.id
                    HStack(spacing: 12) {
                        DCHtaRow(
                            title: hta.taskDescription,
                            createdAt: hta.createdAt,
                            stepCount: hta.stepCount
                        )
                        Spacer()
                        if isBusy {
                            ProgressView().scaleEffect(0.7).frame(width: 80, height: 26)
                        } else {
                            Button {
                                let next = !hta.published
                                publishingID = hta.id
                                Task {
                                    await publishHTA(sessionId: hta.id, published: next)
                                    publishingID = nil
                                }
                            } label: {
                                Text(hta.published ? "Published" : "Publish")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(hta.published ? .green : .black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(hta.published ? Color.green.opacity(0.18) : Color.white)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(
                                        hta.published ? Color.green.opacity(0.4) : Color.clear,
                                        lineWidth: 1
                                    ))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                    .listRowSeparatorTint(Color.white.opacity(0.1))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
            .listStyle(.plain)
            .refreshable { await loadData() }
        }
    }

    // MARK: - Shared Pool tab

    @ViewBuilder
    private var sharedPoolTab: some View {
        LoadStateView(
            state: .resolve(isLoading: isLoadingPool, hasContent: !sharedPool.isEmpty,
                            error: poolError),
            retry: { Task { await loadData() } },
            skeleton: {
                VStack(alignment: .leading, spacing: 12) {
                    SkeletonBlock(width: 140, height: 14, cornerRadius: 5).padding(.horizontal, 16).padding(.top, 8)
                    RowListSkeleton(count: 4) { HTARowSkeleton() }
                }
            },
            empty: { emptyView(icon: "person.2.wave.2", message: "No published HTAs yet") }
        ) {
            List {
                ForEach(sharedPool) { pool in
                    Section {
                        if pool.items.isEmpty {
                            Text("No published HTAs")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.4))
                                .listRowBackground(Color.white.opacity(0.03))
                        } else {
                            ForEach(pool.items) { hta in
                                HStack(spacing: 12) {
                                    DCHtaRow(
                                        title: hta.taskDescription,
                                        createdAt: hta.createdAt,
                                        stepCount: hta.stepCount
                                    )
                                    Spacer()
                                    Button {
                                        downloadAlertHTA = hta
                                    } label: {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.system(size: 20))
                                            .foregroundStyle(.teal.opacity(0.8))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .listRowBackground(Color.white.opacity(0.05))
                                .listRowSeparatorTint(Color.white.opacity(0.1))
                                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.teal)
                            Text(displayName(for: pool.email))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                            Spacer()
                            Text("\(pool.items.count) HTA\(pool.items.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.35))
                        }
                        .padding(.vertical, 6)
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .refreshable { await loadData() }
        }
    }

    // MARK: - Trainees tab

    @ViewBuilder
    private var trainerScopeTab: some View {
        LoadStateView(
            state: .resolve(isLoading: isLoadingCollectors, hasContent: !collectors.isEmpty,
                            error: collectorsError),
            retry: { Task { await loadData() } },
            skeleton: { RowListSkeleton(count: 6) { CircleRowSkeleton(circle: 36) } },
            empty: { emptyView(icon: "person.2", message: "No data collectors found") }
        ) {
            NavigationStack {
                List(collectors) { collector in
                    NavigationLink(destination:
                        CollectorTraineesView(collector: collector)
                            .environmentObject(authManager)
                    ) {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(Color.teal.opacity(0.18))
                                    .frame(width: 36, height: 36)
                                Text(String(collector.email.prefix(1)).uppercased())
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.teal)
                            }
                            Text(collector.email)
                                .foregroundStyle(.white)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                    .listRowSeparatorTint(Color.white.opacity(0.1))
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await loadData() }
            }
        }
    }

    // MARK: - Shared sub-views

    private func emptyView(icon: String, message: String) -> some View {
        VStack {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.25))
                Text(message)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
        }
    }

    // MARK: - Network

    private func loadData() async {
        errorMessage = nil
        poolError = nil
        collectorsError = nil
        isLoadingMyHTAs = true
        isLoadingPool = true
        isLoadingCollectors = true

        async let myFetch = fetchMyHTAs()
        async let poolFetch = fetchSharedPool()
        async let collectorFetch = fetchCollectors()

        do { myHTAs = try await myFetch } catch { errorMessage = error.localizedDescription }
        isLoadingMyHTAs = false

        do { sharedPool = try await poolFetch } catch {
            poolError = "Could not load the shared pool. Check your connection and try again."
        }
        isLoadingPool = false

        do { collectors = try await collectorFetch } catch {
            collectors = []
            collectorsError = "Could not load data collectors. Check your connection and try again."
        }
        isLoadingCollectors = false
    }

    private func fetchCollectors() async throws -> [DataCollector] {
        guard let url = URL(string: lambdaURL) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["phase": "list_data_collectors"])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let users = json["collectors"] as? [[String: Any]] else { return [] }
        return users.compactMap { u in
            guard let uid = u["user_id"] as? String, let email = u["email"] as? String else { return nil }
            return DataCollector(id: uid, email: email, role: u["role"] as? String ?? "data_collector")
        }
    }

    private func fetchMyHTAs() async throws -> [MyHTA] {
        guard let url = URL(string: lambdaURL) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20
        req.httpBody = try JSONEncoder().encode(["phase": "list_my_htas", "author_email": authManager.userEmail])
        let (data, _) = try await URLSession.shared.data(for: req)
        let decoded = try JSONDecoder().decode(MyHTAsResponse.self, from: data)
        return (decoded.items ?? []).map {
            MyHTA(id: $0.session_id, taskDescription: $0.task_description,
                  createdAt: $0.created_at, stepCount: $0.step_count,
                  published: $0.published, s3Key: $0.s3_key)
        }
    }

    private func fetchSharedPool() async throws -> [CollectorPool] {
        guard let url = URL(string: lambdaURL) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20
        req.httpBody = try JSONEncoder().encode(["phase": "list_shared_pool"])
        let (data, _) = try await URLSession.shared.data(for: req)
        let decoded = try JSONDecoder().decode(SharedPoolResponse.self, from: data)
        return (decoded.collectors ?? [:]).map { email, pool in
            CollectorPool(
                id: email,
                email: email,
                items: pool.items.map {
                    SharedHTA(id: $0.session_id, taskDescription: $0.task_description,
                              createdAt: $0.created_at, stepCount: $0.step_count,
                              authorEmail: email, s3Key: $0.s3_key)
                }
            )
        }.sorted { $0.email < $1.email }
    }

    private func publishHTA(sessionId: String, published: Bool) async {
        guard let url = URL(string: lambdaURL),
              let body = try? JSONEncoder().encode(PublishRequest(
                  phase: "publish_hta",
                  session_id: sessionId,
                  author_email: authManager.userEmail,
                  published: published
              )) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = body
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let result = try? JSONDecoder().decode(PublishResult.self, from: data) else { return }
        if let idx = myHTAs.firstIndex(where: { $0.id == result.session_id }) {
            myHTAs[idx].published = result.published
        }
    }

    // MARK: - Helpers

    private func displayName(for email: String) -> String {
        switch email {
        case "sierrastegemann@gmail.com": return "Sierra Stegemann"
        case "colleen.hale@utsa.edu":     return "Colleen Hale"
        case "kiana.leal@utsa.edu":       return "Kiana Leal"
        case "shuklam@smu.edu":           return "Manan Shukla"
        default:                          return email
        }
    }
}

// MARK: - Row sub-view

private struct DCHtaRow: View {
    let title: String
    let createdAt: String
    let stepCount: Int

    var formattedDate: String {
        if let date = ISO8601DateFormatter().date(from: createdAt) {
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            return df.string(from: date)
        }
        return createdAt
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.teal.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.teal)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(formattedDate)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                    Text("·")
                        .foregroundStyle(.white.opacity(0.3))
                    Text("\(stepCount) steps")
                        .font(.caption)
                        .foregroundStyle(.teal.opacity(0.7))
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    DataCollectorHomeView()
        .environmentObject(AuthenticationManager())
}
