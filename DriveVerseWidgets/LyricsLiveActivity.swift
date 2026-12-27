#if canImport(ActivityKit) && canImport(WidgetKit)
import WidgetKit
import SwiftUI
import ActivityKit

/// Matches the app's soft violet (#A78BFA) instead of the system blue tint.
private let softViolet = Color(red: 0xA7 / 255, green: 0x8B / 255, blue: 0xFA / 255)
/// Lab runner-up / instrumental dot violet (#C4B5FD).
private let softViolet2 = Color(red: 0xC4 / 255, green: 0xB5 / 255, blue: 0xFD / 255)

@main
struct DriveVerseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivity()
    }
}

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsAttributes.self) { context in
            // Lock screen — on iOS 26 this same presentation is shown on the
            // CarPlay screen, so it stays high-contrast and sparse.
            LockScreenLyricsView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    ExpandedIslandLyricsView(state: context.state)
                }
            } compactLeading: {
                CompactCrawlView(state: context.state)
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "music.note" : "pause.fill")
                    .foregroundStyle(softViolet)
            } minimal: {
                Image(systemName: "music.note")
                    .foregroundStyle(softViolet)
            }
        }
        // CarPlay (and the Watch Smart Stack) render the .small family;
        // without this opt-in they fall back to the compact Dynamic Island
        // views, which truncate the lyric to one short marquee.
        .supplementalActivityFamilies([.small])
    }
}

// MARK: - Shared Live Activity lyric rows

private enum RoloVariant {
    case expanded
    case lock

    var fontSize: CGFloat { self == .expanded ? LyricStyle.islandSize : LyricStyle.lockSize }
    var lineHeight: CGFloat { self == .expanded ? LyricStyle.islandLineHeight : LyricStyle.lockLineHeight }
    var gap: CGFloat { self == .expanded ? LyricStyle.expandedGap : LyricStyle.lockGap }
    var viewportHeight: CGFloat {
        let row = fontSize * lineHeight
        return row * 2 + gap + row * 0.5
    }
}

private struct RoloLyricsViewport: View {
    let state: LyricsAttributes.ContentState
    let variant: RoloVariant

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let forward = state.lineDirection >= 0
        let insertion: AnyTransition = .move(edge: forward ? .bottom : .top)
        let removal: AnyTransition = .move(edge: forward ? .top : .bottom)
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: variant.gap) {
                    activeRow(width: geo.size.width)
                    runnerUpRow(width: geo.size.width)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(state.lineIndex ?? -1)
            .transition(
                reduceMotion
                    ? .identity
                    : .asymmetric(insertion: insertion, removal: removal)
            )
        }
        .frame(maxWidth: .infinity, minHeight: variant.viewportHeight, maxHeight: variant.viewportHeight, alignment: .topLeading)
        .clipped()
        .animation(
            reduceMotion
                ? nil
                : .timingCurve(0.22, 0.82, 0.22, 1, duration: LyricStyle.rolodexSeconds),
            value: state.lineIndex
        )
    }

    @ViewBuilder
    private func activeRow(width: CGFloat) -> some View {
        let size = variant.fontSize
        let capWidth = width * ((state.currentLineRight || state.currentDuet) ? LyricStyle.liveActivityDuetCap : 1)
        let align: Alignment = state.currentLineRight ? .trailing : .leading
        let textAlign: TextAlignment = state.currentLineRight ? .trailing : .leading
        if state.isInstrumental {
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: LyricStyle.liveActivityDotSize * LyricStyle.dotInactiveScale) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(softViolet2.opacity(0.72))
                            .frame(width: LyricStyle.liveActivityDotSize, height: LyricStyle.liveActivityDotSize)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: size * variant.lineHeight, maxHeight: size * variant.lineHeight)
        } else {
            VStack(alignment: state.currentLineRight ? .trailing : .leading, spacing: 0) {
                Text(state.currentLine)
                    .font(.system(size: size, weight: .bold))
                    .tracking(-size * 0.01)
                    .lineSpacing(size * max(0, variant.lineHeight - 1.19))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(textAlign)
                    .lineLimit(2)
                    .frame(width: capWidth, alignment: align)
                    .fixedSize(horizontal: false, vertical: true)
                if let bg = state.backgroundText, !bg.isEmpty {
                    Text(bg)
                        .font(.system(size: size * LyricStyle.liveActivityBgScale, weight: .semibold))
                        .foregroundStyle(softViolet2.opacity(0.82))
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1)
                        .frame(width: capWidth, alignment: .trailing)
                        .padding(.trailing, 8)
                        .padding(.top, 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: align)
        }
    }

    @ViewBuilder
    private func runnerUpRow(width: CGFloat) -> some View {
        if !state.nextLine.isEmpty {
            let size = variant.fontSize
            let capWidth = width * ((state.nextLineRight || state.nextLineDuet) ? LyricStyle.liveActivityDuetCap : 1)
            let align: Alignment = state.nextLineRight ? .trailing : .leading
            let textAlign: TextAlignment = state.nextLineRight ? .trailing : .leading
            Text(state.nextLine)
                .font(.system(size: size, weight: .bold))
                .tracking(-size * 0.01)
                .lineSpacing(size * max(0, variant.lineHeight - 1.19))
                .foregroundStyle(Color.white.opacity(0.46))
                .multilineTextAlignment(textAlign)
                .lineLimit(1)
                .frame(width: capWidth, alignment: align)
                .frame(maxWidth: .infinity, alignment: align)
        }
    }
}

// MARK: - Expanded Dynamic Island

private struct ExpandedIslandLyricsView: View {
    let state: LyricsAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoloLyricsViewport(state: state, variant: .expanded)
            // Seek bar 10 px below the fixed viewport; display-only in 1.3.0.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22))
                    Capsule().fill(Color.white.opacity(0.88))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, state.progress))))
                }
            }
            .frame(height: 3)
            .padding(.top, LyricStyle.expandedSeekGap)
            .accessibilityHidden(true)

            // Transport row 9 px below the seek bar; no app icon in expanded.
            HStack(spacing: 26) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 30, height: 30)
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 21, weight: .bold))
                    .frame(width: 38, height: 38)
                Image(systemName: "forward.fill")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 30, height: 30)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.top, LyricStyle.expandedTransportGap)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }
}

// MARK: - Compact leading horizontal crawl

private struct CompactCrawlView: View {
    let state: LyricsAttributes.ContentState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let wingWidth: CGFloat = 72

    var body: some View {
        let line = state.compactLine.isEmpty ? state.currentLine : state.compactLine
        let fontSize = LyricStyle.compactSize
        let charWidth = fontSize * 0.56
        let lineWidth = max(1, CGFloat(line.count) * charWidth)
        let maxOffset = max(0, lineWidth - wingWidth)
        let hasOverflow = maxOffset > 0.5
        let offset = crawlOffset(
            maxOffset: maxOffset, lineWidth: lineWidth, hasOverflow: hasOverflow
        )
        let text = Text(line)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .offset(x: -offset)
            .frame(width: wingWidth, height: 14, alignment: .leading)
            .clipped()

        Group {
            if hasOverflow {
                text.mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.04),
                            .init(color: .black, location: 0.96),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .leading, endPoint: .trailing
                    )
                }
            } else {
                text
            }
        }
        .frame(width: wingWidth, height: 14, alignment: .leading)
        .animation(
            reduceMotion ? nil : .linear(duration: 0.45),
            value: state.compactActiveWordIndex
        )
        .animation(
            reduceMotion ? nil : .linear(duration: 0.45),
            value: state.compactLineProgress
        )
    }

    private func crawlOffset(maxOffset: CGFloat, lineWidth: CGFloat, hasOverflow: Bool) -> CGFloat {
        guard hasOverflow, !reduceMotion, state.compactHasWords else { return 0 }
        let starts = state.compactWordStarts
        let ends = state.compactWordEnds
        guard !starts.isEmpty else { return 0 }
        let focusX = wingWidth * LyricStyle.compactFocusRatio
        let active = min(max(state.compactActiveWordIndex ?? 0, 0), starts.count - 1)

        func offsetFor(_ index: Int) -> CGFloat {
            guard index < starts.count else { return maxOffset }
            return min(max(CGFloat(starts[index]) * lineWidth - focusX, 0), maxOffset)
        }
        let offStart = offsetFor(active)
        let offEnd = offsetFor(active + 1)
        let focusOffset = offStart + (offEnd - offStart) * CGFloat(state.compactWordProgress)
        let linearOffset = CGFloat(min(1, max(0, state.compactLineProgress))) * maxOffset
        var offset = min(focusOffset, linearOffset)
        if active < ends.count {
            let minVisible = max(0, CGFloat(ends[active]) * lineWidth - (wingWidth - 6))
            offset = max(offset, minVisible)
        }
        return min(max(offset, 0), maxOffset)
    }
}

// MARK: - Lock screen / CarPlay small

struct LockScreenLyricsView: View {
    let context: ActivityViewContext<LyricsAttributes>
    @Environment(\.activityFamily) private var family
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if family == .small {
                smallBody
            } else {
                mediumBody
            }
        }
        .activityBackgroundTint(Color.black.opacity(0.75))
        .activitySystemActionForegroundColor(.white)
    }

    /// CarPlay tile / Watch Smart Stack: no room for meta chrome — the
    /// lyric IS the content. Two rows, high contrast, calm fade.
    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(currentDisplayLine)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)

            Text(context.state.nextLine)
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
                .id(context.state.nextLine)
                .transition(.opacity)
        }
        .padding(10)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: context.state.currentLine)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: context.state.nextLine)
    }

    private var mediumBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("♪")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.white.opacity(0.46))
                Text(context.state.artist.isEmpty
                     ? context.state.title
                     : "\(context.state.title) — \(context.state.artist)")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.80))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !context.state.sourceName.isEmpty {
                    Text(context.state.sourceName)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.70))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
            }
            .padding(.bottom, 9)

            RoloLyricsViewport(state: context.state, variant: .lock)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(Color.white.opacity(0.85))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, context.state.progress))))
                }
            }
            .frame(height: 3)
            .padding(.top, 10)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
    }

    private var currentDisplayLine: String {
        if context.state.isInstrumental { return "• • •" }
        return context.state.currentLine
    }
}
#endif
