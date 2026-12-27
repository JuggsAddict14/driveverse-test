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
                // Use the bottom region (full width, below the sensor housing)
                // instead of .center: .center constrains height and was cutting
                // the transport row (play/pause) off on device.
                DynamicIslandExpandedRegion(.bottom) {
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
        switch self {
        case .expanded: return LyricStyle.expandedViewportHeight()
        case .lock: return LyricStyle.lockViewportHeight()
        }
    }
}

/// One row in the rolodex. `id` is the lyric's stable event index so the
/// runner-up row keeps its identity and physically rolls up into the active
/// slot (instead of the whole block being replaced via `.id(lineIndex)`).
private struct RoloRow: Identifiable {
    let id: Int
    let text: String
    let isInstrumental: Bool
    let isActive: Bool
    let isRight: Bool
    let isDuet: Bool
    let background: String?
}

private struct RoloLyricsViewport: View {
    let state: LyricsAttributes.ContentState
    let variant: RoloVariant

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rows: [RoloRow] {
        let activeIndex = state.lineIndex ?? -1
        var result: [RoloRow] = []
        if state.isInstrumental {
            result.append(RoloRow(
                id: activeIndex, text: "", isInstrumental: true, isActive: true,
                isRight: false, isDuet: false, background: nil
            ))
        } else {
            result.append(RoloRow(
                id: activeIndex, text: state.currentLine, isInstrumental: false, isActive: true,
                isRight: state.currentLineRight, isDuet: state.currentDuet,
                background: state.backgroundText
            ))
        }

        let maxUpcoming = variant == .expanded ? 1 : 4
        if !state.upcomingLines.isEmpty {
            for (offset, line) in state.upcomingLines.prefix(maxUpcoming).enumerated() {
                let id = line.index == activeIndex ? activeIndex + 1000 + offset : line.index
                result.append(RoloRow(
                    id: id, text: line.text, isInstrumental: false, isActive: false,
                    isRight: line.isRight, isDuet: line.isDuet, background: nil
                ))
            }
        } else if !state.nextLine.isEmpty {
            let raw = state.nextLineIndex ?? (activeIndex + 1)
            let id = raw == activeIndex ? activeIndex + 1000 : raw
            result.append(RoloRow(
                id: id, text: state.nextLine, isInstrumental: false, isActive: false,
                isRight: state.nextLineRight, isDuet: state.nextLineDuet, background: nil
            ))
        }
        return result
    }

    var body: some View {
        let forward = state.lineDirection >= 0
        let insertion: AnyTransition = .move(edge: forward ? .bottom : .top)
        let removal: AnyTransition = .move(edge: forward ? .top : .bottom)
        let rowTransition: AnyTransition = reduceMotion
            ? .identity
            : .asymmetric(insertion: insertion, removal: removal)
        let curve = Animation.timingCurve(0.22, 0.82, 0.22, 1, duration: LyricStyle.rolodexSeconds)

        GeometryReader { geo in
            VStack(alignment: .leading, spacing: variant.gap) {
                ForEach(rows) { row in
                    rowView(row, width: geo.size.width)
                        .transition(rowTransition)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, minHeight: variant.viewportHeight, maxHeight: variant.viewportHeight, alignment: .topLeading)
        .clipped()
        .animation(reduceMotion ? nil : curve, value: state.lineIndex)
        .animation(reduceMotion ? nil : curve, value: state.lineDirection)
    }

    @ViewBuilder
    private func rowView(_ row: RoloRow, width: CGFloat) -> some View {
        let size = variant.fontSize
        if row.isInstrumental {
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
            let capWidth = width * ((row.isRight || row.isDuet) ? LyricStyle.liveActivityDuetCap : 1)
            let align: Alignment = row.isRight ? .trailing : .leading
            let textAlign: TextAlignment = row.isRight ? .trailing : .leading
            VStack(alignment: row.isRight ? .trailing : .leading, spacing: 0) {
                Text(row.text)
                    .font(.system(size: size, weight: .bold))
                    .tracking(-size * 0.01)
                    .lineSpacing(size * max(0, variant.lineHeight - 1.19))
                    .foregroundStyle(row.isActive ? Color.white : Color.white.opacity(0.46))
                    .multilineTextAlignment(textAlign)
                    .lineLimit(2)
                    .frame(width: capWidth, alignment: align)
                    .fixedSize(horizontal: false, vertical: true)
                if row.isActive, let bg = row.background, !bg.isEmpty {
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

            // Transport row below the seek bar; no app icon in expanded.
            HStack(spacing: 26) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 28, height: 28)
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .bold))
                    .frame(width: 34, height: 34)
                Image(systemName: "forward.fill")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 28, height: 28)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.top, LyricStyle.expandedTransportGap)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 2)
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
            reduceMotion ? nil : .linear(duration: LyricStyle.compactCrawlSeconds),
            value: state.compactActiveWordIndex
        )
        .animation(
            reduceMotion ? nil : .linear(duration: LyricStyle.compactCrawlSeconds),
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
