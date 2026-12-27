import Foundation
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppModel.pollIntervalKey) private var pollInterval: Double = 5
    @State private var cacheCleared = false
    @State private var cacheResetTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Picker("Preferred source", selection: pinBinding) {
                    ForEach(SourcePin.allCases) { pin in
                        Text(pin.displayName).tag(pin)
                    }
                }
            } header: {
                Text("Source")
            } footer: {
                Text("Automatic prefers Apple Music whenever it's playing (local, exact position), otherwise Spotify. Pin a source to ignore the other.")
            }

            Section {
                Toggle("Word-by-word highlighting", isOn: wordByWordBinding)
                    .tint(Night.violet)
            } header: {
                Text("Lyrics appearance")
            } footer: {
                Text("Smooth per-word fill in full-screen lyrics and the Home card. Background vocals show on their own smaller, timed line when the file includes them.")
            }

            Section {
                Toggle("Return to current lyric", isOn: returnToCurrentLyricBinding)
                    .tint(Night.violet)
            } header: {
                Text("Full-screen lyrics")
            } footer: {
                Text("When on, scrolling elsewhere in the full-screen lyrics glides back to the current active line after 5 seconds without touch or scroll activity. When off, the lyrics stay where you scrolled. Playback controls still hide after 5 seconds.")
            }

            Section {
                timingRow(
                    title: "Lyrics delay",
                    valueMs: model.lyricOffsetMs,
                    binding: lyricDelayBinding
                )
                timingRow(
                    title: "Extra CarPlay delay",
                    valueMs: model.carPlayOffsetMs,
                    binding: carPlayDelayBinding
                )
                LabeledContent("CarPlay audio") {
                    Label(
                        model.carPlayConnected ? "Connected" : "Not connected",
                        systemImage: model.carPlayConnected ? "car.fill" : "car"
                    )
                    .foregroundStyle(model.carPlayConnected ? Color.green : Color.white.opacity(0.6))
                    .font(.subheadline)
                }
                LabeledContent("Per-song timing") {
                    Text(model.adjustedSongCount == 0
                         ? "None"
                         : "\(model.adjustedSongCount) song\(model.adjustedSongCount == 1 ? "" : "s") adjusted")
                        .foregroundStyle(model.adjustedSongCount == 0 ? Color.secondary : Night.softViolet)
                        .fontWeight(model.adjustedSongCount == 0 ? .regular : .semibold)
                        .monospacedDigit()
                }
                if model.adjustedSongCount > 0 {
                    Button("Reset all per-song timing", role: .destructive) {
                        model.resetAllSongOffsets()
                    }
                }
                if model.lyricOffsetMs != 0 || model.carPlayOffsetMs != 0 {
                    Button("Reset timing") {
                        model.lyricOffsetMs = 0
                        model.carPlayOffsetMs = 0
                    }
                }
            } header: {
                Text("Sync timing")
            } footer: {
                Text("“Lyrics delay” shifts every song. Adjust a single song from the timer button in the full-screen lyrics view; it is added to the global delay. Positive values show lyrics later. “Extra CarPlay delay” is added only while the car's audio route is connected, so phone and AirPods playback stay untouched.")
            }

            Section {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Poll interval")
                        Spacer()
                        Text("\(Int(pollInterval)) s")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $pollInterval, in: 3...10, step: 1)
                }
                if model.spotifyConnected {
                    Button("Disconnect Spotify", role: .destructive) {
                        model.disconnectSpotify()
                    }
                }
            } header: {
                Text("Spotify")
            } footer: {
                Text("How often DriveVerse asks Spotify what's playing. Lower is snappier; higher saves battery and API quota. Between reports, lyric timing is extrapolated locally.")
            }

            Section {
                Button("Clear downloaded lyrics cache") {
                    model.clearLyricsCache()
                    cacheCleared = true
                    cacheResetTask?.cancel()
                    cacheResetTask = Task {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { return }
                        cacheCleared = false
                    }
                }
                if cacheCleared {
                    Label("Cache cleared", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Lyrics come from LRCLIB and are cached on this device for at most 30 days. Imported .lrc, .lrcx, .ttml and .txt files override LRCLIB for that track, are stored separately on this device, and are not removed by clearing the cache. Import or remove a file from the ••• menu on the full-screen lyrics view.")
            }

            Section {
                NavigationLink("Start automatically with CarPlay") {
                    DriveModeGuideView()
                }
            } header: {
                Text("Drive Mode & battery")
            } footer: {
                Text("Drive Mode keeps DriveVerse awake in the background using a low-power location session, so lyrics keep updating on CarPlay and the lock screen while you drive. Locations are discarded immediately and never stored. It uses extra battery, so it's opt-in. This approach is fine for a personal sideloaded app but would not pass App Store review.")
            }

            Section {
                LabeledContent("Version") {
                    Text(versionString)
                        .foregroundStyle(.secondary)
                }
                Link("Lyrics by LRCLIB", destination: URL(string: "https://lrclib.net")!)
                Link("Source on GitHub", destination: URL(string: "https://github.com/praveetgupta/driveverse")!)
            } header: {
                Text("About")
            } footer: {
                Text("DriveVerse is a personal-use app. Lyrics are fetched from the community-run LRCLIB API for private, non-commercial display. Do not distribute this app without a licensed lyrics provider.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { NightBackground() }
        .navigationTitle("Settings")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
    }

    private var versionString: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }

    private var pinBinding: Binding<SourcePin> {
        Binding(get: { model.sourcePin }, set: { model.sourcePin = $0 })
    }

    private var wordByWordBinding: Binding<Bool> {
        Binding(get: { model.wordByWord }, set: { model.wordByWord = $0 })
    }

    private var returnToCurrentLyricBinding: Binding<Bool> {
        Binding(get: { model.returnToCurrentLyric }, set: { model.returnToCurrentLyric = $0 })
    }

    private var lyricDelayBinding: Binding<Double> {
        Binding(
            get: { Double(model.lyricOffsetMs) / 1000 },
            set: { model.lyricOffsetMs = clampedMilliseconds($0) }
        )
    }

    private var carPlayDelayBinding: Binding<Double> {
        Binding(
            get: { Double(model.carPlayOffsetMs) / 1000 },
            set: { model.carPlayOffsetMs = clampedMilliseconds($0) }
        )
    }

    private func clampedMilliseconds(_ seconds: Double) -> Int {
        min(3000, max(-3000, Int((seconds * 1000).rounded())))
    }

    private func timingRow(title: String, valueMs: Int, binding: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(secondsLabel(valueMs))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: binding, in: -3...3, step: 0.1)
                .tint(Night.violet)
        }
    }

    private func secondsLabel(_ ms: Int) -> String {
        if ms == 0 { return "0.0 s" }
        let sign = ms > 0 ? "+" : "−"
        return sign + String(format: "%.1f s", Double(abs(ms)) / 1000)
    }
}
