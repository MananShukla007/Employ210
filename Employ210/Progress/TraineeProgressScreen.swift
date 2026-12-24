//
//  TraineeProgressScreen.swift
//  Employ210
//
//  Full-screen Progress view: a bundled 3D page showing the trainee's saved
//  evaluation sessions from the server (phase get_session_evals).
//

import SwiftUI
import WebKit

@MainActor
final class TraineeProgressModel: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var missingPage = false
    /// Drives the native skeleton and error card over the page. `.loading` until the
    /// first result has been delivered; later refreshes keep the page visible.
    @Published private(set) var loadState: LoadViewState

    private let traineeId: String
    private let traineeName: String
    private let source: ProgressDataSource
    private let queue: SessionEvalQueue
    private let demo: Bool
    private weak var webView: WKWebView?
    private var readyHandled = false

    init(traineeId: String, traineeName: String, demo: Bool = false,
         source: ProgressDataSource = ProgressClient(), queue: SessionEvalQueue = .shared) {
        self.traineeId = traineeId
        self.traineeName = traineeName
        self.demo = demo
        self.source = source
        self.queue = queue
        self.loadState = demo ? .content : .loading
    }

    /// If the page never reports ready, say so instead of showing a skeleton forever.
    private static let readyTimeoutSeconds: UInt64 = 12

    func attach(_ web: WKWebView) {
        webView = web
        guard !demo else { return }
        startReadyTimer()
    }

    private func startReadyTimer() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.readyTimeoutSeconds * 1_000_000_000)
            guard let self, !self.readyHandled, self.loadState == .loading else { return }
            self.loadState = .failed(ProgressMessages.genericError)
        }
    }

    /// The Retry button: reload the page if it never became ready, otherwise fetch again.
    func retry() {
        if readyHandled {
            refresh()
        } else {
            loadState = .loading
            webView?.reload()
            startReadyTimer()
        }
    }
    func pageMissing() { DispatchQueue.main.async { self.missingPage = true } }   // not during a view update

    /// The page posts ready once (also with webgl:false). Run the flow once;
    /// never reload because WebGL is unavailable.
    func handleReady(webgl: Bool) {
        guard !readyHandled else { return }
        readyHandled = true
        refresh()
    }

    func refresh() {
        guard !isLoading, !demo else { return }   // demo shows the page's built-in data
        isLoading = true
        if loadState != .content { loadState = .loading }     // refreshes keep the page visible
        Task {
            await deliver(.loading)
            let queue = self.queue
            await ProgressFlow.waitAtMost(3) { await queue.process() }   // upload a just-saved session first
            let call = await ProgressFlow.call(traineeName: traineeName, source: source, traineeId: traineeId)
            await deliver(call)
            loadState = call.isError ? .failed(ProgressMessages.genericError) : (call.hasNoSessions ? .empty : .content)
            isLoading = false
        }
    }

    private func deliver(_ call: ProgressJSCall) async {
        guard let webView else { return }
        _ = try? await webView.callAsyncJavaScript(call.script, arguments: call.arguments,
                                                   in: nil, contentWorld: .page)
    }
}

struct TraineeProgressScreen: View {
    let traineeId: String
    let traineeName: String

    @Environment(\.dismiss) private var dismiss
    @State private var demo = false
    @State private var generation = 0

    var body: some View {
        ProgressBody(traineeId: traineeId, traineeName: traineeName, demo: demo,
                     onClose: { dismiss() },
                     onToggleDemo: { demo.toggle(); generation += 1 })
            .id(generation)    // new model and webview when demo is toggled
    }
}

private struct ProgressBody: View {
    @StateObject private var model: TraineeProgressModel
    let demo: Bool
    let onClose: () -> Void
    let onToggleDemo: () -> Void

    init(traineeId: String, traineeName: String, demo: Bool,
         onClose: @escaping () -> Void, onToggleDemo: @escaping () -> Void) {
        _model = StateObject(wrappedValue: TraineeProgressModel(traineeId: traineeId,
                                                                traineeName: traineeName, demo: demo))
        self.demo = demo
        self.onClose = onClose
        self.onToggleDemo = onToggleDemo
    }

    private let bg = Color(red: 0x0b / 255, green: 0x16 / 255, blue: 0x22 / 255)

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Close")
                    Spacer()
                    Text("Progress").font(.headline).foregroundColor(.white)
                    Spacer()
                    #if DEBUG
                    Button(demo ? "Live" : "Demo", action: onToggleDemo)
                        .font(.subheadline)
                        .foregroundColor(.teal)
                    #endif
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .disabled(model.isLoading || demo)
                    .accessibilityLabel("Refresh")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if model.missingPage {
                    Spacer()
                    Text(ProgressMessages.genericError)
                        .foregroundColor(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(24)
                    Spacer()
                } else {
                    ProgressWebView(model: model, demo: demo)
                        .overlay {
                            ZStack {
                                if model.loadState != .content { bg }
                                LoadStateView(
                                    state: model.loadState,
                                    loadingLabel: "Loading progress",
                                    resultAnnouncement: { $0 == .content ? "Progress loaded" : SkeletonAnnouncer.defaultResult($0) },
                                    retry: { model.retry() },
                                    skeleton: { ProgressScreenSkeleton() },
                                    empty: { ProgressEmptyView() }
                                ) { EmptyView() }
                            }
                            .allowsHitTesting(model.loadState != .content)
                        }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Friendly state for a user with no saved sessions yet.
private struct ProgressEmptyView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 40))
                .foregroundStyle(.teal.opacity(0.8))
                .accessibilityHidden(true)
            Text(ProgressMessages.emptyTitle)
                .font(.headline).foregroundStyle(.white)
            Text(ProgressMessages.emptyDetail)
                .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
