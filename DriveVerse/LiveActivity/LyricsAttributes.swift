import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// One upcoming lyric line for the Live Activity rolodex rows. `index` is the
/// stable event index so SwiftUI can keep the same row identity as it rolls up
/// from the runner-up slot into the active slot.
struct LiveRoloLine: Codable, Hashable {
    var index: Int
    var text: String
    var isRight: Bool
    var isDuet: Bool
}

/// Shared between the app target and the widget extension.
/// Keep ContentState tiny — it is serialized on every Activity.update.
///
/// There are deliberately no fixed attributes: one activity spans a whole
/// listening session (iOS refuses Activity.request from a backgrounded app,
/// so per-track activities would vanish on every backgrounded song change).
/// Everything, including the track metadata, must be updatable.
struct LyricsAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var sourceName: String
        var currentLine: String
        var nextLine: String
        /// 0–1 progress through the whole track.
        var progress: Double
        var isPlaying: Bool
        /// Word tokens for the current line when word-by-word mode is on;
        /// empty means render `currentLine` as a plain line.
        var words: [String]
        /// Index into `words` currently being sung, if any.
        var activeWordIndex: Int?
        // 1.3.0 Immersive Lyrics fields.
        var isInstrumental: Bool
        var currentLineRight: Bool
        var currentDuet: Bool
        var nextLineRight: Bool
        var nextLineDuet: Bool
        var backgroundText: String?
        /// Event index in the parsed lyric timeline (drives rolodex identity).
        var lineIndex: Int?
        /// Event index of the next lyric line (stable identity for the
        /// runner-up row as it rolls into the active slot).
        var nextLineIndex: Int?
        /// Next few lyric lines (up to four) for the lock-screen queue.
        var upcomingLines: [LiveRoloLine]
        /// +1 next line (upward rolodex), -1 previous line (downward rolodex).
        var lineDirection: Int
        // Compact-leading horizontal crawl data.
        var compactLine: String
        var compactWordStarts: [Double]
        var compactWordEnds: [Double]
        var compactActiveWordIndex: Int?
        var compactWordProgress: Double
        var compactLineProgress: Double
        var compactHasWords: Bool

        init(
            title: String = "",
            artist: String = "",
            sourceName: String = "",
            currentLine: String = "",
            nextLine: String = "",
            progress: Double = 0,
            isPlaying: Bool = false,
            words: [String] = [],
            activeWordIndex: Int? = nil,
            isInstrumental: Bool = false,
            currentLineRight: Bool = false,
            currentDuet: Bool = false,
            nextLineRight: Bool = false,
            nextLineDuet: Bool = false,
            backgroundText: String? = nil,
            lineIndex: Int? = nil,
            nextLineIndex: Int? = nil,
            upcomingLines: [LiveRoloLine] = [],
            lineDirection: Int = 1,
            compactLine: String = "",
            compactWordStarts: [Double] = [],
            compactWordEnds: [Double] = [],
            compactActiveWordIndex: Int? = nil,
            compactWordProgress: Double = 0,
            compactLineProgress: Double = 0,
            compactHasWords: Bool = false
        ) {
            self.title = title
            self.artist = artist
            self.sourceName = sourceName
            self.currentLine = currentLine
            self.nextLine = nextLine
            self.progress = progress
            self.isPlaying = isPlaying
            self.words = words
            self.activeWordIndex = activeWordIndex
            self.isInstrumental = isInstrumental
            self.currentLineRight = currentLineRight
            self.currentDuet = currentDuet
            self.nextLineRight = nextLineRight
            self.nextLineDuet = nextLineDuet
            self.backgroundText = backgroundText
            self.lineIndex = lineIndex
            self.nextLineIndex = nextLineIndex
            self.upcomingLines = upcomingLines
            self.lineDirection = lineDirection
            self.compactLine = compactLine
            self.compactWordStarts = compactWordStarts
            self.compactWordEnds = compactWordEnds
            self.compactActiveWordIndex = compactActiveWordIndex
            self.compactWordProgress = compactWordProgress
            self.compactLineProgress = compactLineProgress
            self.compactHasWords = compactHasWords
        }
    }
}
#endif

#if canImport(SwiftUI)
/// Karaoke-style line renderer shared by the app and the widget extension.
/// Sung words use `sungColor`, the current word uses `activeColor`, and the
/// rest use `upcomingColor`. Pass an empty `words` to fall back to plain text.
struct KaraokeText: View {
    let words: [String]
    let activeWordIndex: Int?
    var font: Font = .body
    var sungColor: Color = .white
    var activeColor: Color = .white
    var upcomingColor: Color = .white.opacity(0.45)

    init(
        words: [String],
        activeWordIndex: Int?,
        font: Font = .body,
        sungColor: Color = .white,
        activeColor: Color = .white,
        upcomingColor: Color = .white.opacity(0.45)
    ) {
        self.words = words
        self.activeWordIndex = activeWordIndex
        self.font = font
        self.sungColor = sungColor
        self.activeColor = activeColor
        self.upcomingColor = upcomingColor
    }

    private var concatenated: Text {
        var result = Text("")
        for (index, word) in words.enumerated() {
            let color: Color
            if let active = activeWordIndex {
                if index < active {
                    color = sungColor
                } else if index == active {
                    color = activeColor
                } else {
                    color = upcomingColor
                }
            } else {
                color = upcomingColor
            }
            result = result + Text(word).foregroundColor(color)
        }
        return result
    }

    var body: some View {
        concatenated
            .font(font)
            .accessibilityLabel(words.joined())
    }
}
#endif
