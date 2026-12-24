//
//  SkeletonLayouts.swift
//  Employ210
//
//  The skeleton for each screen. Each mirrors the real row or card it stands in
//  for (sizes, spacing, corner radius) so nothing jumps when content arrives.
//  Previews at the bottom show each one in light, dark and Reduce Motion.
//

import SwiftUI

// MARK: - HTA generation wait

/// Which Lambda call is actually in flight while the user waits.
enum HTAWaitPhase: Equatable {
    case idle, clarify, run

    var message: String? {
        switch self {
        case .idle: return nil
        case .clarify: return "Checking your request."
        case .run: return "Building your task analysis. This usually takes 15 to 30 seconds."
        }
    }
    /// Step skeleton only while the run call is in flight.
    var showsStepCards: Bool { self == .run }
}

/// Mirrors HTAResultCard: one card, a header row, a section title and step rows.
struct HTAResultSkeleton: View {
    var stepCount = 7
    private let widths: [CGFloat] = [0.92, 0.78, 0.86, 0.7, 0.9, 0.64, 0.8]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                SkeletonBlock(width: 26, height: 26, cornerRadius: 13)
                SkeletonBlock(width: 130, height: 16, cornerRadius: 6)
                Spacer()
                SkeletonBlock(width: 48, height: 22, cornerRadius: 11)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    SkeletonBlock(width: 18, height: 18, cornerRadius: 5)
                    SkeletonBlock(width: 110, height: 14, cornerRadius: 6)
                }
                ForEach(0..<stepCount, id: \.self) { i in
                    HStack(alignment: .top, spacing: 12) {
                        SkeletonBlock(width: 20, height: 20, cornerRadius: 10)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBlock(height: 13, cornerRadius: 5)
                                .frame(maxWidth: .infinity)
                            SkeletonBlock(height: 13, cornerRadius: 5)
                                .frame(maxWidth: .infinity)
                                .padding(.trailing, 140 * (1 - widths[i % widths.count]) + 20)
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

/// The wait shown in place of the old full-screen overlay. One honest line, no
/// fake progress. The step skeleton appears only for the run call.
struct GenerationWaitView: View {
    let phase: HTAWaitPhase

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let message = phase.message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)       // the container speaks it once, below
            }
            if phase.showsStepCards {
                HTAResultSkeleton().skeletonShimmer()
            }
        }
        .padding(.horizontal, 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phase.message ?? "Loading")
        .onAppear { AccessibilityNotification.Announcement("Loading").post() }
    }
}

// MARK: - List rows (mirror the real rows)

/// HTAHistoryRow and DCHtaRow: 44 pt icon tile and two text lines.
struct HTARowSkeleton: View {
    var trailingButton = false
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBlock(width: 44, height: 44, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(width: 190, height: 14, cornerRadius: 5)
                SkeletonBlock(width: 120, height: 11, cornerRadius: 5)
            }
            Spacer()
            if trailingButton { SkeletonBlock(width: 70, height: 24, cornerRadius: 12) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
    }
}

/// A plain list of skeleton rows (List rows are edge to edge with a faint fill).
struct RowListSkeleton<Row: View>: View {
    var count = 7
    @ViewBuilder var row: () -> Row
    var body: some View {
        VStack(spacing: 1) {
            ForEach(0..<count, id: \.self) { _ in row() }
        }
    }
}

/// Collector trainee row (40 pt circle, one name line) and collector row (36 pt circle).
struct CircleRowSkeleton: View {
    var circle: CGFloat = 40
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBlock(width: circle, height: circle, cornerRadius: circle / 2)
            SkeletonBlock(width: 160, height: 14, cornerRadius: 5)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
    }
}

/// TrainerRowCard (54 pt avatar) and TraineeRowCard (50 pt avatar): rounded card, padding 16.
struct PersonCardSkeleton: View {
    var avatar: CGFloat = 54
    var body: some View {
        HStack(spacing: 14) {
            SkeletonBlock(width: avatar, height: avatar, cornerRadius: avatar / 2)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(width: 150, height: 16, cornerRadius: 5)
                SkeletonBlock(width: 80, height: 11, cornerRadius: 5)
            }
            Spacer()
            SkeletonBlock(width: 32, height: 32, cornerRadius: 16)
        }
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// SavedProgramCard: 50 pt rounded icon, title and meta lines, padding 16, radius 14.
struct ProgramCardSkeleton: View {
    var body: some View {
        HStack(spacing: 14) {
            SkeletonBlock(width: 50, height: 50, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(width: 170, height: 16, cornerRadius: 5)
                SkeletonBlock(width: 120, height: 11, cornerRadius: 5)
            }
            Spacer()
            SkeletonBlock(width: 52, height: 22, cornerRadius: 11)
        }
        .padding(16)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// Super admin rows. DS values: card 17/255 white, radius 16.
struct AdminUserRowSkeleton: View {
    var body: some View {
        HStack(spacing: 14) {
            SkeletonBlock(width: 42, height: 42, cornerRadius: 21)
            SkeletonBlock(width: 190, height: 14, cornerRadius: 5)
            Spacer()
            SkeletonBlock(width: 70, height: 22, cornerRadius: 11)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(Color(white: 17.0 / 255.0))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct AdminHTARowSkeleton: View {
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 3)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(width: 220, height: 15, cornerRadius: 5)
                SkeletonBlock(width: 150, height: 12, cornerRadius: 5)
                SkeletonBlock(width: 90, height: 11, cornerRadius: 5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            Spacer()
        }
        .background(Color(white: 17.0 / 255.0))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// Super admin overview below the greeting: 2 by 2 stat cards plus one chart card.
struct AdminOverviewSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 12) {
                        SkeletonBlock(width: 40, height: 3, cornerRadius: 2)
                        SkeletonBlock(width: 70, height: 38, cornerRadius: 8)
                        SkeletonBlock(width: 100, height: 13, cornerRadius: 5)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 17.0 / 255.0))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                SkeletonBlock(width: 140, height: 15, cornerRadius: 5)
                SkeletonBlock(height: 180, cornerRadius: 12)
            }
            .padding(20)
            .background(Color(white: 17.0 / 255.0))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// HTADetailView body text (monospaced JSON): lines of varied length.
struct TextLinesSkeleton: View {
    var lines = 14
    private let widths: [CGFloat] = [0.5, 0.8, 0.65, 0.9, 0.4, 0.75, 0.85]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(0..<lines, id: \.self) { i in
                GeometryReader { geo in
                    SkeletonBlock(width: geo.size.width * widths[i % widths.count], height: 12, cornerRadius: 4)
                }
                .frame(height: 12)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Progress screen: title bar, a large chart area and a row of pills.
struct ProgressScreenSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SkeletonBlock(width: 180, height: 20, cornerRadius: 6)
            SkeletonBlock(height: 300, cornerRadius: 16)
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { _ in SkeletonBlock(width: 70, height: 30, cornerRadius: 15) }
            }
            SkeletonBlock(height: 14, cornerRadius: 5)
            SkeletonBlock(width: 220, height: 14, cornerRadius: 5)
        }
        .padding(20)
    }
}

// MARK: - Previews: light, dark, Reduce Motion

private struct SkeletonVariants<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                panel("Light", scheme: .light, still: false)
                panel("Dark", scheme: .dark, still: false)
                panel("Reduce Motion (static)", scheme: .dark, still: true)
            }
        }
    }
    private func panel(_ title: String, scheme: ColorScheme, still: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.bold()).foregroundStyle(.gray).padding(.horizontal, 16)
            content()
                .skeletonShimmer(.dark)
                .environment(\.skeletonForceStatic, still)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        // The app's screens draw dark backgrounds in both appearances.
        .background(Color(red: 0.05, green: 0.10, blue: 0.15))
        .environment(\.colorScheme, scheme)
    }
}

#Preview("Generation: run") { SkeletonVariants { GenerationWaitView(phase: .run) } }
#Preview("Generation: clarify") { SkeletonVariants { GenerationWaitView(phase: .clarify) } }
#Preview("HTA rows") { SkeletonVariants { RowListSkeleton(count: 4) { HTARowSkeleton(trailingButton: true) } } }
#Preview("Circle rows") { SkeletonVariants { RowListSkeleton(count: 4) { CircleRowSkeleton() } } }
#Preview("Trainer cards") { SkeletonVariants { VStack(spacing: 12) { ForEach(0..<3, id: \.self) { _ in PersonCardSkeleton() } }.padding(.horizontal, 24) } }
#Preview("Trainee cards") { SkeletonVariants { VStack(spacing: 12) { ForEach(0..<3, id: \.self) { _ in PersonCardSkeleton(avatar: 50) } }.padding(.horizontal, 24) } }
#Preview("Program cards") { SkeletonVariants { VStack(spacing: 12) { ForEach(0..<3, id: \.self) { _ in ProgramCardSkeleton() } }.padding(.horizontal, 24) } }
#Preview("Admin users") { SkeletonVariants { VStack(spacing: 10) { ForEach(0..<4, id: \.self) { _ in AdminUserRowSkeleton() } }.padding(.horizontal, 16) } }
#Preview("Admin HTAs") { SkeletonVariants { VStack(spacing: 12) { ForEach(0..<4, id: \.self) { _ in AdminHTARowSkeleton() } }.padding(.horizontal, 16) } }
#Preview("Admin overview") { SkeletonVariants { AdminOverviewSkeleton() } }
#Preview("HTA detail text") { SkeletonVariants { TextLinesSkeleton() } }
#Preview("Progress screen") { SkeletonVariants { ProgressScreenSkeleton() } }
