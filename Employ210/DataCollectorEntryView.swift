//
//  DataCollectorEntryView.swift
//  Employ210
//

import SwiftUI

private let dcAccent = Color(red: 245.0/255.0, green: 240.0/255.0, blue: 232.0/255.0)

struct DataCollectorEntryView: View {

    @EnvironmentObject var authManager: AuthenticationManager

    @State private var isSplashing       = false
    @State private var splashDotsActive  = false
    @State private var goToRoleSelection = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black
                    .ignoresSafeArea()

                // Main entry content
                VStack(spacing: 0) {
                    Text("DATA COLLECTOR")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(4)
                        .foregroundStyle(dcAccent)
                        .padding(.top, 24)

                    Spacer()

                    VStack(spacing: 12) {
                        Image("Employ210")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 100)
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                            .shadow(color: .black.opacity(0.4), radius: 16, x: 0, y: 8)

                        Text("Data Collector")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)

                        Text("How would you like to continue?")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                    }

                    Spacer()

                    VStack(spacing: 14) {
                        // Primary: triggers inline splash then navigates
                        Button {
                            authManager.isDataCollectionMode = true
                            withAnimation(.easeIn(duration: 0.25)) { isSplashing = true }
                            withAnimation { splashDotsActive = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                goToRoleSelection = true
                            }
                        } label: {
                            Text("Enter Data Collection Mode")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(dcAccent)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        NavigationLink(
                            destination: RoleSelectionView()
                                .environmentObject(authManager)
                        ) {
                            Text("Continue as User")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(Color.white.opacity(0.15), lineWidth: 1)
                                )
                        }
                        .simultaneousGesture(TapGesture().onEnded {
                            authManager.isDataCollectionMode = false
                        })
                    }
                    .padding(.horizontal, 28)

                    Spacer()
                }
                .opacity(isSplashing ? 0 : 1)

                // Inline splash overlay — not a separate nav push
                if isSplashing {
                    Color.black
                        .ignoresSafeArea()
                        .overlay(
                            VStack(spacing: 32) {
                                Spacer()

                                ZStack {
                                    Circle()
                                        .fill(dcAccent.opacity(0.1))
                                        .frame(width: 100, height: 100)
                                    Image(systemName: "doc.text.magnifyingglass")
                                        .font(.system(size: 40, weight: .light))
                                        .foregroundStyle(dcAccent)
                                }

                                Text("Entering Data Collection Mode")
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 40)

                                HStack(spacing: 8) {
                                    ForEach(0..<3, id: \.self) { i in
                                        Circle()
                                            .fill(dcAccent)
                                            .frame(width: 7, height: 7)
                                            .scaleEffect(splashDotsActive ? 1.0 : 0.4)
                                            .opacity(splashDotsActive ? 1.0 : 0.25)
                                            .animation(
                                                .easeInOut(duration: 0.5)
                                                    .repeatForever(autoreverses: true)
                                                    .delay(Double(i) * 0.18),
                                                value: splashDotsActive
                                            )
                                    }
                                }

                                Spacer()
                            }
                        )
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            // Direct push to RoleSelectionView — no splash in the nav stack
            .navigationDestination(isPresented: $goToRoleSelection) {
                RoleSelectionView()
                    .environmentObject(authManager)
            }
        }
    }
}

// MARK: - Preview

#Preview {
    DataCollectorEntryView()
        .environmentObject(AuthenticationManager())
}
