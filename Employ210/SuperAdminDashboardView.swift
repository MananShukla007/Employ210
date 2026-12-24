//
//  SuperAdminDashboardView.swift
//  Employ210
//

import SwiftUI
import Charts

// MARK: - Design Tokens

private enum DS {
    static let bg        = Color.black
    static let card      = Color(white: 17.0 / 255.0)
    static let accent    = Color(red: 245.0/255.0, green: 166.0/255.0, blue: 35.0/255.0)
    static let primary   = Color.white
    static let secondary = Color(white: 136.0 / 255.0)
    static let traineeBg = Color(white: 34.0 / 255.0)
    static let radius: CGFloat = 16
}

// MARK: - Models

struct AdminUser: Identifiable {
    let id: String
    let email: String
    let role: String
    let status: String
    let createdAt: String

    var initial: String { String(email.first ?? "?").uppercased() }

    var roleDisplay: String {
        switch role {
        case "super_admin":    return "Super Admin"
        case "data_collector": return "Data Collector"
        case "trainer":        return "Trainer"
        default:               return "Trainee"
        }
    }

    var roleColor: Color {
        switch role {
        case "super_admin":    return DS.accent
        case "data_collector": return .teal
        case "trainer":        return .blue
        default:               return Color(white: 0.4)
        }
    }

    var isSuperAdmin: Bool { role == "super_admin" }
}

struct AdminHTA: Identifiable, Equatable {
    let id: String
    let folder: String
    let s3Key: String
    let lastModified: String

    var formattedDate: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: lastModified) {
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            return df.string(from: date)
        }
        return lastModified
    }
}

struct MonthlyCount: Identifiable {
    let id = UUID()
    let month: String
    let count: Int
}

// MARK: - Admin Service

@MainActor
class AdminService: ObservableObject {
    var requesterUserId: String = ""

    func fetchUsers() async -> [AdminUser] {
        print("🔵 fetchUsers called with requesterUserId: '\(requesterUserId)'")
        let response = await callLambda([
            "phase": "list_users",
            "requester_id": requesterUserId
        ])
        print("🔵 fetchUsers response: \(String(describing: response))")
        guard let users = response?["users"] as? [[String: Any]] else { return [] }
        return users.compactMap { u in
            guard let username = u["username"] as? String,
                  let email = u["email"] as? String
            else { return nil }
            return AdminUser(
                id: username,
                email: email,
                role: u["role"] as? String ?? "trainee",
                status: u["status"] as? String ?? "",
                createdAt: u["created_at"] as? String ?? ""
            )
        }
    }

    func setUserRole(targetUserId: String, newRole: String) async -> (success: Bool, errorMessage: String?) {
        let response = await callLambda([
            "phase": "set_user_role",
            "requester_id": requesterUserId,
            "target_user_id": targetUserId,
            "new_role": newRole
        ])
        guard response?["success"] as? Bool == true else {
            let msg = response?["error"] as? String
            return (false, msg ?? "Role change failed.")
        }
        return (true, nil)
    }

    func deleteUser(targetUserId: String) async -> Bool {
        let response = await callLambda([
            "phase": "delete_user",
            "requester_id": requesterUserId,
            "target_user_id": targetUserId
        ])
        return response?["success"] as? Bool == true
    }

    func fetchHTAJSON(s3Key: String) async -> String {
        let response = await callLambda([
            "phase": "get_hta_json",
            "s3_key": s3Key
        ])
        if let content = response?["content"] as? String { return content }
        if let data = try? JSONSerialization.data(withJSONObject: response ?? [:], options: .prettyPrinted),
           let str = String(data: data, encoding: .utf8) { return str }
        return "Could not load HTA content"
    }

    func fetchAllHTAs() async -> [AdminHTA] {
        let response = await callLambda([
            "phase": "list_all_htas"
        ])
        guard let items = response?["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let sessionId = item["session_id"] as? String,
                  let folder = item["folder"] as? String,
                  let s3Key = item["s3_key"] as? String,
                  let modified = item["last_modified"] as? String
            else { return nil }
            return AdminHTA(id: sessionId, folder: folder, s3Key: s3Key, lastModified: modified)
        }
    }

    private func callLambda(_ body: [String: Any]) async -> [String: Any]? {
        guard let url = URL(string: AWSConfig.lambdaURL) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

// MARK: - Root Dashboard

struct SuperAdminDashboardView: View {
    @EnvironmentObject var authManager: AuthenticationManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var adminService = AdminService()
    @State private var selectedTab = 0
    @State private var users: [AdminUser] = []
    @State private var htaItems: [AdminHTA] = []
    @State private var isLoadingUsers = true
    @State private var isLoadingHTAs = true

    init() {
        // ponytail: UIAppearance in init is the reliable cross-version way to style tab bar globally
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .black
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                OverviewTabView(users: users, htaCount: htaItems.count, htaItems: htaItems,
                                isLoading: isLoadingUsers || isLoadingHTAs, onBack: { dismiss() })
            }
            .tabItem { Label("Overview", systemImage: "square.grid.2x2.fill") }
            .tag(0)

            NavigationStack {
                UsersTabView(users: $users, adminService: adminService, isInitialLoading: isLoadingUsers)
            }
            .tabItem { Label("Users", systemImage: "person.2.fill") }
            .tag(1)

            NavigationStack {
                HTAsTabView(htaItems: $htaItems, adminService: adminService, isInitialLoading: isLoadingHTAs)
            }
            .tabItem { Label("HTAs", systemImage: "doc.text.fill") }
            .tag(2)
        }
        .tint(DS.accent)
        .navigationBarHidden(true)
        .task {
            adminService.requesterUserId = authManager.userId
            isLoadingUsers = true
            users = await adminService.fetchUsers()
            isLoadingUsers = false
            isLoadingHTAs = true
            htaItems = await adminService.fetchAllHTAs()
            isLoadingHTAs = false
        }
        .onChange(of: authManager.userId) { newId in
            guard !newId.isEmpty else { return }
            adminService.requesterUserId = newId
            Task {
                isLoadingUsers = true
                users = await adminService.fetchUsers()
                isLoadingUsers = false
                isLoadingHTAs = true
                htaItems = await adminService.fetchAllHTAs()
                isLoadingHTAs = false
            }
        }
    }
}

// MARK: - Tab 1: Overview

struct OverviewTabView: View {
    let users: [AdminUser]
    let htaCount: Int
    let htaItems: [AdminHTA]
    var isLoading: Bool = false
    let onBack: () -> Void

    @EnvironmentObject var authManager: AuthenticationManager

    private var trainerCount: Int       { users.filter { $0.role == "trainer" }.count }
    private var traineeCount: Int       { users.filter { $0.role == "trainee" }.count }
    private var dataCollectorCount: Int { users.filter { $0.role == "data_collector" }.count }
    private var superAdminCount: Int    { users.filter { $0.role == "super_admin" }.count }

    private var monthlyActivity: [MonthlyCount] {
        guard !htaItems.isEmpty else {
            return [
                MonthlyCount(month: "Mar", count: 4),
                MonthlyCount(month: "Apr", count: 7),
                MonthlyCount(month: "May", count: 11),
                MonthlyCount(month: "Jun", count: 8),
                MonthlyCount(month: "Jul", count: 15),
                MonthlyCount(month: "Aug", count: 19),
            ]
        }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let monthFormatter = DateFormatter()
        monthFormatter.dateFormat = "MMM"
        var counts: [String: Int] = [:]
        for hta in htaItems {
            if let date = isoFormatter.date(from: hta.lastModified) {
                let month = monthFormatter.string(from: date)
                counts[month, default: 0] += 1
            }
        }
        return counts.map { MonthlyCount(month: $0.key, count: $0.value) }
            .sorted { $0.month < $1.month }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {

                // Greeting
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome back, \(authManager.userEmail)")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.secondary)
                    Text(Date.now.formatted(date: .long, time: .omitted))
                        .font(.system(size: 12))
                        .foregroundStyle(DS.secondary.opacity(0.7))
                }
                .padding(.top, 4)

                LoadStateView(
                    state: isLoading ? .loading : .content,
                    loadingLabel: "Loading overview",
                    resultAnnouncement: { _ in "Overview loaded" },
                    skeleton: { AdminOverviewSkeleton() },
                    empty: { EmptyView() }
                ) {
                VStack(alignment: .leading, spacing: 24) {
                // 2×2 stat grid
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    spacing: 12
                ) {
                    StatCard(value: "\(users.count)", label: "Total Users")
                    StatCard(value: "\(htaCount)", label: "Total HTAs")
                    StatCard(value: "\(trainerCount)", label: "Active Trainers")
                    StatCard(value: "\(dataCollectorCount)", label: "Data Collectors")
                }

                // Pie chart — all 4 role types
                ChartCard(title: "User Distribution") {
                    Chart {
                        SectorMark(angle: .value("Super Admin", superAdminCount))
                            .foregroundStyle(DS.accent)
                        SectorMark(angle: .value("Data Collector", dataCollectorCount))
                            .foregroundStyle(Color.teal)
                        SectorMark(angle: .value("Trainers", trainerCount))
                            .foregroundStyle(Color.blue)
                        SectorMark(angle: .value("Trainees", traineeCount))
                            .foregroundStyle(Color(white: 0.2))
                    }
                    .frame(height: 180)
                    .colorScheme(.dark)

                    HStack(spacing: 16) {
                        LegendDot(color: DS.accent,         label: "Super Admin",    count: superAdminCount)
                        LegendDot(color: .teal,             label: "Data Collector", count: dataCollectorCount)
                        LegendDot(color: .blue,             label: "Trainer",        count: trainerCount)
                        LegendDot(color: Color(white: 0.2), label: "Trainee",        count: traineeCount)
                    }
                    .padding(.top, 8)
                }

                // Line chart
                ChartCard(title: "HTA Activity") {
                    Chart(monthlyActivity) { point in
                        AreaMark(
                            x: .value("Month", point.month),
                            y: .value("Count", point.count)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [DS.accent.opacity(0.3), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Month", point.month),
                            y: .value("Count", point.count)
                        )
                        .foregroundStyle(DS.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))

                        PointMark(
                            x: .value("Month", point.month),
                            y: .value("Count", point.count)
                        )
                        .foregroundStyle(DS.accent)
                        .symbolSize(36)
                    }
                    .chartXAxis {
                        AxisMarks { _ in AxisValueLabel() }
                    }
                    .chartYAxis {
                        AxisMarks { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            AxisValueLabel()
                        }
                    }
                    .colorScheme(.dark)
                    .frame(height: 180)
                }
                }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(DS.bg.ignoresSafeArea())
        .navigationTitle("Overview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DS.bg, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { onBack() } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(DS.accent)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Sign Out") { authManager.signOut() }
                    .foregroundStyle(DS.accent)
            }
        }
    }
}

// MARK: - Stat Card

struct StatCard: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(DS.accent)
                .frame(width: 40, height: 3)

            Text(value)
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(DS.primary)

            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radius))
        .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 4)
    }
}

// MARK: - Chart Card

struct ChartCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.primary)
            content
        }
        .padding(20)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radius))
        .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 4)
    }
}

// MARK: - Legend Dot

struct LegendDot: View {
    let color: Color
    let label: String
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
            Text("\(label): \(count)")
                .font(.system(size: 13))
                .foregroundStyle(DS.secondary)
        }
    }
}

// MARK: - Tab 2: Users

struct UsersTabView: View {
    @Binding var users: [AdminUser]
    var adminService: AdminService
    var isInitialLoading: Bool = false
    @State private var selectedUser: AdminUser? = nil
    @State private var isLoading = false

    var body: some View {
        ZStack {
            LoadStateView(
                state: .resolve(isLoading: isInitialLoading, hasContent: !users.isEmpty, error: nil),
                resultAnnouncement: { $0 == .content ? "\(users.count) users loaded" : SkeletonAnnouncer.defaultResult($0) },
                skeleton: {
                    VStack(spacing: 10) { ForEach(0..<7, id: \.self) { _ in AdminUserRowSkeleton() } }
                        .padding(.horizontal, 16)
                },
                empty: { Text("No users found").foregroundStyle(DS.secondary) }
            ) {
            List {
                ForEach(users) { user in
                    UserRow(user: user)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        .onTapGesture { selectedUser = user }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                isLoading = true
                users = await adminService.fetchUsers()
                isLoading = false
            }
            }

            if isLoading {
                Color.black.opacity(0.4).ignoresSafeArea()
                ProgressView()
                    .tint(DS.accent)
                    .scaleEffect(1.4)
            }
        }
        .background(DS.bg.ignoresSafeArea())
        .navigationTitle("Users")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(DS.bg, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text("\(users.count) members")
                    .font(.system(size: 14))
                    .foregroundStyle(DS.secondary)
            }
        }
        .sheet(item: $selectedUser) { user in
            UserActionSheet(
                user: user,
                adminService: adminService,
                onDismiss: {
                    selectedUser = nil
                    Task { users = await adminService.fetchUsers() }
                }
            )
            .presentationDetents([.medium])
            .presentationBackground(DS.card)
            .presentationCornerRadius(20)
        }
    }
}

// MARK: - User Row

struct UserRow: View {
    let user: AdminUser

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(user.roleColor)
                    .frame(width: 42, height: 42)
                Text(user.initial)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(user.role == "super_admin" ? Color.black : Color.white)
            }

            Text(user.email)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(DS.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer()

            RoleBadge(role: user.roleDisplay, color: user.roleColor)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.secondary)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radius))
        .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 3)
    }
}

// MARK: - Role Badge

struct RoleBadge: View {
    let role: String
    let color: Color

    var body: some View {
        Text(role)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(role == "Super Admin" ? Color.black : Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color)
            .clipShape(Capsule())
    }
}

// MARK: - User Action Sheet

struct UserActionSheet: View {
    let user: AdminUser
    var adminService: AdminService
    let onDismiss: () -> Void
    @State private var showDeleteConfirm = false
    @State private var isBusy = false
    @State private var roleChangeError: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Handle
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.white.opacity(0.2))
                .frame(width: 36, height: 4)
                .padding(.top, 12)
                .padding(.bottom, 24)

            // Header
            VStack(spacing: 8) {
                Text(user.email)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                RoleBadge(role: user.roleDisplay, color: user.roleColor)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)

            if user.isSuperAdmin {
                Text("Super Admin accounts cannot be modified.")
                    .font(.system(size: 14))
                    .foregroundStyle(DS.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            } else {
                VStack(spacing: 10) {
                    SheetActionRow(
                        icon: "person.badge.shield.checkmark.fill",
                        label: "Make Trainer",
                        isDestructive: false,
                        action: {
                            Task {
                                isBusy = true
                                let result = await adminService.setUserRole(targetUserId: user.id, newRole: "trainer")
                                isBusy = false
                                if result.success { onDismiss() } else { roleChangeError = result.errorMessage }
                            }
                        }
                    )
                    SheetActionRow(
                        icon: "chart.bar.fill",
                        label: "Make Data Collector",
                        isDestructive: false,
                        action: {
                            Task {
                                isBusy = true
                                let result = await adminService.setUserRole(targetUserId: user.id, newRole: "data_collector")
                                isBusy = false
                                if result.success { onDismiss() } else { roleChangeError = result.errorMessage }
                            }
                        }
                    )
                    SheetActionRow(
                        icon: "person.fill",
                        label: "Make Trainee",
                        isDestructive: false,
                        action: {
                            Task {
                                isBusy = true
                                let result = await adminService.setUserRole(targetUserId: user.id, newRole: "trainee")
                                isBusy = false
                                if result.success { onDismiss() } else { roleChangeError = result.errorMessage }
                            }
                        }
                    )
                    SheetActionRow(
                        icon: "trash.fill",
                        label: "Delete User",
                        isDestructive: true,
                        action: { showDeleteConfirm = true }
                    )
                }
                .padding(.horizontal, 20)
                .opacity(isBusy ? 0.4 : 1)
                .disabled(isBusy)

                if isBusy {
                    ProgressView()
                        .tint(DS.accent)
                        .padding(.top, 12)
                }
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(DS.card)
        .alert("Role Change Failed", isPresented: Binding(
            get: { roleChangeError != nil },
            set: { if !$0 { roleChangeError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(roleChangeError ?? "")
        }
        .alert("Delete User?", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    isBusy = true
                    _ = await adminService.deleteUser(targetUserId: user.id)
                    isBusy = false
                    onDismiss()
                }
            }
        } message: {
            Text("Are you sure? This cannot be undone.")
        }
    }
}

// MARK: - Sheet Action Row

struct SheetActionRow: View {
    let icon: String
    let label: String
    let isDestructive: Bool
    let action: () -> Void

    private var tint: Color      { isDestructive ? .red : DS.accent }
    private var textColor: Color { isDestructive ? .red : DS.primary }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 28)

                Text(label)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(textColor)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .background(DS.bg)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 3: HTAs

struct HTAsTabView: View {
    @Binding var htaItems: [AdminHTA]
    var adminService: AdminService
    var isInitialLoading: Bool = false
    @State private var isLoading = false
    // Reads and writes the parent's live list (was a one-time @State copy, so the
    // first load never showed until a pull-to-refresh).
    var items: [AdminHTA] {   // internal (not private) so a unit test can read it
        get { htaItems }
        nonmutating set { htaItems = newValue }
    }
    @State private var selectedHTA: AdminHTA? = nil
    @State private var htaJSON: String = ""
    @State private var isLoadingJSON = false

    init(htaItems: Binding<[AdminHTA]>, adminService: AdminService, isInitialLoading: Bool = false) {
        self._htaItems = htaItems
        self.adminService = adminService
        self.isInitialLoading = isInitialLoading
    }

    var body: some View {
        ZStack {
            LoadStateView(
                state: .resolve(isLoading: isInitialLoading, hasContent: !items.isEmpty, error: nil),
                resultAnnouncement: { $0 == .content ? "\(items.count) HTAs loaded" : SkeletonAnnouncer.defaultResult($0) },
                skeleton: {
                    VStack(spacing: 12) { ForEach(0..<6, id: \.self) { _ in AdminHTARowSkeleton() } }
                        .padding(.horizontal, 16)
                },
                empty: { Text("No HTAs found").foregroundStyle(DS.secondary) }
            ) {
            List {
                ForEach(items) { hta in
                    HTARow(hta: hta)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .onTapGesture {
                            isLoadingJSON = true
                            selectedHTA = hta
                            Task {
                                htaJSON = await adminService.fetchHTAJSON(s3Key: hta.s3Key)
                                isLoadingJSON = false
                            }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                isLoading = true
                items = await adminService.fetchAllHTAs()
                isLoading = false
            }
            }

            if isLoading {
                Color.black.opacity(0.4).ignoresSafeArea()
                ProgressView()
                    .tint(DS.accent)
                    .scaleEffect(1.4)
            }
        }
        .background(DS.bg.ignoresSafeArea())
        .navigationTitle("All HTAs")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(DS.bg, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text("\(items.count) total")
                    .font(.system(size: 14))
                    .foregroundStyle(DS.secondary)
            }
        }
        .onChange(of: htaItems) { newItems in
            items = newItems
        }
        .sheet(item: $selectedHTA) { hta in
            HTADetailView(hta: hta, json: htaJSON, isLoading: isLoadingJSON)
                .presentationBackground(DS.card)
        }
    }
}

// MARK: - HTA Row

struct HTARow: View {
    let hta: AdminHTA

    var body: some View {
        HStack(spacing: 0) {
            // Amber left accent — Color is a View; clip on outer HStack rounds its left edge
            DS.accent
                .frame(width: 3)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(hta.folder)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.primary)
                        .lineLimit(2)

                    Text(String(hta.id.prefix(8)))
                        .font(.system(size: 12))
                        .foregroundStyle(DS.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text(hta.formattedDate)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.secondary)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.radius))
        .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 3)
    }
}

// MARK: - HTA Detail View

struct HTADetailView: View {
    let hta: AdminHTA
    let json: String
    let isLoading: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LoadStateView(
                    state: isLoading ? .loading : .content,
                    resultAnnouncement: { _ in "HTA loaded" },
                    skeleton: { TextLinesSkeleton() },
                    empty: { EmptyView() }
                ) {
                    Text(json)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(DS.primary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(DS.bg.ignoresSafeArea())
            .navigationTitle(hta.folder)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DS.bg, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(DS.accent)
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    SuperAdminDashboardView()
        .environmentObject(AuthenticationManager())
}
