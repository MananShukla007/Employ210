//
//  Skeleton.swift
//  Employ210
//
//  Reusable loading skeletons: placeholder blocks with a soft shimmer, and a
//  container that moves between loading, content, empty and failed states.
//
//  Rules:
//    - a skeleton stays visible at least `minimum` seconds (no flicker)
//    - content cross-fades in; under Reduce Motion states swap with no animation
//      and blocks are static (no shimmer)
//    - empty results show the screen's own empty state, never a skeleton
//    - failures show a message with Retry
//    - skeleton blocks are hidden from VoiceOver; the container says "Loading"
//      once and then the result
//  This file changes only what the user sees while data loads. It makes no
//  network calls and holds no data.
//

import SwiftUI

// MARK: - Palette

/// Which kind of surface the skeleton sits on. The app's screens draw their own
/// dark backgrounds, so `.dark` is the default there; `.system` follows the
/// current light or dark appearance.
enum SkeletonSurface {
    case dark, system

    func fill(_ scheme: ColorScheme) -> Color {
        isDark(scheme) ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }
    func highlight(_ scheme: ColorScheme) -> Color {
        isDark(scheme) ? Color.white.opacity(0.16) : Color.white.opacity(0.65)
    }
    private func isDark(_ scheme: ColorScheme) -> Bool { self == .dark || scheme == .dark }
}

// MARK: - Pure logic (unit tested)

enum LoadViewState: Equatable {
    case loading
    case content
    case empty
    case failed(String)

    /// Maps a screen's existing flags to one state. Data already on screen wins
    /// (so a refresh never brings the skeleton back); an empty result is `.empty`,
    /// never `.loading`; a failure with nothing to show is `.failed`.
    static func resolve(isLoading: Bool, hasContent: Bool, error: String?) -> LoadViewState {
        if hasContent { return .content }
        if isLoading { return .loading }
        if let error { return .failed(error) }
        return .empty
    }
}

private struct SkeletonForceStaticKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Previews only: forces the Reduce Motion look (the system value is read-only).
    var skeletonForceStatic: Bool {
        get { self[SkeletonForceStaticKey.self] }
        set { self[SkeletonForceStaticKey.self] = newValue }
    }
}

enum SkeletonMotion {
    /// Shimmer runs only when Reduce Motion is off.
    static func shouldAnimate(reduceMotion: Bool) -> Bool { !reduceMotion }
}

/// Keeps `.loading` on screen for at least `minimum` seconds.
struct MinimumDisplayGate {
    struct Result: Equatable {
        var displayed: LoadViewState
        /// Seconds after which to submit the latest state again (nil: nothing pending).
        var recheckAfter: TimeInterval?
    }

    let minimum: TimeInterval
    private(set) var displayed: LoadViewState
    private var loadingStart: Date?

    init(minimum: TimeInterval = 0.3, initial: LoadViewState, now: Date) {
        self.minimum = minimum
        self.displayed = initial
        self.loadingStart = initial == .loading ? now : nil
    }

    mutating func submit(_ target: LoadViewState, now: Date) -> Result {
        if target == .loading {
            if displayed != .loading { displayed = .loading; loadingStart = now }
            return Result(displayed: displayed, recheckAfter: nil)
        }
        if displayed == .loading, let start = loadingStart {
            let remaining = start.addingTimeInterval(minimum).timeIntervalSince(now)
            if remaining > 0 { return Result(displayed: .loading, recheckAfter: remaining) }
        }
        displayed = target
        loadingStart = nil
        return Result(displayed: displayed, recheckAfter: nil)
    }
}

/// Decides what VoiceOver should hear: "Loading" once when a loading episode
/// starts, then the result once when it ends. Nothing else.
enum SkeletonAnnouncer {
    static func message(from old: LoadViewState?, to new: LoadViewState,
                        loadingLabel: String, result: (LoadViewState) -> String) -> String? {
        if new == .loading && old != .loading { return loadingLabel }
        if old == .loading && new != .loading { return result(new) }
        return nil
    }

    static func defaultResult(_ state: LoadViewState) -> String {
        switch state {
        case .content: return "Loaded"
        case .empty: return "Nothing to show"
        case .failed(let message): return message
        case .loading: return "Loading"
        }
    }
}

// MARK: - Primitives

/// One placeholder block. Hidden from VoiceOver.
struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var cornerRadius: CGFloat = 8
    var surface: SkeletonSurface = .dark
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(surface.fill(scheme))
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

/// Adds the soft shimmer sweep (skipped under Reduce Motion) and hides the
/// children from VoiceOver. Apply once around a whole skeleton, not per block.
struct SkeletonShimmer: ViewModifier {
    var surface: SkeletonSurface = .dark
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.skeletonForceStatic) private var forceStatic
    @Environment(\.colorScheme) private var scheme
    @State private var sweep: CGFloat = -1
    private var reduceMotion: Bool { systemReduceMotion || forceStatic }

    func body(content: Content) -> some View {
        content
            .overlay {
                if SkeletonMotion.shouldAnimate(reduceMotion: reduceMotion) {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, surface.highlight(scheme), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(geo.size.width * 0.55, 80))
                            .offset(x: sweep * geo.size.width * 1.3)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard SkeletonMotion.shouldAnimate(reduceMotion: reduceMotion) else { return }
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) { sweep = 1 }
            }
            .accessibilityHidden(true)
    }
}

extension View {
    func skeletonShimmer(_ surface: SkeletonSurface = .dark) -> some View {
        modifier(SkeletonShimmer(surface: surface))
    }
}

// MARK: - Error view

struct SkeletonErrorView: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(.orange.opacity(0.7))
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            if let retry {
                Button(action: retry) {
                    Text("Retry")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 9)
                        .background(Color.white)
                        .clipShape(Capsule())
                }
                .accessibilityHint("Loads again")
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Container

/// Shows a skeleton while loading, then cross-fades to the content, the empty
/// state, or an error with Retry.
struct LoadStateView<Skeleton: View, Empty: View, Content: View>: View {
    let state: LoadViewState
    var loadingLabel: String = "Loading"
    var resultAnnouncement: (LoadViewState) -> String = SkeletonAnnouncer.defaultResult
    var retry: (() -> Void)? = nil
    var surface: SkeletonSurface = .dark
    var minimumDisplay: TimeInterval = 0.3
    @ViewBuilder var skeleton: () -> Skeleton
    @ViewBuilder var empty: () -> Empty
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.skeletonForceStatic) private var forceStatic
    @State private var gate: MinimumDisplayGate
    @State private var displayed: LoadViewState
    @State private var latest: LoadViewState

    init(state: LoadViewState,
         loadingLabel: String = "Loading",
         resultAnnouncement: @escaping (LoadViewState) -> String = SkeletonAnnouncer.defaultResult,
         retry: (() -> Void)? = nil,
         surface: SkeletonSurface = .dark,
         minimumDisplay: TimeInterval = 0.3,
         @ViewBuilder skeleton: @escaping () -> Skeleton,
         @ViewBuilder empty: @escaping () -> Empty,
         @ViewBuilder content: @escaping () -> Content) {
        self.state = state
        self.loadingLabel = loadingLabel
        self.resultAnnouncement = resultAnnouncement
        self.retry = retry
        self.surface = surface
        self.minimumDisplay = minimumDisplay
        self.skeleton = skeleton
        self.empty = empty
        self.content = content
        _gate = State(initialValue: MinimumDisplayGate(minimum: minimumDisplay, initial: state, now: Date()))
        _displayed = State(initialValue: state)
        _latest = State(initialValue: state)
    }

    var body: some View {
        ZStack {
            switch displayed {
            case .loading:
                skeleton()
                    .skeletonShimmer(surface)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(loadingLabel)
            case .content:
                content().transition(.opacity)
            case .empty:
                empty().transition(.opacity)
            case .failed(let message):
                SkeletonErrorView(message: message, retry: retry).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation((systemReduceMotion || forceStatic) ? nil : .easeInOut(duration: 0.25), value: displayed)
        .onAppear { announce(from: nil, to: displayed) }
        .onChange(of: state) { _, new in
            latest = new
            apply(new)
        }
    }

    private func apply(_ target: LoadViewState) {
        let before = displayed
        var g = gate
        let result = g.submit(target, now: Date())
        gate = g
        if result.displayed != before {
            displayed = result.displayed
            announce(from: before, to: result.displayed)
        }
        if let wait = result.recheckAfter {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                apply(latest)
            }
        }
    }

    private func announce(from old: LoadViewState?, to new: LoadViewState) {
        guard let text = SkeletonAnnouncer.message(from: old, to: new, loadingLabel: loadingLabel,
                                                   result: resultAnnouncement) else { return }
        AccessibilityNotification.Announcement(text).post()
    }
}
