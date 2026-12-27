import SwiftUI

/// The now-playing hero: artwork-tinted card with the unified Home lyric wheel,
/// display-only transport and a tap anywhere to open full lyrics.
struct HeroCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showLyrics = false

    @ViewBuilder
    var body: some View {
#if os(iOS)
        Button {
            showLyrics = true
        } label: {
            cardLabel
        }
        .buttonStyle(.plain)
        // Full-screen cover (instead of a push) with a clear background so the
        // lyrics sheet can be pulled down like Apple Music, revealing Home
        // underneath as the whole page follows the drag.
        .fullScreenCover(isPresented: $showLyrics) {
            LyricsScreen()
                .presentationBackground(.clear)
        }
#else
        NavigationLink {
            LyricsScreen()
        } label: {
            cardLabel
        }
        .buttonStyle(.plain)
#endif
    }

    private var cardLabel: some View {
        cardBody
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background {
                HeroCardBackdrop(palette: .placeholder)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            }
            .shadow(color: Color(dvHex: 0x130C37, opacity: 0.55), radius: 20, y: 18)
    }

    @ViewBuilder
    private var cardBody: some View {
        if let state = model.nowPlaying {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(heroBadgeText(state))
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.42)
                        .textCase(.uppercase)
                        .foregroundStyle(Color.white.opacity(0.86))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.22), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        }
                        .lineLimit(1)
                    Spacer()
                    PlayingIndicator(isPlaying: state.isPlaying)
                }
                .padding(.bottom, 12)

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title)
                            .font(.system(size: 20, weight: .heavy))
                            .tracking(-0.70)
                            .lineLimit(1)
                            .foregroundStyle(.white)
                        Text(state.artist)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                            .foregroundStyle(Color.white.opacity(0.70))
                    }
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    LyricArtworkView(palette: .placeholder, size: LyricStyle.homeArtworkSize, cornerRadius: 12)
                }
                .padding(.bottom, 12)

                HomeLiveSection(state: state, reduceMotion: reduceMotion)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "music.note")
                        .font(.title3)
                        .foregroundStyle(.white)
                    Spacer()
                    PlayingIndicator(isPlaying: false)
                }
                Text("Nothing playing")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(.white)
                Text("Start a song in Apple Music or Spotify — DriveVerse picks it up automatically.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
    }

    private func heroBadgeText(_ state: NowPlayingState) -> String {
        if case .synced(let doc) = model.lyricsState { return doc.timingLabel }
        if case .plain = model.lyricsState { return "TXT" }
        if case .instrumental = model.lyricsState { return "Instrumental" }
        return state.source.displayName
    }
}

private struct HomeLiveSection: View {
    @EnvironmentObject private var model: AppModel
    let state: NowPlayingState
    let reduceMotion: Bool

    private var isPlaying: Bool { model.position?.isPlaying ?? state.isPlaying }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying)) { context in
            let durationMs = state.durationMs ?? 0
            let trackMs = model.trackMs(at: context.date) ?? 0
            let lyricMs = Double(model.playbackMs(at: context.date) ?? 0)
            VStack(alignment: .leading, spacing: 0) {
                lyricWheel(nowMs: lyricMs)
                    .frame(height: LyricStyle.homeViewportHeight, alignment: .top)
                    .clipped()
                progressSection(trackMs: trackMs, durationMs: durationMs)
                transportRow
                HStack {
                    Spacer()
                    Text("Full lyrics ›")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.82))
                }
                .padding(.top, 5)
            }
        }
    }

    @ViewBuilder
    private func lyricWheel(nowMs: Double) -> some View {
        switch model.lyricsState {
        case .idle:
            wheelMessage("Play a song and lyrics show up here")
        case .loading:
            wheelMessage("Finding lyrics…")
        case .plain:
            wheelMessage("Lyrics available (not synced)")
        case .instrumental:
            wheelMessage("Instrumental")
        case .notFound:
            wheelMessage("No lyrics found")
        case .failed:
            wheelMessage("Couldn't load lyrics")
        case .synced(let doc):
            let derived = SyncEngine.position(
                atMs: Int(nowMs),
                lines: doc.events,
                durationMs: state.durationMs ?? doc.durationMs,
                isPlaying: isPlaying,
                trackKey: model.currentSongKey
            )
            GeometryReader { geo in
                HomeLyricWheel(
                    doc: doc,
                    pos: derived,
                    nowMs: nowMs,
                    activeIndex: derived.lineIndex,
                    wordByWord: model.wordByWord,
                    reduceMotion: reduceMotion,
                    contentWidth: max(1, geo.size.width)
                )
            }
        }
    }

    private func wheelMessage(_ text: String) -> some View {
        VStack {
            Spacer(minLength: 0)
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.60))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func progressSection(trackMs: Int, durationMs: Int) -> some View {
        let ratio = durationMs > 0 ? min(1, max(0, Double(trackMs) / Double(durationMs))) : 0
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                Capsule().fill(Color.white.opacity(0.92))
                    .frame(width: geo.size.width * CGFloat(ratio))
            }
        }
        .frame(height: 4)
        .padding(.top, 14)
        .accessibilityElement()
        .accessibilityLabel("Playback progress")
        .accessibilityValue("\(LyricStyle.clock(trackMs)) of \(LyricStyle.clock(durationMs))")

        HStack {
            Text(LyricStyle.clock(trackMs))
            Spacer()
            Text(LyricStyle.clock(durationMs))
        }
        .font(.system(size: LyricStyle.homeTimeFontSize))
        .foregroundStyle(Color.white.opacity(0.62))
        .monospacedDigit()
        .padding(.top, 5)
    }

    private var transportRow: some View {
        HStack(spacing: 30) {
            Image(systemName: "backward.fill")
                .font(.system(size: 20))
                .frame(width: 38, height: 38)
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 26))
                .frame(width: 46, height: 46)
            Image(systemName: "forward.fill")
                .font(.system(size: 20))
                .frame(width: 38, height: 38)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Home unified lyric wheel

private struct HomeLyricWheel: View {
    let doc: LyricsDocument
    let pos: LyricsPosition
    let nowMs: Double
    let activeIndex: Int?
    let wordByWord: Bool
    let reduceMotion: Bool
    let contentWidth: CGFloat

    private var visibleIndices: [Int] {
        var indices: [Int] = []
        guard !doc.events.isEmpty else { return indices }
        if let activeIndex, activeIndex < doc.events.count {
            indices.append(activeIndex)
            var lineCount = 0
            var i = activeIndex + 1
            while i < doc.events.count && lineCount < LyricStyle.homePreviewPool {
                if doc.events[i].kind == .line {
                    indices.append(i)
                    lineCount += 1
                }
                i += 1
            }
        } else {
            // Before the first event: upcoming preview pool only.
            var lineCount = 0
            var i = 0
            while i < doc.events.count && lineCount < LyricStyle.homePreviewPool {
                if doc.events[i].kind == .line {
                    indices.append(i)
                    lineCount += 1
                }
                i += 1
            }
        }
        return indices
    }

    var body: some View {
        let indices = visibleIndices
        VStack(alignment: .leading, spacing: LyricStyle.homeGap) {
            ForEach(indices, id: \.self) { index in
                let event = doc.events[index]
                HomeWheelRow(
                    event: event,
                    eventIndex: index,
                    isActive: index == activeIndex,
                    pos: pos,
                    nowMs: nowMs,
                    wordByWord: wordByWord,
                    reduceMotion: reduceMotion,
                    contentWidth: contentWidth,
                    doc: doc
                )
                .transition(
                    reduceMotion
                        ? .identity
                        : .asymmetric(
                            insertion: .opacity,
                            removal: .offset(y: -LyricStyle.homeBaseSize * 1.2).combined(with: .opacity)
                        )
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(
            reduceMotion
                ? nil
                : .timingCurve(0.22, 0.82, 0.22, 1, duration: LyricStyle.homeWheelPushSeconds),
            value: activeIndex
        )
    }
}

private struct HomeWheelRow: View {
    let event: LRCLine
    let eventIndex: Int
    let isActive: Bool
    let pos: LyricsPosition
    let nowMs: Double
    let wordByWord: Bool
    let reduceMotion: Bool
    let contentWidth: CGFloat
    let doc: LyricsDocument

    private var side: LyricSide { event.side }
    private var flowAlignment: LyricFlowAlignment { side == .right ? .trailing : .leading }
    private var frameAlignment: Alignment { side == .right ? .trailing : .leading }
    private var textAlignment: TextAlignment { side == .right ? .trailing : .leading }
    private var capped: Bool { side == .right || event.duet }
    private var capWidth: CGFloat {
        contentWidth * (capped ? LyricStyle.homeDuetCap : 1)
    }
    private var scale: CGFloat { isActive ? 1 : LyricStyle.homePreviewScale }

    var body: some View {
        Group {
            if event.kind == .instrumental {
                if isActive {
                    instrumentalRow
                }
            } else {
                lineRow
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
    }

    private var lineRow: some View {
        VStack(alignment: side == .right ? .trailing : .leading, spacing: 0) {
            mainView
            if isActive, let bg = event.background {
                backgroundView(bg)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .scaleEffect(
            scale,
            anchor: side == .right ? .topTrailing : .topLeading
        )
    }

    @ViewBuilder
    private var mainView: some View {
        if isActive, wordByWord, !pos.wordTimings.isEmpty {
            KaraokeWordFlowView(
                words: pos.wordTimings,
                playbackMs: nowMs,
                fontSize: LyricStyle.homeBaseSize,
                fontWeight: .bold,
                baseColor: Color.white.opacity(0.45),
                fillColor: .white,
                wordByWord: true,
                liftEnabled: !reduceMotion,
                alignment: flowAlignment,
                lineSpacing: LyricStyle.homeBaseSize * 0.02,
                maxLines: 2
            )
            .frame(width: capWidth, alignment: frameAlignment)
        } else if isActive {
            Text(event.text)
                .font(.system(size: LyricStyle.homeBaseSize, weight: .bold))
                .tracking(-LyricStyle.homeBaseSize * 0.02)
                .foregroundStyle(.white)
                .multilineTextAlignment(textAlignment)
                .lineLimit(2)
                .lineSpacing(LyricStyle.homeBaseSize * 0.02)
                .frame(width: capWidth, alignment: frameAlignment)
        } else {
            Text(event.text)
                .font(.system(size: LyricStyle.homeBaseSize, weight: .bold))
                .tracking(-LyricStyle.homeBaseSize * 0.02)
                .foregroundStyle(Color.white.opacity(0.58))
                .multilineTextAlignment(textAlignment)
                .lineLimit(2)
                .lineSpacing(LyricStyle.homeBaseSize * 0.02)
                .frame(width: capWidth, alignment: frameAlignment)
        }
    }

    @ViewBuilder
    private func backgroundView(_ bg: LyricBackground) -> some View {
        let followRight = side == .right
        let align: Alignment = followRight ? .trailing : .leading
        let textAlign: TextAlignment = followRight ? .trailing : .leading
        let bgSize = LyricStyle.homeBaseSize * LyricStyle.bgScale
        let width = max(1, capWidth)
        Group {
            if wordByWord, !pos.backgroundWordTimings.isEmpty {
                KaraokeWordFlowView(
                    words: pos.backgroundWordTimings,
                    playbackMs: nowMs,
                    fontSize: bgSize,
                    fontWeight: .bold,
                    baseColor: Color.white.opacity(0.72),
                    fillColor: .white,
                    wordByWord: true,
                    liftEnabled: !reduceMotion,
                    alignment: followRight ? .trailing : .leading,
                    lineSpacing: bgSize * 0.02,
                    maxLines: 2
                )
                .frame(width: width, alignment: align)
            } else {
                Text(bg.text)
                    .font(.system(size: bgSize, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .multilineTextAlignment(textAlign)
                    .lineLimit(2)
                    .frame(width: width, alignment: align)
            }
        }
    }

    private var instrumentalRow: some View {
        let nextIndex = doc.events[(eventIndex + 1)...].firstIndex(where: { $0.kind == .line })
        let nextStart = nextIndex.map { doc.events[$0].timeMs }
        let syncEnd = Double(
            (nextStart.map { $0 >= event.timeMs ? $0 : nil } ?? event.endMs)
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
            nextLineStartMs: nextStart.map(Double.init),
            shape: .pulse22,
            reduceMotion: reduceMotion,
            dropSeconds: LyricStyle.dotDropSeconds
        )
        return DotsView(
            dotSize: LyricStyle.homeDotSize,
            lit: (0..<3).map { LyricStyle.dotLit(progress: overall, index: $0) },
            baseOpacity: 0.28,
            fillColor: .white,
            scale: CGFloat(state.scale),
            opacity: state.opacity
        )
        .padding(.top, LyricStyle.lyricSize * 0.5)
        .padding(.bottom, LyricStyle.lyricSize * 0.3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Three little equaliser bars: bouncing while audio plays, held still when
/// paused or whenever the system asks for less motion.
private struct PlayingIndicator: View {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animate = false

    private var moving: Bool { isPlaying && !reduceMotion }
    private let resting: [CGFloat] = [10, 6, 12]
    private let bouncing: [CGFloat] = [6, 12, 8]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(0.88))
                    .frame(width: 3, height: moving && animate ? bouncing[i] : resting[i])
            }
        }
        .frame(height: 14, alignment: .bottom)
        .accessibilityHidden(true)
        .onAppear { animate = true }
        .animation(moving ? .easeInOut(duration: 0.55).repeatForever(autoreverses: true) : nil,
                   value: animate)
        .animation(moving ? .easeInOut(duration: 0.55).repeatForever(autoreverses: true) : nil,
                   value: moving)
    }
}
