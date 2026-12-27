import SwiftUI

// MARK: - Font helpers

enum LyricFontWeight {
    static let medium: Font.Weight = .medium
    static let semibold: Font.Weight = .semibold
    static let bold: Font.Weight = .bold
    static let heavy: Font.Weight = .heavy
}

// MARK: - Wrapping word flow layout

/// Word-level flow layout used by the animated karaoke renderer. It mirrors
/// the lab's inline-block word wrapping (0.25em gaps) while keeping each word's
/// letters individually liftable. `maxLines` drops overflow words; callers use
/// it for the Home/Live Activity two-row clamp.
enum LyricFlowAlignment {
    case leading
    case center
    case trailing
}

struct LyricFlowLayout: Layout {
    var wordSpacing: CGFloat
    var lineSpacing: CGFloat
    var alignment: LyricFlowAlignment = .leading
    var maxLines: Int? = nil

    struct Metrics {
        var rows: [[(index: Int, size: CGSize, x: CGFloat)]]
        var rowHeights: [CGFloat]
        var rowWidths: [CGFloat]
        var contentWidth: CGFloat
        var contentHeight: CGFloat
    }

    private func metrics(maxWidth: CGFloat, subviews: Subviews) -> Metrics {
        let limit = maxWidth.isFinite && maxWidth > 0 ? maxWidth : .greatestFiniteMagnitude
        var rows: [[(index: Int, size: CGSize, x: CGFloat)]] = []
        var rowHeights: [CGFloat] = []
        var rowWidths: [CGFloat] = []
        var current: [(index: Int, size: CGSize, x: CGFloat)] = []
        var currentWidth: CGFloat = 0
        var currentHeight: CGFloat = 0
        var widest: CGFloat = 0

        func commit() {
            guard !current.isEmpty else { return }
            rows.append(current)
            rowHeights.append(currentHeight)
            rowWidths.append(currentWidth)
            widest = max(widest, currentWidth)
            current = []
            currentWidth = 0
            currentHeight = 0
        }

        for index in subviews.indices {
            if let maxLines, rows.count >= maxLines { break }
            let size = subviews[index].sizeThatFits(.unspecified)
            let proposedWidth = current.isEmpty ? size.width : currentWidth + wordSpacing + size.width
            if !current.isEmpty, proposedWidth > limit + 0.5 {
                commit()
                if let maxLines, rows.count >= maxLines { break }
                current.append((index: index, size: size, x: 0))
                currentWidth = size.width
                currentHeight = size.height
            } else {
                let x = current.isEmpty ? 0 : currentWidth + wordSpacing
                current.append((index: index, size: size, x: x))
                currentWidth = proposedWidth
                currentHeight = max(currentHeight, size.height)
            }
        }
        commit()
        let height = rowHeights.reduce(0, +) + CGFloat(max(0, rowHeights.count - 1)) * lineSpacing
        return Metrics(
            rows: rows, rowHeights: rowHeights, rowWidths: rowWidths,
            contentWidth: widest, contentHeight: height
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let m = metrics(maxWidth: width, subviews: subviews)
        return CGSize(
            width: proposal.width ?? m.contentWidth,
            height: m.contentHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = metrics(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (rowIndex, row) in m.rows.enumerated() {
            let rowWidth = m.rowWidths[rowIndex]
            let startX: CGFloat
            switch alignment {
            case .trailing: startX = bounds.maxX - rowWidth
            case .center: startX = bounds.minX + (bounds.width - rowWidth) / 2
            case .leading: startX = bounds.minX
            }
            for item in row {
                subviews[item.index].place(
                    at: CGPoint(x: startX + item.x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height)
                )
            }
            y += m.rowHeights[rowIndex] + lineSpacing
        }
    }
}

// MARK: - Smooth karaoke word fill + per-letter rope lift

private struct KaraokeCharView: View {
    let ch: String
    let font: Font
    let baseColor: Color
    let fillColor: Color
    let progress: Double

    var body: some View {
        Text(ch)
            .font(font)
            .foregroundStyle(baseColor)
            .overlay(alignment: .leading) {
                if progress > 0 {
                    GeometryReader { geo in
                        Text(ch)
                            .font(font)
                            .foregroundStyle(fillColor)
                            .fixedSize()
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: max(0, geo.size.width * CGFloat(min(1, progress))))
                            }
                    }
                    .allowsHitTesting(false)
                }
            }
    }
}

private struct KaraokeWordView: View {
    let word: LRCWord
    let playbackMs: Double
    let font: Font
    let baseColor: Color
    let fillColor: Color
    let wordByWord: Bool
    let liftEnabled: Bool

    var body: some View {
        let start = Double(word.timeMs)
        let end = Double(max(word.timeMs + 10, word.endMs ?? (word.timeMs + 50)))
        let p: Double = wordByWord
            ? min(1, max(0, (playbackMs - start) / max(1, end - start)))
            : 1
        let chars = Array(word.text)
        let n = max(1, chars.count)
        HStack(spacing: 0) {
            ForEach(Array(chars.enumerated()), id: \.offset) { index, ch in
                let left = Double(index) / Double(n)
                let right = Double(index + 1) / Double(n)
                let charProgress: Double = wordByWord
                    ? min(1, max(0, (p - left) / max(0.0001, right - left)))
                    : 1
                let lift: CGFloat = (liftEnabled && wordByWord)
                    ? LyricStyle.wordWaveLift * CGFloat(charProgress)
                    : 0
                KaraokeCharView(
                    ch: String(ch), font: font,
                    baseColor: baseColor, fillColor: fillColor,
                    progress: charProgress
                )
                .offset(y: -lift)
            }
        }
    }
}

/// Active-line karaoke renderer with pure white fill and fill-synced rope lift.
struct KaraokeWordFlowView: View {
    let words: [LRCWord]
    let playbackMs: Double
    let fontSize: CGFloat
    var fontWeight: Font.Weight = .bold
    var baseColor: Color = Color.white.opacity(0.48)
    var fillColor: Color = .white
    var wordByWord: Bool = true
    var liftEnabled: Bool = true
    var alignment: LyricFlowAlignment = .leading
    var lineSpacing: CGFloat? = nil
    var maxLines: Int? = nil

    var body: some View {
        let font = Font.system(size: fontSize, weight: fontWeight)
        LyricFlowLayout(
            wordSpacing: fontSize * 0.25,
            lineSpacing: lineSpacing ?? fontSize * 0.07,
            alignment: alignment,
            maxLines: maxLines
        ) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                KaraokeWordView(
                    word: word, playbackMs: playbackMs, font: font,
                    baseColor: baseColor, fillColor: fillColor,
                    wordByWord: wordByWord, liftEnabled: liftEnabled
                )
                .fixedSize()
            }
        }
    }
}

// MARK: - Instrumental dots

struct DotsView: View {
    let dotSize: CGFloat
    var lit: [Double] = [0, 0, 0]
    var baseOpacity: Double = 0.30
    var fillColor: Color = .white
    var scale: CGFloat = 1
    var opacity: Double = 1

    var body: some View {
        HStack(spacing: dotSize * LyricStyle.dotInactiveScale) {
            ForEach(0..<3, id: \.self) { index in
                ZStack {
                    Circle().fill(Color.white.opacity(baseOpacity))
                    Circle().fill(fillColor.opacity(index < lit.count ? lit[index] : 0))
                }
                .frame(width: dotSize, height: dotSize)
            }
        }
        .scaleEffect(scale)
        .opacity(opacity)
        .accessibilityHidden(true)
    }
}
