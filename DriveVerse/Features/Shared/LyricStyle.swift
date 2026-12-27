import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Fixed 1.3.0 "Immersive Lyrics" values ported from the Design Lab. These are
/// intentionally constants: the lab workbench sliders are not app UI.
enum LyricStyle {
    // Full-screen lyrics
    static let lyricSize: CGFloat = 32
    static let lineGap: CGFloat = 24
    static let lyricsStartRatio: CGFloat = 0.28
    static let lyricActiveScale: CGFloat = 1.06
    static let bgScale: CGFloat = 0.65
    static let duetCapFull: CGFloat = 0.75
    static let wordWaveLift: CGFloat = 1.2
    // Progressive blur: stronger ramp than the lab's 3.2 px cap so lines two
    // or more below the active line are clearly out of focus on device.
    static let blurMax: CGFloat = 7.0
    static let blurBase: CGFloat = 1.0
    static let blurDivisor: CGFloat = 55
    static let blurTransitionSeconds: Double = 0.28
    static let lineTransitionSeconds: Double = 0.28

    // Artwork / header
    static let fullArtworkSize: CGFloat = 68
    static let homeArtworkSize: CGFloat = 56

    // Home HeroCard
    static let homeBaseSize: CGFloat = 22.4 // 28 * 0.8
    static let homeGap: CGFloat = 16
    static let homeViewportHeight: CGFloat = 90
    static let homePreviewPool = 12
    static let homeDuetCap: CGFloat = 0.95
    static let homeWheelPushSeconds: Double = 0.46

    // Live Activity
    static let islandSize: CGFloat = 18
    static let lockSize: CGFloat = 20.8
    static let expandedGap: CGFloat = 14
    static let lockGap: CGFloat = 14
    static let compactSize: CGFloat = 10
    static let islandLineHeight: CGFloat = 1.22
    static let lockLineHeight: CGFloat = 1.2
    static let liveActivityBgScale: CGFloat = 0.65
    static let liveActivityDuetCap: CGFloat = 0.75
    static let islandCutoutGap: CGFloat = 14
    // Tightened slightly from the lab's 10 / 9 so the transport row fits inside
    // the real Dynamic Island's expanded height limit on device.
    static let expandedSeekGap: CGFloat = 8
    static let expandedTransportGap: CGFloat = 6
    static let rolodexSeconds: Double = 0.56
    static let compactCrawlSeconds: Double = 0.8
    static let compactFocusRatio: CGFloat = 0.28

    // Instrumental dots
    static let fullDotSize: CGFloat = 8
    static let homeDotSize: CGFloat = 12
    static let liveActivityDotSize: CGFloat = 8
    static let dotInactiveScale: CGFloat = 0.75
    static let dotPulsePeriodSeconds: Double = 5
    static let dotPulseAmplitude: Double = 0.25
    static let dotGrowLeadSeconds: Double = 1.10
    static let dotPreDipSeconds: Double = 0.62
    static let dotPreRiseSeconds: Double = 0.24
    static let dotGrowScale: Double = 1.0
    static let dotExitScale: Double = 0.74
    static let dotDropSeconds: Double = 0.16
    static let minInstrumentalGapMs = 2500
    static let trailingInstrumentalMinMs = 10_000

    static let timeFontSize: CGFloat = 10
    static let homeTimeFontSize: CGFloat = 9

    // MARK: Formatting

    static func signedSeconds(_ ms: Int) -> String {
        let seconds = Double(ms) / 1000
        if abs(seconds) < 0.0001 { return "0.0 s" }
        return (seconds > 0 ? "+" : "−") + String(format: "%.1f", abs(seconds)) + " s"
    }

    static func clock(_ ms: Int) -> String {
        let total = max(0, ms / 1000)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: Derived layout

    static var homePreviewScale: CGFloat {
        1 / max(1, lyricActiveScale)
    }

    static func bgFontSize(for main: CGFloat) -> CGFloat {
        main * bgScale
    }

    static func lineBlurRadius(distancePx: CGFloat) -> CGFloat {
        let distance = max(0, distancePx)
        return min(blurMax, blurBase + distance / blurDivisor)
    }

    static func expandedViewportHeight() -> CGFloat {
        let row = islandSize * islandLineHeight
        return row * 2 + expandedGap + row * 0.5
    }

    static func lockViewportHeight() -> CGFloat {
        // User feedback: the lock-screen card was far too short. Show the
        // active block plus several on-deck lines (roughly double the old
        // 2.5-row viewport so the card has real presence on the Lock Screen).
        let row = lockSize * lockLineHeight
        return row * 4 + lockGap * 3 + row * 0.5
    }

    // MARK: Dot pulse math (lab parity)

    enum DotPulseShape {
        case pulse22
        case grow31
        case grow122
        case grow152
        case sine

        var params: (grow: Double, hold: Double, back: Double, holdLow: Double, startFull: Bool, period: Double) {
            switch self {
            case .pulse22:
                return (2, 0.5, 2, 0.5, true, 5)
            case .grow31:
                return (1, 3, 1, 0, false, 5)
            case .grow122:
                return (1, 2, 2, 0, false, 5)
            case .grow152:
                return (1.5, 2, 1.5, 0, false, 5) // grow 1.5, hold 2, back 1.5
            case .sine:
                return (0, 0, 0, 0, false, 5)
            }
        }
    }

    private static func smooth(_ p: Double) -> Double {
        let clamped = min(1, max(0, p))
        return clamped * clamped * (3 - 2 * clamped)
    }

    static func dotPulseScale(t: Double, start: Double = 0, shape: DotPulseShape = .pulse22) -> Double {
        let p = shape.params
        let lo = 1 - dotPulseAmplitude
        let hi = 1.0
        if shape == .sine {
            let phase = ((t - start) / dotPulsePeriodSeconds) * Double.pi * 2
            return 1 - dotPulseAmplitude * (0.5 - 0.5 * cos(phase))
        }
        if p.startFull {
            let period = p.hold + p.back + p.holdLow + p.grow
            let local = ((t - start).truncatingRemainder(dividingBy: period) + period)
                .truncatingRemainder(dividingBy: period)
            if local < p.hold { return hi }
            if local < p.hold + p.back {
                let prog = min(1, max(0, (local - p.hold) / p.back))
                return hi - (hi - lo) * smooth(prog)
            }
            if local < p.hold + p.back + p.holdLow { return lo }
            let prog = min(1, max(0, (local - p.hold - p.back - p.holdLow) / p.grow))
            return lo + (hi - lo) * smooth(prog)
        }
        let period = p.grow + p.hold + p.back
        let local = ((t - start).truncatingRemainder(dividingBy: period) + period)
            .truncatingRemainder(dividingBy: period)
        if local < p.grow {
            return lo + (hi - lo) * smooth(local / p.grow)
        }
        if local < p.grow + p.hold { return hi }
        let prog = min(1, max(0, (local - p.grow - p.hold) / p.back))
        return hi - (hi - lo) * smooth(prog)
    }

    static func pulseGrowFreezeStart(t: Double, start: Double = 0, shape: DotPulseShape = .pulse22) -> Double? {
        guard shape != .sine else { return nil }
        let p = shape.params
        let period = p.startFull
            ? p.hold + p.back + p.holdLow + p.grow
            : p.grow + p.hold + p.back
        let elapsed = t - start
        if elapsed <= 0 || period <= 0 { return nil }
        let cycles = floor(elapsed / period)
        let local = elapsed - cycles * period
        let growStartLocal = p.startFull ? (p.hold + p.back + p.holdLow) : 0
        let growEndLocal = p.startFull ? period : p.grow
        if local >= growStartLocal && local < growEndLocal {
            return start + cycles * period + growStartLocal
        }
        return nil
    }

    static func pulseTimeToMin(t: Double, start: Double = 0, shape: DotPulseShape = .pulse22) -> Double? {
        guard shape != .sine else { return nil }
        let p = shape.params
        let elapsed = max(0, t - start)
        if p.startFull {
            let period = p.hold + p.back + p.holdLow + p.grow
            let local = ((elapsed.truncatingRemainder(dividingBy: period)) + period)
                .truncatingRemainder(dividingBy: period)
            let shrinkEnd = p.hold + p.back
            let lowEnd = shrinkEnd + p.holdLow
            if local < p.hold { return (p.hold - local) + p.back }
            if local < shrinkEnd { return shrinkEnd - local }
            if local < lowEnd { return 0 }
            return (period - local) + p.hold + p.back
        }
        let period = p.grow + p.hold + p.back
        let local = ((elapsed.truncatingRemainder(dividingBy: period)) + period)
            .truncatingRemainder(dividingBy: period)
        if local < 1e-6 { return 0 }
        return period - local
    }

    /// Sequential shading across the three dots: each third of the block lights
    /// one dot from dim base to white.
    static func dotLit(progress: Double, index: Int) -> Double {
        min(1, max(0, progress * 3 - Double(index)))
    }

    /// Scale and opacity for the three-dot cluster at `playbackMs`. `syncEndMs`
    /// is the start of the next lyric line when present. Mirrors lab
    /// `paintInstrumentalDots` including freeze-grow, pre-drop dip, rise and
    /// in-place exit drop.
    static func dotState(
        playbackMs: Double,
        startMs: Double,
        endMs: Double,
        nextLineStartMs: Double?,
        shape: DotPulseShape = .pulse22,
        reduceMotion: Bool = false,
        dropSeconds: Double = dotDropSeconds
    ) -> (scale: Double, opacity: Double) {
        if reduceMotion { return (1, 1) }
        let syncEnd = (nextLineStartMs != nil && (nextLineStartMs ?? 0) >= startMs) ? nextLineStartMs! : endMs
        let overall = min(1, max(0, (playbackMs - startMs) / max(0.001, syncEnd - startMs)))
        _ = overall
        var scale = dotPulseScale(t: playbackMs / 1000, start: startMs / 1000, shape: shape)
        var opacity = 1.0
        guard let nextStart = nextLineStartMs, nextStart >= startMs else {
            return (scale, opacity)
        }
        let dropStart = syncEnd - dropSeconds * 1000
        let growEnd = dropStart
        let growStart = max(startMs, growEnd - dotGrowLeadSeconds * 1000)
        let minScale = 1 - dotPulseAmplitude
        let freezeGrowStart: Double? = growEnd > growStart
            ? pulseGrowFreezeStart(t: growStart / 1000, start: startMs / 1000, shape: shape).map { $0 * 1000 }
            : nil
        if let frozen = freezeGrowStart, playbackMs >= frozen, playbackMs < growStart {
            scale = minScale
        }
        if playbackMs >= dropStart {
            let dpre = min(1, max(0, (playbackMs - dropStart) / max(0.001, syncEnd - dropStart)))
            let eased = dpre * dpre
            scale = dotGrowScale + (dotExitScale - dotGrowScale) * eased
            opacity = 1 - eased
        } else if playbackMs >= growStart, growEnd > growStart {
            let lead = growEnd - growStart
            let dipDur = min(dotPreDipSeconds * 1000, lead * 0.58)
            let riseDur = min(dotPreRiseSeconds * 1000, max(0.001, lead - dipDur))
            let dipEnd = growStart + dipDur
            let riseEnd = min(growEnd, dipEnd + riseDur)
            let fromScale: Double
            if freezeGrowStart != nil {
                fromScale = minScale
            } else {
                fromScale = dotPulseScale(t: growStart / 1000, start: startMs / 1000, shape: shape)
            }
            let timeToMin: Double? = freezeGrowStart != nil
                ? 0
                : pulseTimeToMin(t: growStart / 1000, start: startMs / 1000, shape: shape).map { $0 * 1000 }
            let naturalFinish = timeToMin != nil && timeToMin! <= dipDur + 1e-6
            let naturalMinAt = growStart + max(0, timeToMin ?? 0)
            if playbackMs < dipEnd {
                if naturalFinish {
                    scale = playbackMs < naturalMinAt
                        ? dotPulseScale(t: playbackMs / 1000, start: startMs / 1000, shape: shape)
                        : minScale
                } else {
                    let progress = min(1, max(0, (playbackMs - growStart) / max(0.001, dipDur)))
                    scale = fromScale + (minScale - fromScale) * smooth(progress)
                }
            } else if playbackMs < riseEnd {
                let progress = min(1, max(0, (playbackMs - dipEnd) / max(0.001, riseEnd - dipEnd)))
                let eased = 1 - pow(1 - progress, 3)
                scale = minScale + (dotGrowScale - minScale) * eased
            } else {
                scale = dotGrowScale
            }
        }
        return (scale, opacity)
    }
}
