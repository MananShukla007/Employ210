//
//  SuperAdminEntryView.swift
//  Employ210
//

import SwiftUI

struct SuperAdminEntryView: View {

    @EnvironmentObject var authManager: AuthenticationManager

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.05, green: 0.10, blue: 0.15),
                        Color(red: 0.08, green: 0.15, blue: 0.20),
                        Color(red: 0.05, green: 0.10, blue: 0.15)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                VStack(spacing: 32) {
                    Spacer()

                    VStack(spacing: 12) {
                        Image("Employ210")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 100)
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                            .shadow(color: .black.opacity(0.4), radius: 16, x: 0, y: 8)

                        Text("Super Admin")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundColor(.white)

                        Text("How would you like to continue?")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                    }

                    Spacer()

                    VStack(spacing: 14) {
                        NavigationLink(destination: SuperAdminDashboardView()
                            .environmentObject(authManager)) {
                            Text("Continue as Admin")
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    LinearGradient(
                                        colors: [Color(red: 0.55, green: 0.25, blue: 0.75), Color(red: 0.4, green: 0.15, blue: 0.6)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        NavigationLink(destination: RoleSelectionView()
                            .environmentObject(authManager)) {
                            Text("Continue as User")
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(Color.white.opacity(0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                                )
                        }
                    }
                    .padding(.horizontal, 28)

                    Spacer()
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    SuperAdminEntryView()
        .environmentObject(AuthenticationManager())
}
