import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

/// Hides the navigation chrome for full-screen lyrics. The bar modifiers only
/// exist on iOS-family platforms, so the SwiftPM macOS core build skips them.
private struct FullScreenChromeHider: ViewModifier {
    func body(content: Content) -> some View {
#if os(iOS)
        content
            .navigationBarBackButtonHidden(true)
            .toolbar(.hidden, for: .navigationBar)
#else
        content
#endif
    }
}

/// Full-screen immersive lyrics (1.3.0 Design Lab "Apple Music-style open
/// lyrics" surface). Playback chrome is display-only: DriveVerse observes
/// another app's playback and cannot seek or skip in 1.3.0.
struct LyricsScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showImporter = false
    @State private var importError: String?
    @State private var showMenu = false
    @State private var showTiming = false

    // Full-screen chrome + manual scroll state (Design Lab parity)
    @State private var controlsVisible = false
    @State private var isFollowing = true
    @State private var autoReturnToken = 0
    @State private var idleTask: Task<Void, Never>?
    // Pull-the-sheet-down state (whole page follows the drag).
    @State private var pagePull: CGFloat = 0
    @State private var screenHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black
                    .opacity(0.42 * Double(min(1, max(0, pagePull / 320))))
                    .ignoresSafeArea()

                pageContent
                    .offset(y: pagePull)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ScreenHeightKey.self, value: proxy.size.height)
            }
            .ignoresSafeArea()
        )
        .onPreferenceChange(ScreenHeightKey.self) { screenHeight = $0 }
        .ignoresSafeArea(.keyboard)
        .modifier(FullScreenChromeHider())
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: importTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importError = model.importLyrics(from: url)
            case .failure:
                importError = "Couldn't open that file."
            }
        }
        .alert(
            "Couldn't import lyrics",
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .onAppear {
#if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = true
#endif
        }
        .onDisappear {
            idleTask?.cancel()
#if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
#endif
        }
    }

    // MARK: Page composition / pull-to-dismiss

    private var pageContent: some View {
        ZStack {
            LyricsBackdropView()
            VStack(spacing: 0) {
                topChrome
                viewport
            }
            if showMenu {
                menuOverlay
            }
            if showTiming {
                TimingSheetView(isPresented: $showTiming)
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var topChrome: some View {
        VStack(spacing: 0) {
            grabber
            header
            chipRow
        }
        .contentShape(Rectangle())
        .simultaneousGesture(pageDragGesture)
    }

    /// Dragging down on the header/chip area pulls the whole page down (the
    /// same gesture the scroller forwards when it is already at the first line).
    private var pageDragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !reduceMotion else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dy) > abs(dx), dy > 0 else { return }
                pagePull = min(dy, 520)
            }
            .onEnded { value in
                guard !reduceMotion else { return }
                let predicted = value.predictedEndTranslation.height
                if pagePull > 110 || predicted > 260 {
                    completePullDismiss()
                } else if pagePull > 0 {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        pagePull = 0
                    }
                }
            }
    }

    private func completePullDismiss() {
        dismiss()
    }

    // MARK: Header

    private var grabber: some View {
        Button {
            dismiss()
        } label: {
            Capsule()
                .fill(Color.white.opacity(0.30))
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 7)
                .padding(.bottom, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to Home")
    }

    private var header: some View {
        HStack(spacing: 11) {
            LyricArtworkView(palette: .placeholder, size: LyricStyle.fullArtworkSize, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.nowPlaying?.title ?? "Lyrics")
                    .font(.system(size: 17, weight: .heavy))
                    .tracking(-0.34)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(model.nowPlaying?.artist ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                Button {
                    showMenu = false
                    withAnimation(.easeOut(duration: 0.18)) { showTiming = true }
                } label: {
                    Image(systemName: "timer")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Song Timing")

                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showMenu.toggle() }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lyrics options")
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 4)
        .padding(.bottom, 3)
    }

    private var chipRow: some View {
        HStack {
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                if model.usingImportedLyrics {
                    pill("Imported", accent: false, bordered: false)
                }
                if case .synced(let doc) = model.lyricsState {
                    pill(doc.timingLabel, accent: false, bordered: false)
                }
                if model.effectiveOffsetMs != 0 {
                    Button {
                        showMenu = false
                        withAnimation(.easeOut(duration: 0.18)) { showTiming = true }
                    } label: {
                        pill("Total \(LyricStyle.signedSeconds(model.effectiveOffsetMs))", accent: true, bordered: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 1)
        .padding(.bottom, 4)
        .frame(minHeight: 22)
    }

    private func pill(_ text: String, accent: Bool, bordered: Bool) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .tracking(0.17)
            .foregroundStyle(accent ? Color.white : Color.white.opacity(0.88))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                accent ? Color.white.opacity(0.22) : Color.black.opacity(0.24),
                in: Capsule()
            )
            .overlay {
                if bordered {
                    Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                }
            }
            .fixedSize()
    }

    private var menuOverlay: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { showMenu = false }
            VStack(spacing: 0) {
                Button {
                    showMenu = false
                    showImporter = true
                } label: {
                    Text("Import lyrics file…")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(.sRGB, white: 0.96, opacity: 1))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                if model.usingImportedLyrics {
                    Button {
                        showMenu = false
                        model.removeImportedLyrics()
                    } label: {
                        Text("Remove imported lyrics")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 1, green: 0.71, blue: 0.71))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(5)
            .frame(width: 205)
            .background(Color(dvHex: 0x1A1836), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
            .padding(.top, 76)
            .padding(.trailing, 13)
        }
        .zIndex(5)
    }

    // MARK: Viewport

    @ViewBuilder
    private var viewport: some View {
        Group {
            switch model.lyricsState {
            case .idle:
                placeholder(symbol: "music.note", title: "Nothing playing",
                            detail: "Start a song in Apple Music or Spotify.")
            case .loading:
                ProgressView("Finding lyrics…")
                    .tint(.white)
                    .foregroundStyle(Color.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .synced(let doc):
                syncedSurface(doc, screenHeight: screenHeight, pagePull: $pagePull)
            case .plain(let text):
                PlainLyricsContentView(text: text)
            case .instrumental:
                placeholder(symbol: "pianokeys", title: "Instrumental",
                            detail: "Sit back and enjoy.")
            case .notFound:
                NoLyricsView(
                    symbol: "magnifyingglass",
                    title: "No lyrics found",
                    detail: "No online lyrics for this track. You can import an .lrc, .lrcx, .ttml, or .txt file from the ••• menu.",
                    showImportButton: true,
                    onImport: { showImporter = true }
                )
            case .failed:
                NoLyricsView(
                    symbol: "wifi.exclamationmark",
                    title: "Couldn't load lyrics",
                    detail: "Check your connection, or import a local file.",
                    showImportButton: true,
                    primaryTitle: "Try Again",
                    primaryAction: { model.retryLyrics() },
                    onImport: { showImporter = true }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func syncedSurface(
        _ doc: LyricsDocument,
        screenHeight: CGFloat,
        pagePull: Binding<CGFloat>
    ) -> some View {
        let isPlaying = model.position?.isPlaying ?? false
        return GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying)) { context in
                let nowMs = Double(model.playbackMs(at: context.date) ?? 0)
                let derived = SyncEngine.position(
                    atMs: Int(nowMs),
                    lines: doc.events,
                    durationMs: model.nowPlaying?.durationMs ?? doc.durationMs,
                    isPlaying: isPlaying,
                    trackKey: model.currentSongKey
                )
                let trackMs = model.trackMs(at: context.date) ?? 0
                let durationMs = model.nowPlaying?.durationMs ?? doc.durationMs ?? 0
                ZStack(alignment: .bottom) {
                    LyricsScroller(
                        doc: doc,
                        pos: derived,
                        activeIndex: derived.lineIndex,
                        nowMs: nowMs,
                        readOnlyWordByWord: model.wordByWord,
                        blurEnabled: model.blurNonActiveLines,
                        reduceMotion: reduceMotion,
                        autoReturnToken: autoReturnToken,
                        screenHeight: screenHeight,
                        pagePull: pagePull,
                        isFollowing: $isFollowing,
                        onScrollBegan: { clearIdleTimer() },
                        onFlingEnded: {
                            if controlsVisible { setControls(false) }
                            scheduleIdle(recenter: true)
                        },
                        onSlowDragEnded: {
                            // Deliberate press-and-drag without fling pins the
                            // view and chrome exactly as left (lab parity).
                            clearIdleTimer()
                        },
                        onTap: {
                            if controlsVisible {
                                setControls(false)
                                clearIdleTimer()
                            } else {
                                setControls(true)
                                scheduleIdle(recenter: false)
                            }
                        },
                        onPullDismiss: { completePullDismiss() }
                    )
                    LyricsControlsOverlay(
                        visible: controlsVisible,
                        trackMs: trackMs,
                        durationMs: durationMs,
                        isPlaying: isPlaying,
                        reduceMotion: reduceMotion
                    )
                    // Display-only chrome must never swallow scroll gestures.
                    .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .clipped()
    }

    // MARK: Chrome / idle timer

    private func setControls(_ visible: Bool) {
        if reduceMotion {
            controlsVisible = visible
        } else {
            withAnimation(.easeOut(duration: 0.22)) { controlsVisible = visible }
        }
    }

    private func clearIdleTimer() {
        idleTask?.cancel()
        idleTask = nil
    }

    private func scheduleIdle(recenter: Bool) {
        clearIdleTimer()
        let autoReturn = model.returnToCurrentLyric
        idleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            setControls(false)
            if autoReturn && recenter {
                isFollowing = true
                autoReturnToken &+= 1
            }
        }
    }

    private var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .xml]
        if let lrc = UTType(filenameExtension: "lrc") { types.append(lrc) }
        if let lrcx = UTType(filenameExtension: "lrcx") { types.append(lrcx) }
        if let ttml = UTType(filenameExtension: "ttml") { types.append(ttml) }
        return types
    }

    private func placeholder(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 27))
                .foregroundStyle(Night.softViolet)
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
        }
        .padding()
    }
}

// MARK: - Empty / import state

private struct NoLyricsView: View {
    let symbol: String
    let title: String
    let detail: String
    var showImportButton: Bool = true
    var primaryTitle: String = "Import Lyrics File…"
    var primaryAction: (() -> Void)? = nil
    var onImport: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.06))
                    Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    Image(systemName: symbol)
                        .font(.system(size: 27))
                        .foregroundStyle(Night.softViolet)
                }
                .frame(width: 62, height: 62)
                .padding(.bottom, 13)

                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.bottom, 7)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 260)
                    .padding(.bottom, 15)

                if showImportButton {
                    Button {
                        if let primaryAction { primaryAction() } else { onImport() }
                    } label: {
                        Text(primaryTitle)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 19)
                            .frame(height: 36)
                            .background(
                                LinearGradient(
                                    colors: [Color(dvHex: 0x6D4AE6), Color(dvHex: 0x9B7CF8)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .shadow(color: Color(dvHex: 0x6D4AE6).opacity(0.32), radius: 12, y: 8)
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 9) {
                    Text("Supported files")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(Color.white.opacity(0.46))
                        .textCase(.uppercase)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        ForEach([".lrc", ".lrcx", ".ttml", ".txt"], id: \.self) { ext in
                            Text(ext)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(dvHex: 0xDDD6FE))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Color(dvHex: 0x8B5CF6, opacity: 0.16), in: RoundedRectangle(cornerRadius: 7))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(Color(dvHex: 0xA78BFA, opacity: 0.21), lineWidth: 1)
                                }
                        }
                    }
                    formatBullet("Cloud placeholders are coordinated before reading.")
                    formatBullet(".lrcx word timings feed the same karaoke fill.")
                    formatBullet("Imported files override online lyrics for that song.")
                }
                .padding(14)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                }
                .padding(.top, 22)

                Text("Import also lives in the full-screen lyrics ••• menu.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .padding(.top, 14)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func formatBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Night.softViolet)
                .frame(width: 4, height: 4)
                .padding(.top, 5)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Plain unsynced lyrics

private struct PlainLyricsContentView: View {
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 14))
                        .foregroundStyle(Night.softViolet)
                    Text("Plain text · not time-synced. Import a timed file from the ••• menu to enable karaoke.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.62))
                }
                .padding(.bottom, 14)
                Text(text)
                    .font(.system(size: 16, weight: .semibold))
                    .tracking(-0.24)
                    .lineSpacing(16 * 0.24)
                    .foregroundStyle(Color.white.opacity(0.90))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 90)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - Custom scroll surface

private struct ScreenHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RowHeightKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct MainHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct LyricsScroller: View {
    let doc: LyricsDocument
    let pos: LyricsPosition
    let activeIndex: Int?
    let nowMs: Double
    let readOnlyWordByWord: Bool
    let blurEnabled: Bool
    let reduceMotion: Bool
    let autoReturnToken: Int
    let screenHeight: CGFloat
    @Binding var pagePull: CGFloat
    @Binding var isFollowing: Bool
    let onScrollBegan: () -> Void
    let onFlingEnded: () -> Void
    let onSlowDragEnded: () -> Void
    let onTap: () -> Void
    let onPullDismiss: () -> Void

    @State private var scrollOffset: CGFloat = 0
    @State private var heights: [Int: CGFloat] = [:]
    @State private var hasAligned = false

    private enum DragMode { case none, ignore, scroll, pull }
    @State private var dragMode: DragMode = .none
    @State private var dragActive = false
    @State private var dragStartTime = Date()
    @State private var lastTranslation: CGFloat = 0
    @State private var lastMoveTime = Date()
    @State private var velocity: CGFloat = 0
    @State private var pullStartTranslation: CGFloat = 0
    @State private var indicatorVisible = false
    @State private var indicatorTask: Task<Void, Never>?
    @State private var momentumTask: Task<Void, Never>?

    private let maxTopOverscroll: CGFloat = 100
    private let maxBottomOverscroll: CGFloat = 56
    // Momentum threshold: low enough that ordinary swipes glide instead of
    // dead-stopping the instant the finger lifts (0.08 px/ms = 80 pt/s).
    private let flingMinSpeed: CGFloat = 0.08
    private let flingMinDistance: CGFloat = 12
    private let contentTopPadding: CGFloat = 4
    private let pageDismissDistance: CGFloat = 120

    private var anchorIndex: Int {
        activeIndex ?? 0
    }

    private func contentY(of index: Int) -> CGFloat {
        var y = contentTopPadding
        guard index > 0 else { return y }
        for i in 0..<index { y += heights[i] ?? 0 }
        return y
    }

    private func fullScreenHeight(viewportHeight: CGFloat, viewportTop: CGFloat) -> CGFloat {
        screenHeight > 1 ? screenHeight : (viewportHeight + viewportTop + 34)
    }

    private func desiredOffset(
        for index: Int,
        viewportHeight: CGFloat,
        viewportTop: CGFloat
    ) -> CGFloat {
        // Lab geometry: the active line's top sits at 28 % of the FULL screen
        // height. Subtracting the scroller's own top offset (header + chips)
        // makes the active line land at 28 % of the screen instead of ~45 %.
        let full = fullScreenHeight(viewportHeight: viewportHeight, viewportTop: viewportTop)
        return full * LyricStyle.lyricsStartRatio - viewportTop - contentY(of: index)
    }

    private func scrollBounds(
        viewportHeight: CGFloat,
        viewportTop: CGFloat
    ) -> (min: CGFloat, max: CGFloat) {
        let lastIndex = max(0, doc.events.count - 1)
        return (
            min: desiredOffset(for: lastIndex, viewportHeight: viewportHeight, viewportTop: viewportTop),
            max: desiredOffset(for: 0, viewportHeight: viewportHeight, viewportTop: viewportTop)
        )
    }

    private func align(
        to index: Int,
        viewportHeight: CGFloat,
        viewportTop: CGFloat,
        animated: Bool
    ) {
        momentumTask?.cancel()
        momentumTask = nil
        let target = desiredOffset(for: index, viewportHeight: viewportHeight, viewportTop: viewportTop)
        if animated && !reduceMotion {
            withAnimation(.timingCurve(0.22, 0.82, 0.22, 1, duration: 0.45)) {
                scrollOffset = target
            }
        } else {
            scrollOffset = target
        }
        hasAligned = true
    }

    private func rubberCompress(_ over: CGFloat, _ limit: CGFloat) -> CGFloat {
        limit * (1 - exp(-over / limit))
    }

    private func pushOverscroll(_ currentVisualOver: CGFloat, _ delta: CGFloat, _ limit: CGFloat) -> CGFloat {
        let l = limit
        let v = min(max(currentVisualOver, 0), l - 0.05)
        let raw = -l * log(max(1e-5, 1 - v / l))
        let next = l * (1 - exp(-(raw + max(0, delta)) / l))
        return min(max(next, 0), l - 0.05)
    }

    private func scrollWithOverscroll(
        current: CGFloat,
        delta: CGFloat,
        viewportHeight: CGFloat,
        viewportTop: CGFloat
    ) -> CGFloat {
        let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
        var p = current
        if delta > 0 {
            if p >= bounds.max {
                p = bounds.max + pushOverscroll(p - bounds.max, delta, maxTopOverscroll)
            } else {
                p += delta
                if p > bounds.max { p = bounds.max + rubberCompress(p - bounds.max, maxTopOverscroll) }
            }
        } else if delta < 0 {
            if p <= bounds.min {
                p = bounds.min - pushOverscroll(bounds.min - p, -delta, maxBottomOverscroll)
            } else {
                p += delta
                if p < bounds.min { p = bounds.min - rubberCompress(bounds.min - p, maxBottomOverscroll) }
            }
        }
        return p
    }

    private func showIndicator() {
        indicatorTask?.cancel()
        indicatorVisible = true
    }

    private func scheduleIndicatorHide() {
        indicatorTask?.cancel()
        indicatorTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled else { return }
            indicatorVisible = false
        }
    }

    var body: some View {
        GeometryReader { geo in
            let viewportHeight = geo.size.height
            let viewportTop = max(0, geo.frame(in: .global).minY - pagePull)
            let contentWidth = max(1, geo.size.width - 42)
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(doc.events.enumerated()), id: \.offset) { index, event in
                            rowView(index: index, event: event, contentWidth: contentWidth)
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: RowHeightKey.self,
                                            value: [index: proxy.size.height]
                                        )
                                    }
                                )
                        }
                        creditsView
                    }
                    .padding(.horizontal, 21)
                    .padding(.top, contentTopPadding)
                    .padding(.bottom, 420)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .offset(y: scrollOffset)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.78),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }

                if indicatorVisible {
                    scrollIndicator(viewportHeight: viewportHeight, viewportTop: viewportTop)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.trailing, 4)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .clipped()
            .gesture(dragGesture(viewportHeight: viewportHeight, viewportTop: viewportTop))
            .simultaneousGesture(TapGesture().onEnded { onTap() })
            .onPreferenceChange(RowHeightKey.self) { newHeights in
                guard newHeights != heights else { return }
                heights = newHeights
                if isFollowing, hasAligned || !heights.isEmpty {
                    align(
                        to: anchorIndex,
                        viewportHeight: viewportHeight,
                        viewportTop: viewportTop,
                        animated: hasAligned && !reduceMotion
                    )
                }
            }
            .onChange(of: activeIndex) { _, _ in
                if isFollowing {
                    align(
                        to: anchorIndex,
                        viewportHeight: viewportHeight,
                        viewportTop: viewportTop,
                        animated: hasAligned && !reduceMotion
                    )
                }
            }
            .onChange(of: autoReturnToken) { _, _ in
                if isFollowing {
                    align(
                        to: anchorIndex,
                        viewportHeight: viewportHeight,
                        viewportTop: viewportTop,
                        animated: hasAligned && !reduceMotion
                    )
                }
            }
            .onChange(of: screenHeight) { _, _ in
                if isFollowing, hasAligned {
                    align(
                        to: anchorIndex,
                        viewportHeight: viewportHeight,
                        viewportTop: viewportTop,
                        animated: false
                    )
                }
            }
            .onAppear {
                if !hasAligned { align(to: anchorIndex, viewportHeight: viewportHeight, viewportTop: viewportTop, animated: false) }
            }
            .onDisappear {
                indicatorTask?.cancel()
                momentumTask?.cancel()
            }
        }
    }

    @ViewBuilder
    private func rowView(index: Int, event: LRCLine, contentWidth: CGFloat) -> some View {
        if event.kind == .instrumental {
            // Keep the dots view in the hierarchy (collapsed when inactive)
            // instead of switching EmptyView <-> LyricsDotsRow; that keeps
            // row-height measurement stable so dots reliably appear and get
            // aligned when the instrumental block becomes active.
            let isActive = index == activeIndex
            let nextLineStart: Int? = doc.events[(index + 1)...].first(where: { $0.kind == .line })?.timeMs
            LyricsDotsRow(
                event: event,
                nextLineStartMs: nextLineStart,
                nowMs: nowMs,
                reduceMotion: reduceMotion
            )
            .opacity(isActive ? 1 : 0)
            .frame(height: isActive ? nil : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(false)
        } else {
            let isActive = index == activeIndex
            let isPast = activeIndex.map { index < $0 } ?? false
            let distance = abs(contentY(of: index) - contentY(of: anchorIndex))
            let blur: CGFloat = (blurEnabled && !isActive)
                ? LyricStyle.lineBlurRadius(distancePx: distance)
                : 0
            LyricsRowView(
                event: event,
                isActive: isActive,
                isPast: isPast,
                pos: pos,
                nowMs: nowMs,
                wordByWord: readOnlyWordByWord,
                blurRadius: blur,
                contentWidth: contentWidth,
                reduceMotion: reduceMotion
            )
        }
    }

    private var creditsView: some View {
        Group {
            if !doc.writers.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Written by")
                        .font(.system(size: LyricStyle.lyricSize * 0.38, weight: .bold))
                        .tracking(LyricStyle.lyricSize * 0.38 * 0.09)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.white.opacity(0.38))
                    Text(doc.writers.joined(separator: " · "))
                        .font(.system(size: LyricStyle.lyricSize * 0.52, weight: .semibold))
                        .tracking(-LyricStyle.lyricSize * 0.52 * 0.01)
                        .lineSpacing(LyricStyle.lyricSize * 0.52 * 0.3)
                        .foregroundStyle(Color.white.opacity(0.76))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, LyricStyle.lineGap / 2 + 10)
                .padding(.bottom, 26)
                .padding(.horizontal, 21)
            }
        }
    }

    private func scrollIndicator(viewportHeight: CGFloat, viewportTop: CGFloat) -> some View {
        let pad: CGFloat = 10
        let trackH = max(40, viewportHeight - pad * 2)
        let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
        let range = max(0, bounds.max - bounds.min)
        let normalH = min(max(trackH * (viewportHeight / (viewportHeight + range)), 32), trackH * 0.58)
        let minH = min(normalH, 16)
        var top: CGFloat = 0
        var h = normalH
        if range > 0 {
            if scrollOffset > bounds.max {
                let t = min(1, max(0, (scrollOffset - bounds.max) / maxTopOverscroll))
                h = normalH + (minH - normalH) * t
                top = 0
            } else if scrollOffset < bounds.min {
                let t = min(1, max(0, (bounds.min - scrollOffset) / maxBottomOverscroll))
                h = normalH + (minH - normalH) * t
                top = trackH - h
            } else {
                let frac = min(1, max(0, (bounds.max - scrollOffset) / range))
                top = (trackH - normalH) * frac
            }
        }
        return Capsule()
            .fill(Color.white.opacity(0.58))
            .frame(width: 3, height: max(4, h))
            .offset(y: pad + top)
            .shadow(color: .black.opacity(0.28), radius: 2.5)
    }

    private func dragGesture(viewportHeight: CGFloat, viewportTop: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !dragActive {
                    dragActive = true
                    dragMode = .none
                    dragStartTime = Date()
                    lastTranslation = 0
                    lastMoveTime = Date()
                    velocity = 0
                    pullStartTranslation = 0
                    momentumTask?.cancel()
                    momentumTask = nil
                }
                let dx = value.translation.width
                let dy = value.translation.height
                if dragMode == .none {
                    if abs(dx) < 10 && abs(dy) < 10 { return }
                    if abs(dx) > abs(dy) && abs(dy) < 14 {
                        dragMode = .ignore
                        return
                    }
                    let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
                    if dy > 0 && scrollOffset >= bounds.max - 0.5 {
                        // Already at the first line: dragging down pulls the
                        // whole lyrics page down (sheet style) instead of
                        // rubber-banding the content.
                        dragMode = .pull
                        pullStartTranslation = dy
                        pagePull = 0
                        isFollowing = false
                        onScrollBegan()
                    } else {
                        dragMode = .scroll
                        isFollowing = false
                        onScrollBegan()
                        showIndicator()
                        lastTranslation = dy
                        lastMoveTime = Date()
                        velocity = 0
                    }
                }
                switch dragMode {
                case .scroll:
                    let delta = dy - lastTranslation
                    let now = Date()
                    let dtMs = now.timeIntervalSince(lastMoveTime) * 1000
                    if dtMs > 0, delta != 0 {
                        let inst = delta / CGFloat(dtMs)
                        velocity = velocity * 0.6 + inst * 0.4
                    }
                    lastTranslation = dy
                    lastMoveTime = now
                    if delta != 0 {
                        let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
                        if delta > 0 && scrollOffset + delta >= bounds.max {
                            // Reached the first line mid-drag: hand off to the
                            // whole-page pull without a discontinuity.
                            scrollOffset = bounds.max
                            dragMode = .pull
                            pullStartTranslation = dy
                            pagePull = 0
                        } else {
                            scrollOffset = scrollWithOverscroll(
                                current: scrollOffset,
                                delta: delta,
                                viewportHeight: viewportHeight,
                                viewportTop: viewportTop
                            )
                        }
                    }
                case .pull:
                    if reduceMotion {
                        pagePull = 0
                    } else {
                        pagePull = min(max(0, dy - pullStartTranslation), 520)
                    }
                case .none, .ignore:
                    break
                }
            }
            .onEnded { value in
                guard dragActive else { return }
                let mode = dragMode
                let totalDy = value.translation.height
                let staleMs = Date().timeIntervalSince(lastMoveTime) * 1000
                let effectiveVelocity: CGFloat = staleMs > 90 ? 0 : velocity
                dragActive = false
                dragMode = .none
                lastTranslation = 0
                switch mode {
                case .scroll:
                    let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
                    let clamped = min(max(scrollOffset, bounds.min), bounds.max)
                    scheduleIndicatorHide()
                    let shouldFling = abs(totalDy) >= flingMinDistance
                        && abs(effectiveVelocity) >= flingMinSpeed
                    if abs(clamped - scrollOffset) > 0.5 {
                        if reduceMotion {
                            scrollOffset = clamped
                        } else {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                scrollOffset = clamped
                            }
                        }
                        if shouldFling { onFlingEnded() }
                    } else if shouldFling {
                        onFlingEnded()
                        startMomentum(
                            velocity: effectiveVelocity,
                            viewportHeight: viewportHeight,
                            viewportTop: viewportTop
                        )
                    } else {
                        onSlowDragEnded()
                    }
                case .pull:
                    let predicted = value.predictedEndTranslation.height - pullStartTranslation
                    if pagePull > pageDismissDistance || predicted > 260
                        || (effectiveVelocity > 0.8 && pagePull > 48) {
                        onPullDismiss()
                    } else {
                        if reduceMotion {
                            pagePull = 0
                        } else {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                pagePull = 0
                            }
                        }
                        onFlingEnded()
                    }
                case .ignore, .none:
                    break
                }
            }
    }

    /// UIScrollView-style inertial glide after the finger lifts: velocity
    /// decays exponentially (0.998 per ms) and the view bounces softly if it
    /// reaches either end of the lyric range.
    private func startMomentum(
        velocity initialVelocity: CGFloat,
        viewportHeight: CGFloat,
        viewportTop: CGFloat
    ) {
        momentumTask?.cancel()
        guard !reduceMotion, abs(initialVelocity) > 0.001 else { return }
        momentumTask = Task { @MainActor in
            var v = initialVelocity
            var last = Date()
            var position = scrollOffset
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000)
                if Task.isCancelled { return }
                let now = Date()
                let dt = min(0.05, max(0.001, now.timeIntervalSince(last)))
                last = now
                v *= CGFloat(pow(0.998, Double(dt * 1000)))
                position += v * CGFloat(dt * 1000)
                let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
                if position >= bounds.max {
                    scrollOffset = bounds.max + min(28, abs(v) * 40)
                    break
                }
                if position <= bounds.min {
                    scrollOffset = bounds.min - min(maxBottomOverscroll, abs(v) * 90)
                    break
                }
                scrollOffset = position
                if abs(v) < 0.02 { break }
            }
            guard !Task.isCancelled else { return }
            let bounds = scrollBounds(viewportHeight: viewportHeight, viewportTop: viewportTop)
            let clamped = min(max(scrollOffset, bounds.min), bounds.max)
            if abs(clamped - scrollOffset) > 0.5 {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                    scrollOffset = clamped
                }
            }
            scheduleIndicatorHide()
        }
    }

}

// MARK: - Lyric row

private struct LyricsRowView: View {
    let event: LRCLine
    let isActive: Bool
    let isPast: Bool
    let pos: LyricsPosition
    let nowMs: Double
    let wordByWord: Bool
    let blurRadius: CGFloat
    let contentWidth: CGFloat
    let reduceMotion: Bool

    @State private var mainHeight: CGFloat = 0

    private var side: LyricSide { event.side }
    private var flowAlignment: LyricFlowAlignment { side == .right ? .trailing : .leading }
    private var mainColor: Color {
        if isActive { return .white }
        return isPast ? Color.white.opacity(0.96) : Color.white.opacity(0.42)
    }
    private var duetCapped: Bool { side == .right || event.duet }
    private var capWidth: CGFloat {
        contentWidth * (duetCapped ? LyricStyle.duetCapFull : 1)
    }
    private var mainFont: Font { .system(size: LyricStyle.lyricSize, weight: .bold) }
    private var bgFont: Font { .system(size: LyricStyle.bgFontSize(for: LyricStyle.lyricSize), weight: .bold) }
    private var isSingleRow: Bool {
        mainHeight <= LyricStyle.lyricSize * 1.6
    }

    var body: some View {
        VStack(alignment: side == .right ? .trailing : .leading, spacing: 0) {
            mainView
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: MainHeightKey.self, value: proxy.size.height)
                    }
                )
                .onPreferenceChange(MainHeightKey.self) { value in
                    if abs(value - mainHeight) > 0.5 { mainHeight = value }
                }
                .scaleEffect(
                    isActive ? LyricStyle.lyricActiveScale : 1,
                    anchor: side == .right ? .trailing : .leading
                )
            if let bg = event.background {
                backgroundView(bg)
                    .scaleEffect(isActive ? LyricStyle.lyricActiveScale : 1, anchor: .trailing)
                    .padding(.top, isSingleRow ? 12 : 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: side == .right ? .trailing : .leading)
        .padding(.vertical, LyricStyle.lineGap / 2)
        .blur(radius: blurRadius)
        .animation(.easeInOut(duration: LyricStyle.blurTransitionSeconds), value: blurRadius)
    }

    @ViewBuilder
    private var mainView: some View {
        let alignment: Alignment = side == .right ? .trailing : .leading
        let textAlignment: TextAlignment = side == .right ? .trailing : .leading
        if isActive, wordByWord, !pos.wordTimings.isEmpty {
            KaraokeWordFlowView(
                words: pos.wordTimings,
                playbackMs: nowMs,
                fontSize: LyricStyle.lyricSize,
                fontWeight: .bold,
                baseColor: Color.white.opacity(0.48),
                fillColor: .white,
                wordByWord: true,
                liftEnabled: !reduceMotion,
                alignment: flowAlignment,
                lineSpacing: LyricStyle.lyricSize * 0.07,
                maxLines: nil
            )
            .frame(width: capWidth, alignment: alignment)
        } else if isActive {
            Text(event.text)
                .font(mainFont)
                .foregroundStyle(.white)
                .multilineTextAlignment(textAlignment)
                .lineSpacing(LyricStyle.lyricSize * 0.07)
                .frame(width: capWidth, alignment: alignment)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(event.text)
                .font(mainFont)
                .foregroundStyle(mainColor)
                .multilineTextAlignment(textAlignment)
                .lineSpacing(LyricStyle.lyricSize * 0.07)
                .frame(width: capWidth, alignment: alignment)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func backgroundView(_ bg: LyricBackground) -> some View {
        let bgWidth = max(1, capWidth - 15)
        let alignment: Alignment = .trailing
        let textAlignment: TextAlignment = .trailing
        let bgColor: Color = isActive
            ? Color.white.opacity(wordByWord ? 0.48 : 0.55)
            : (isPast ? Color.white.opacity(0.86) : Color.white.opacity(0.42))
        Group {
            if isActive, wordByWord, !pos.backgroundWordTimings.isEmpty {
                KaraokeWordFlowView(
                    words: pos.backgroundWordTimings,
                    playbackMs: nowMs,
                    fontSize: LyricStyle.bgFontSize(for: LyricStyle.lyricSize),
                    fontWeight: .bold,
                    baseColor: Color.white.opacity(0.48),
                    fillColor: .white,
                    wordByWord: true,
                    liftEnabled: !reduceMotion,
                    alignment: .trailing,
                    lineSpacing: LyricStyle.bgFontSize(for: LyricStyle.lyricSize) * 0.07,
                    maxLines: nil
                )
                .frame(width: bgWidth, alignment: alignment)
            } else {
                Text(bg.text)
                    .font(bgFont)
                    .foregroundStyle(bgColor)
                    .multilineTextAlignment(textAlignment)
                    .lineSpacing(LyricStyle.bgFontSize(for: LyricStyle.lyricSize) * 0.07)
                    .frame(width: bgWidth, alignment: alignment)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.trailing, 15)
    }
}

// MARK: - Instrumental dots row

private struct LyricsDotsRow: View {
    let event: LRCLine
    let nextLineStartMs: Int?
    let nowMs: Double
    let reduceMotion: Bool

    var body: some View {
        let syncEnd: Double = Double(
            (nextLineStartMs.map { $0 >= event.timeMs ? $0 : nil } ?? event.endMs)
                ?? (event.timeMs + LyricStyle.minInstrumentalGapMs)
        )
        let start = Double(event.timeMs)
        let overall = reduceMotion
            ? 1
            : min(1, max(0, (nowMs - start) / max(0.001, syncEnd - start)))
        let state = LyricStyle.dotState(
            playbackMs: nowMs,
            startMs: start,
            endMs: syncEnd,
            nextLineStartMs: nextLineStartMs.map(Double.init),
            shape: .pulse22,
            reduceMotion: reduceMotion,
            dropSeconds: LyricStyle.dotDropSeconds
        )
        DotsView(
            dotSize: LyricStyle.fullDotSize,
            lit: (0..<3).map { LyricStyle.dotLit(progress: overall, index: $0) },
            baseOpacity: 0.30,
            fillColor: .white,
            scale: CGFloat(state.scale),
            opacity: state.opacity
        )
        .padding(.vertical, LyricStyle.lyricSize * 0.35)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, LyricStyle.lyricSize * 0.45)
    }
}

// MARK: - Display-only playback chrome

private struct LyricsControlsOverlay: View {
    let visible: Bool
    let trackMs: Int
    let durationMs: Int
    let isPlaying: Bool
    let reduceMotion: Bool

    var body: some View {
        let progress = durationMs > 0
            ? min(1, max(0, Double(trackMs) / Double(durationMs)))
            : 0
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.24))
                        Capsule().fill(Color.white.opacity(0.95))
                            .frame(width: geo.size.width * CGFloat(progress))
                    }
                }
                .frame(height: 5)
                .padding(.horizontal, 2)
                .accessibilityElement()
                .accessibilityLabel("Playback progress")
                .accessibilityValue("\(LyricStyle.clock(trackMs)) of \(LyricStyle.clock(durationMs))")

                HStack {
                    Text(LyricStyle.clock(trackMs))
                    Spacer()
                    Text(LyricStyle.clock(durationMs))
                }
                .font(.system(size: LyricStyle.timeFontSize))
                .foregroundStyle(Color.white.opacity(0.68))
                .monospacedDigit()
                .padding(.top, 6)
                .padding(.horizontal, 2)
            }
            HStack(spacing: 40) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 25))
                    .frame(width: 46, height: 46)
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 33))
                    .frame(width: 58, height: 58)
                Image(systemName: "forward.fill")
                    .font(.system(size: 25))
                    .frame(width: 46, height: 46)
            }
            .foregroundStyle(.white)
            .padding(.top, 4)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.58), location: 0.42),
                    .init(color: .black.opacity(0.82), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
        .opacity(visible ? 1 : 0)
        .offset(y: visible ? 0 : 20)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: visible)
        .allowsHitTesting(false)
        .accessibilityHidden(!visible)
    }
}

// MARK: - Song Timing sheet

private struct TimingSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool

    private var doc: LyricsDocument? {
        if case .synced(let doc) = model.lyricsState { return doc }
        return nil
    }

    private var originText: String { model.usingImportedLyrics ? "Imported" : "LRCLIB" }
    private var sourceLine: String {
        guard let doc else {
            switch model.lyricsState {
            case .plain: return "\(originText) · TXT · Plain text"
            case .instrumental: return "\(originText) · Instrumental"
            default: return "\(originText) · No timed lyrics"
            }
        }
        let total = doc.lines.count
        let real = doc.realWordLineCount
        let detail = total == 0 || real == 0 ? "Line timing" : (real == total ? "Word timing" : "Mixed timing")
        return "\(originText) · \(doc.format.displayName) · \(detail)"
    }

    private var effectiveLine: String {
        var parts = "Global \(LyricStyle.signedSeconds(model.lyricOffsetMs))"
        parts += " + Song \(LyricStyle.signedSeconds(model.songOffsetMs))"
        if model.carPlayConnected {
            parts += " + CarPlay \(LyricStyle.signedSeconds(model.carPlayOffsetMs))"
        }
        parts += " = \(LyricStyle.signedSeconds(model.effectiveOffsetMs))"
        return parts
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.58)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(alignment: .leading, spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 34, height: 4)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 10)

                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Song Timing")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                        Text("\(model.nowPlaying?.title ?? "Nothing playing") — \(model.nowPlaying?.artist ?? "")")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 10)
                    Button {
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }

                Text(LyricStyle.signedSeconds(model.songOffsetMs))
                    .font(.system(size: 32, weight: .heavy))
                    .tracking(-1.28)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.top, 12)

                Text("This song only. Added to the global lyrics delay.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .padding(.top, 2)

                HStack(spacing: 5) {
                    stepButton("−0.5 s", delta: -500)
                    stepButton("−0.1 s", delta: -100)
                    stepButton("Reset", delta: nil, reset: true)
                    stepButton("+0.1 s", delta: 100)
                    stepButton("+0.5 s", delta: 500)
                }
                .padding(.top, 13)
                .padding(.bottom, 11)

                Slider(
                    value: Binding(
                        get: { Double(model.songOffsetMs) / 1000 },
                        set: { model.setSongOffsetMs(Int(($0 * 1000).rounded())) }
                    ),
                    in: -3...3,
                    step: 0.1
                )
                .tint(Night.softViolet)
                .padding(.bottom, 10)

                VStack(alignment: .leading, spacing: 7) {
                    metaLine("Effective delay", effectiveLine)
                    metaLine("Source", sourceLine)
                }
                .padding(11)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                }

                HStack(alignment: .center) {
                    Text("Positive values show\nlyrics later.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .lineSpacing(1)
                    Spacer()
                    Button {
                        close()
                    } label: {
                        Text("Done")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 33)
                            .background(
                                LinearGradient(
                                    colors: [Color(dvHex: 0x6D4AE6), Color(dvHex: 0x9B7CF8)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    stops: [
                        .init(color: Color(dvHex: 0x1A1836), location: 0),
                        .init(color: Color(dvHex: 0x111027), location: 0.68),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 26, bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0, topTrailingRadius: 26,
                    style: .continuous
                )
            )
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1)
            }
            .shadow(color: .black.opacity(0.48), radius: 25, y: -12)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.18)) {
            isPresented = false
        }
    }

    private func stepButton(_ title: String, delta: Int?, reset: Bool = false) -> some View {
        Button {
            if reset {
                model.setSongOffsetMs(0)
            } else if let delta {
                model.setSongOffsetMs(model.songOffsetMs + delta)
            }
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(reset ? Color(dvHex: 0xDDD6FE) : Color.white.opacity(0.9))
                .frame(maxWidth: .infinity)
                .frame(height: 33)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
    }

    private func metaLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.white.opacity(0.42))
                .fixedSize()
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
    }
}
