import AppKit
import ServiceManagement
import SwiftUI

/// A display, as the Settings window lists it.
struct DisplayInfo: Identifiable, Equatable {
    let id: String          // the display's lasting key (see WallpaperWindow.displayKey)
    let name: String        // what to show, unique among the connected displays
    let legacyName: String  // the display's macOS name, for settings saved by older versions
    let isMain: Bool
}

/// Bridges the Settings window to `Settings` and the app. Every change is saved
/// immediately and reported through `onChange` so the app can apply it live.
@MainActor
final class SettingsModel: ObservableObject {
    enum Change { case scene, audio, display, render, cycle, hotkeys, pause, sensitivity, other }
    enum Action { case importLyrics, refetchLyrics, checkUpdates, openPrivacy(String), tapSync, resetSongSync, preset(DualPreset),
                      media(NowPlayingMonitor.Command), openMusic, resetAll }

    var onChange: ((Change) -> Void)?
    var onAction: ((Action) -> Void)?
    private let s = Settings.shared

    // Look
    @Published var scene: Int { didSet { s.scene = scene; onChange?(.scene) } }
    @Published var displayMode: DisplayMode { didSet { s.displayMode = displayMode; onChange?(.display) } }
    @Published var palette: Int { didSet { s.palette = palette } }
    @Published var driftColors: Bool { didSet { s.driftColors = driftColors } }
    @Published var cycleMinutes: Int { // 0 = off
        didSet {
            s.autoCycle = cycleMinutes > 0
            if cycleMinutes > 0 { s.cycleMinutes = cycleMinutes }
            onChange?(.cycle)
        }
    }

    // Lyrics
    @Published var lyricsEnabled: Bool { didSet { s.lyricsEnabled = lyricsEnabled; onChange?(.display) } }
    @Published var styles: [String: LyricStyle] = [:]
    @Published var lyricColor: Int { didSet { s.lyricColor = lyricColor } }
    @Published var lyricFont: LyricFont { didSet { s.lyricFont = lyricFont } }
    @Published var lyricScale: Double { didSet { s.lyricScale = lyricScale } }
    @Published var lyricPosition: LyricPosition { didSet { s.lyricPosition = lyricPosition } }
    @Published var lyricsLayer: LyricsLayer { didSet { s.lyricsLayer = lyricsLayer; onChange?(.display) } }
    @Published var lyricOffset: Double { didSet { s.lyricOffset = lyricOffset } }
    @Published var upNext: Bool { didSet { s.upNext = upNext } }
    @Published var shuffleStyles: Bool { didSet { s.shuffleStyles = shuffleStyles; onChange?(.display) } }
    @Published var hideWhenPaused: Bool { didSet { s.hideWhenPaused = hideWhenPaused } }
    @Published var autoLatency: Bool { didSet { s.autoLatency = autoLatency } }
    @Published var dualPreset: DualPreset?
    /// e.g. "This song: 0.3 s later · Speakers: 0.21 s"
    @Published var syncInfo = ""
    @Published var syncFeedback = ""
    @Published var artwork: NSImage?
    var artworkTrack: String?
    /// Set when Apple Music can't be read (usually the Automation permission).
    @Published var musicProblem: String?
    @Published var sceneEverySong: Bool { didSet { s.sceneEverySong = sceneEverySong } }
    @Published var backgroundBrightness: Double { didSet { s.backgroundBrightness = backgroundBrightness } }
    @Published var animationSpeed: Double { didSet { s.animationSpeed = animationSpeed } }
    @Published var lyricsOpacity: Double { didSet { s.lyricsOpacity = lyricsOpacity } }
    @Published var sceneOnDrop: Bool { didSet { s.sceneOnDrop = sceneOnDrop } }
    @Published var syncedOnly: Bool { didSet { s.syncedOnly = syncedOnly } }
    @Published var glowFollowsMusic: Bool { didSet { s.glowFollowsMusic = glowFollowsMusic } }
    // Playback, refreshed by the app.
    @Published var progress: Double = 0
    @Published var elapsedText = ""
    @Published var isPlaying = false
    @Published var timingBadge = ""

    // Sound
    @Published var audioSource: AudioSource { didSet { s.audioSource = audioSource; onChange?(.audio) } }
    @Published var sensitivity: Double { didSet { s.sensitivity = Float(sensitivity); onChange?(.sensitivity) } }
    @Published var intensity: Double { didSet { s.intensity = Float(intensity) } }

    // Edge glow
    @Published var glowBrightness: Double { didSet { s.glowBrightness = Float(glowBrightness) } }
    @Published var glowWidth: Double { didSet { s.glowWidth = Float(glowWidth) } }
    @Published var glowSpeed: Double { didSet { s.glowSpeed = Float(glowSpeed) } }
    @Published var glowParticles: Bool { didSet { s.glowParticles = glowParticles } }

    // Performance
    @Published var quality: Quality { didSet { s.quality = quality; onChange?(.render) } }
    @Published var fps: Int { didSet { s.fps = fps; onChange?(.render) } }
    @Published var pauseOnBattery: Bool { didSet { s.pauseOnBattery = pauseOnBattery; onChange?(.pause) } }
    @Published var paused: Bool { didSet { s.paused = paused; onChange?(.pause) } }
    @Published var energySaver: Bool { didSet { s.energySaver = energySaver; onChange?(.render) } }

    // General
    @Published var hotkeys: Bool { didSet { s.hotkeys = hotkeys; onChange?(.hotkeys) } }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                loginError = error.localizedDescription
            }
        }
    }
    @Published var loginError: String?
    @Published var autoUpdate: Bool { didSet { Updater.shared.autoCheck = autoUpdate } }

    // Live status, refreshed by the app while the window is open.
    @Published var displays: [DisplayInfo] = []
    @Published var nowPlaying = ""
    @Published var lyricsStatus = ""
    @Published var audioStatus = ""
    @Published var musicAccess = ""
    @Published var updateStatus = ""

    init() {
        scene = s.scene
        displayMode = s.displayMode
        palette = s.palette
        driftColors = s.driftColors
        cycleMinutes = s.autoCycle ? s.cycleMinutes : 0
        lyricsEnabled = s.lyricsEnabled
        lyricColor = s.lyricColor
        lyricFont = s.lyricFont
        lyricScale = s.lyricScale
        lyricPosition = s.lyricPosition
        lyricsLayer = s.lyricsLayer
        lyricOffset = s.lyricOffset
        upNext = s.upNext
        shuffleStyles = s.shuffleStyles
        hideWhenPaused = s.hideWhenPaused
        autoLatency = s.autoLatency
        sceneEverySong = s.sceneEverySong
        backgroundBrightness = s.backgroundBrightness
        animationSpeed = s.animationSpeed
        lyricsOpacity = s.lyricsOpacity
        sceneOnDrop = s.sceneOnDrop
        syncedOnly = s.syncedOnly
        glowFollowsMusic = s.glowFollowsMusic
        dualPreset = s.dualPreset
        audioSource = s.audioSource
        sensitivity = Double(s.sensitivity)
        intensity = Double(s.intensity)
        glowBrightness = Double(s.glowBrightness)
        glowWidth = Double(s.glowWidth)
        glowSpeed = Double(s.glowSpeed)
        glowParticles = s.glowParticles
        quality = s.quality
        fps = s.fps
        pauseOnBattery = s.pauseOnBattery
        paused = s.paused
        energySaver = s.energySaver
        hotkeys = s.hotkeys
        launchAtLogin = SMAppService.mainApp.status == .enabled
        autoUpdate = Updater.shared.autoCheck
    }

    /// Re-reads values that can also change from the menu bar or shortcuts.
    func reload() {
        if scene != s.scene { scene = s.scene }
        if lyricsEnabled != s.lyricsEnabled { lyricsEnabled = s.lyricsEnabled }
        if abs(lyricOffset - s.lyricOffset) > 0.001 { lyricOffset = s.lyricOffset }
        if paused != s.paused { paused = s.paused }
        if palette != s.palette { palette = s.palette }
        if lyricColor != s.lyricColor { lyricColor = s.lyricColor }
        if dualPreset != s.dualPreset { dualPreset = s.dualPreset }
    }

    func setDisplays(_ list: [DisplayInfo]) {
        if displays != list { displays = list }
        for d in list { styles[d.id] = s.lyricStyle(forDisplay: d.id, legacyName: d.legacyName, isMain: d.isMain) }
    }

    func styleBinding(_ d: DisplayInfo) -> Binding<LyricStyle> {
        Binding(
            get: { self.styles[d.id] ?? self.s.lyricStyle(forDisplay: d.id, legacyName: d.legacyName, isMain: d.isMain) },
            set: { new in
                self.s.setLyricStyle(new, forDisplay: d.id)
                self.styles[d.id] = new
                self.onChange?(.display)
            })
    }

    func apply(_ mode: VisualMode) {
        sceneEverySong = false
        sceneOnDrop = false
        cycleMinutes = 0
        scene = mode.scene
        lyricsEnabled = true
        shuffleStyles = false
        for display in displays {
            styleBinding(display).wrappedValue = mode.lyrics
        }
    }
}

// MARK: - Views

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("showAdvancedSettings") private var advanced = false

    var body: some View {
        VStack(spacing: 0) {
            if advanced { AdvancedSettingsView(model: model) } else { SimpleSettingsView(model: model) }
            Divider()
            HStack {
                Spacer()
                Button(advanced ? "‹ Back to Simple Settings" : "Advanced Settings…") { advanced.toggle() }
            }
            .padding(10)
        }
        .frame(minWidth: 680, minHeight: 620)
        .preferredColorScheme(.dark)
        .background(Color(red: 0.035, green: 0.043, blue: 0.065))
    }
}

struct AdvancedSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView {
            ModesTab(model: model).tabItem { Label("Modes", systemImage: "square.stack.3d.up.fill") }
            SoundTab(model: model).tabItem { Label("Sound", systemImage: "waveform") }
            GlowTab(model: model).tabItem { Label("Edge Glow", systemImage: "rectangle.dashed") }
            PerformanceTab(model: model).tabItem { Label("Performance", systemImage: "gauge.with.dots.needle.33percent") }
            GeneralTab(model: model).tabItem { Label("General", systemImage: "gearshape") }
        }
    }
}

// MARK: - Simple settings

private func sceneIcon(_ shader: Int) -> String {
    switch shader {
    case 6: return "sparkles"
    case 8: return "wind"
    case 9: return "drop.fill"
    case 10: return "circle.hexagongrid.fill"
    case 11: return "moon.stars.fill"
    case 12: return "waveform.path"
    case 13: return "cloud.fill"
    case 14: return "opticaldisc.fill"
    default: return "cube.fill"
    }
}

struct SimpleSettingsView: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("welcomeShown") private var welcomeShown = false


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                masthead
                if !welcomeShown { welcome }
                if let problem = model.musicProblem { problemBanner(problem) }
                nowPlayingCard

                card("Visual Modes", "square.stack.3d.up.fill") {
                    Text("One choice sets both the animated background and the lyric treatment.")
                        .font(.callout).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                        ForEach(VisualMode.all) { mode in
                            let selected = model.scene == mode.scene && (model.displays.first(where: \.isMain).map { model.styleBinding($0).wrappedValue == mode.lyrics } ?? false)
                            Button { model.apply(mode) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: mode.symbol).font(.title2).frame(width: 28)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(mode.name).font(.headline)
                                        Text(mode.description).font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Color.accentColor.opacity(0.13) : Color.white.opacity(0.045)))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.08), lineWidth: selected ? 1.4 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    LabeledContent("Background brightness") {
                        Slider(value: $model.backgroundBrightness, in: 0.3...1.5).labelsHidden()
                    }
                    LabeledContent("Animation speed") {
                        Slider(value: $model.animationSpeed, in: 0.25...2.5).labelsHidden()
                    }
                }

                card("Sync", "metronome") {
                    Text("Press **Tap to Sync** the moment you hear a new line start. VoxelPulse lines the lyrics up and remembers it for this song.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button { model.onAction?(.tapSync) } label: {
                            Label("Tap to Sync", systemImage: "hand.tap.fill").frame(minWidth: 150, minHeight: 30)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.space, modifiers: [])
                        Button("Earlier") { model.lyricOffset = min(2, model.lyricOffset + 0.1) }
                        Button("Later") { model.lyricOffset = max(-2, model.lyricOffset - 0.1) }
                        Button("Reset") {
                            model.lyricOffset = 0
                            model.onAction?(.resetSongSync)
                        }
                    }
                    if !model.syncFeedback.isEmpty {
                        Text(model.syncFeedback).font(.callout.weight(.medium))
                    }
                    Text(model.syncInfo).font(.caption).foregroundStyle(.secondary)
                }

                card("Screens", "rectangle.split.2x1") {
                    if model.displays.count < 2 {
                        Text("One display connected. The two-screen layouts switch on when you plug in another.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(DualPreset.allCases, id: \.self) { p in
                            Button { model.onAction?(.preset(p)) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: p.icon).font(.title2).frame(width: 28)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.title).font(.headline)
                                        Text(p.detail).font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: 10)
                                    .fill(Color(nsColor: .controlBackgroundColor)))
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .stroke(model.dualPreset == p ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: model.dualPreset == p ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(model.displays.count < 2 && p != .single)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 28)
        }
        .background(Color(red: 0.035, green: 0.043, blue: 0.065).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var masthead: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.34, blue: 1), Color(red: 0.15, green: 0.72, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 48, height: 48)
                Image(systemName: "waveform.path")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("VOXELPULSE")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .tracking(2.2)
                    .foregroundStyle(.white)
                Text("Your desktop, alive with sound.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(Color(red: 0.35, green: 0.9, blue: 0.68)).frame(width: 6, height: 6)
                Text("LIVE ENGINE").font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.1)
                    .foregroundStyle(Color.white.opacity(0.72))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 1))
        }
        .padding(.bottom, 2)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Getting started").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Play a song in **Apple Music**. The lyrics appear on your desktop.")
                Text("2. When macOS asks, click **Allow** (for the music and the sound).")
                Text("3. Words too early or late? Press **Tap to Sync** (or ⌃⌥T) as a line starts.")
                Text("4. Everything lives in the **menu-bar icon** at the top right of your screen.")
            }
            .font(.callout)
            Button("Got it") { welcomeShown = true }.buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func problemBanner(_ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("VoxelPulse can't see what Apple Music is playing").font(.headline)
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Fix It") { model.onAction?(.openPrivacy("Privacy_Automation")) }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.orange.opacity(0.15)))
    }

    private var nowPlayingCard: some View {
        HStack(spacing: 14) {
            Group {
                if let art = model.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.primary.opacity(0.08)
                        Image(systemName: "music.note").font(.title).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(model.nowPlaying.isEmpty ? "Nothing playing" : model.nowPlaying)
                        .font(.headline).lineLimit(1)
                    if !model.timingBadge.isEmpty {
                        Text(model.timingBadge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(model.timingBadge == "Estimated timing"
                                                       ? Color.orange.opacity(0.25) : Color.green.opacity(0.25)))
                    }
                }
                if model.nowPlaying.isEmpty {
                    Button("Open Apple Music") { model.onAction?(.openMusic) }
                } else {
                    ProgressView(value: model.progress).progressViewStyle(.linear)
                    HStack {
                        Text(model.elapsedText).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button { model.onAction?(.media(.previous)) } label: { Image(systemName: "backward.fill") }
                        Button { model.onAction?(.media(.playPause)) } label: {
                            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        }
                        Button { model.onAction?(.media(.next)) } label: { Image(systemName: "forward.fill") }
                        Button { model.onAction?(.refetchLyrics) } label: { Image(systemName: "arrow.clockwise") }
                            .help("Wrong lyrics? Search again")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(
            LinearGradient(colors: [Color(red: 0.12, green: 0.15, blue: 0.22), Color(red: 0.075, green: 0.09, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.11), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 7)
    }

    private func card<Content: View>(_ title: String, _ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.48, green: 0.64, blue: 1)).frame(width: 3, height: 17)
                Text(title.uppercased()).font(.system(size: 11, weight: .bold, design: .rounded)).tracking(1.35)
                    .foregroundStyle(Color.white.opacity(0.88))
                Spacer()
                Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.42))
            }
            content()
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(
            LinearGradient(colors: [Color(red: 0.105, green: 0.125, blue: 0.18), Color(red: 0.065, green: 0.078, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.085), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
    }


}

private struct ModesTab: View {
    @ObservedObject var model: SettingsModel

    private var selectedMode: VisualMode? {
        guard let display = model.displays.first(where: \.isMain) ?? model.displays.first else { return nil }
        let style = model.styleBinding(display).wrappedValue
        return VisualMode.all.first { $0.scene == model.scene && $0.lyrics == style }
    }

    var body: some View {
        Form {
            Section {
                Text("Each mode pairs a background with a lyric animation. Choose one complete look.")
                    .font(.callout).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(VisualMode.all) { mode in
                        let selected = selectedMode?.id == mode.id
                        Button { model.apply(mode) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Image(systemName: mode.symbol).font(.title2)
                                    Spacer()
                                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                                }
                                Text(mode.name).font(.headline)
                                Text(mode.description).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: selected ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: { Text("Visual modes") }

            Section("Customise background") {
                Picker("Scene", selection: $model.scene) {
                    ForEach(Array(Scenes.all.enumerated()), id: \.offset) { i, scene in Text(scene.name).tag(i) }
                }
                Picker("Palette", selection: $model.palette) {
                    ForEach(Array(Palettes.all.enumerated()), id: \.offset) { i, palette in Text(palette.name).tag(i) }
                }
                Toggle("Drift colours", isOn: $model.driftColors)
                LabeledContent("Brightness") { Slider(value: $model.backgroundBrightness, in: 0.3...1.5).labelsHidden() }
                LabeledContent("Animation speed") { Slider(value: $model.animationSpeed, in: 0.25...2.5).labelsHidden() }
            }

            Section("Customise lyrics") {
                Toggle("Show lyrics", isOn: $model.lyricsEnabled)
                if let display = model.displays.first(where: \.isMain) ?? model.displays.first {
                    Picker("Lyric animation", selection: model.styleBinding(display)) {
                        ForEach(LyricStyle.singleWord + LyricStyle.wholeLine, id: \.self) { Text($0.name).tag($0) }
                        Text("Off").tag(LyricStyle.off)
                    }
                }
                Picker("Font", selection: $model.lyricFont) {
                    ForEach(LyricFont.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Colour", selection: $model.lyricColor) {
                    ForEach(Array(LyricColors.all.enumerated()), id: \.offset) { index, colour in
                        Text(colour.name).tag(index)
                    }
                }
                LabeledContent("Size") { Slider(value: $model.lyricScale, in: 0.7...1.4).labelsHidden() }
                Picker("Position", selection: $model.lyricPosition) {
                    ForEach(LyricPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("Opacity") { Slider(value: $model.lyricsOpacity, in: 0.25...1).labelsHidden() }
                Toggle("Show next line", isOn: $model.upNext)
                Toggle("Hide lyrics while paused", isOn: $model.hideWhenPaused)
            }

            Section("Displays") {
                Picker("Layout", selection: $model.displayMode) {
                    ForEach(DisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if model.displays.count > 1 {
                    ForEach(model.displays) { display in
                        Picker(display.isMain ? "Main display" : display.name, selection: model.styleBinding(display)) {
                            ForEach(LyricStyle.singleWord + LyricStyle.wholeLine, id: \.self) { Text($0.name).tag($0) }
                            Text("Off").tag(LyricStyle.off)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SoundTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Listen to") {
                Picker("Audio source", selection: $model.audioSource) {
                    ForEach(AudioSource.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(model.audioStatus).font(.caption).foregroundStyle(.secondary)
            }
            Section("Reaction") {
                LabeledContent("Sensitivity") {
                    Slider(value: $model.sensitivity, in: 0.4...2.5) { Text("Sensitivity") }.labelsHidden()
                }
                LabeledContent("Reactivity") {
                    Slider(value: $model.intensity, in: 0.3...2.0) { Text("Reactivity") }.labelsHidden()
                }
                Text("Sensitivity is how loud the music needs to be; reactivity is how wildly the visuals move.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct GlowTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                EdgeGlowPreview(brightness: model.glowBrightness, width: model.glowWidth,
                                speed: model.glowSpeed, particles: model.glowParticles)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 12, trailing: 0))
            } header: {
                Text("LIVE PREVIEW")
            }
            Section("Shape the light") {
                GlowSliderRow(title: "Brightness", value: $model.glowBrightness, range: 0...2, suffix: "%", multiplier: 100)
                GlowSliderRow(title: "Width", value: $model.glowWidth, range: 0.3...3, suffix: "×", multiplier: 1)
                GlowSliderRow(title: "Speed", value: $model.glowSpeed, range: 0.2...6, suffix: "×", multiplier: 1)
                Toggle("Sparkle particles", isOn: $model.glowParticles)
                Toggle("Rest the glow when no music is playing", isOn: $model.glowFollowsMusic)
                Text("The edge light follows your lyric palette. Choose Album Artwork under Lyrics → Colours to match each song.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct GlowSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let suffix: String
    let multiplier: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.1f%@", value * multiplier, suffix))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
        }
        .padding(.vertical, 3)
    }
}

private struct EdgeGlowPreview: View {
    let brightness: Double
    let width: Double
    let speed: Double
    let particles: Bool
    private let cyan = Color(red: 0.24, green: 0.78, blue: 1.0)
    private let violet = Color(red: 0.63, green: 0.42, blue: 1.0)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color(red: 0.025, green: 0.035, blue: 0.065))
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(LinearGradient(colors: [cyan.opacity(0.15 + min(brightness, 2) * 0.30), violet.opacity(0.16 + min(brightness, 2) * 0.28), cyan.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: CGFloat(max(1, width * 2.2)))
                .shadow(color: cyan.opacity(min(brightness, 2) * 0.34), radius: CGFloat(5 + width * 5))
                .shadow(color: violet.opacity(min(brightness, 2) * 0.28), radius: CGFloat(10 + width * 9))
            VStack(spacing: 7) {
                Text("VOXELPULSE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(2.5)
                    .foregroundStyle(.white.opacity(0.38))
                Text("feel the moment")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: cyan.opacity(0.55 * min(brightness, 2)), radius: 8 + width * 3)
                    .shadow(color: violet.opacity(0.38 * min(brightness, 2)), radius: 18 + width * 5)
                Text("LET THE MUSIC MOVE YOU")
                    .font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(2)
                    .foregroundStyle(.white.opacity(0.36))
            }
            if particles {
                GeometryReader { proxy in
                    ForEach(0..<12, id: \.self) { i in
                        Circle()
                            .fill(i.isMultiple(of: 2) ? cyan.opacity(0.8) : violet.opacity(0.8))
                            .frame(width: i.isMultiple(of: 3) ? 3 : 2, height: i.isMultiple(of: 3) ? 3 : 2)
                            .position(x: proxy.size.width * CGFloat((i * 37 % 91 + 4)) / 100,
                                      y: proxy.size.height * CGFloat((i * 23 % 77 + 10)) / 100)
                            .shadow(color: cyan.opacity(0.8), radius: 5)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: 154)
        .overlay(alignment: .bottomTrailing) {
            Text(String(format: "%.1f× SPEED", speed))
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(1)
                .foregroundStyle(.white.opacity(0.42))
                .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

private struct PerformanceTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Quality") {
                Picker("Resolution", selection: $model.quality) {
                    ForEach(Quality.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Frame rate", selection: $model.fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                    Text("120 fps (ProMotion)").tag(120)
                }
            }
            Section("Saving energy") {
                Toggle("Slow down when no music is playing", isOn: $model.energySaver)
                Toggle("Pause on battery or Low Power Mode", isOn: $model.pauseOnBattery)
                Toggle("Pause the wallpaper", isOn: $model.paused)
                Text("The wallpaper also stops drawing whenever a full-screen app covers it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct GeneralTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open at login", isOn: $model.launchAtLogin)
                if let e = model.loginError { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Section("Keyboard shortcuts (work in any app)") {
                Toggle("Enable shortcuts", isOn: $model.hotkeys)
                Grid(alignment: .leading, verticalSpacing: 4) {
                    shortcut("⌃⌥ →", "Next scene")
                    shortcut("⌃⌥ ←", "Previous scene")
                    shortcut("⌃⌥ L", "Show or hide lyrics")
                    shortcut("⌃⌥ S", "Next lyric style on every display")
                    shortcut("⌃⌥ [  /  ⌃⌥ ]", "Lyrics later / earlier")
                    shortcut("⌃⌥ P", "Pause or resume the wallpaper")
                    shortcut("⌃⌥ ,", "Open these settings")
                    shortcut("⌃⌥ T", "Tap to Sync")
                    shortcut("⌃⌥ Space", "Play / pause the music")
                    shortcut("⌃⌥ N  /  ⌃⌥ B", "Next / previous song")
                }
                .font(.callout)
                .opacity(model.hotkeys ? 1 : 0.4)
            }
            Section("Permissions") {
                permission("System audio", model.audioStatus, pane: "Privacy_ScreenCapture")
                permission("Control of Music", model.musicAccess, pane: "Privacy_Automation")
            }
            Section("Updates") {
                LabeledContent("Version", value: Updater.shared.currentVersion)
                if !model.updateStatus.isEmpty {
                    Text(model.updateStatus).font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Check for updates automatically", isOn: $model.autoUpdate)
                Button("Check Now") { model.onAction?(.checkUpdates) }
            }
            Section("Start over") {
                Button("Reset All Settings…", role: .destructive) { model.onAction?(.resetAll) }
            }
        }
        .formStyle(.grouped)
    }

    private func shortcut(_ keys: String, _ what: String) -> some View {
        GridRow {
            Text(keys).monospaced().foregroundStyle(.secondary)
            Text(what)
        }
    }

    private func permission(_ name: String, _ status: String, pane: String) -> some View {
        LabeledContent(name) {
            HStack {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Button("Open Settings") { model.onAction?(.openPrivacy(pane)) }
            }
        }
    }
}

// MARK: - Window

@MainActor
final class SettingsWindowController {
    let model = SettingsModel()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "VoxelPulse Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 760, height: 860))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        model.reload()
        // Show a Dock icon while Settings is open, so ⌘-Tab can find it.
        _ = NSApp.setActivationPolicy(.regular)
        if closeObserver == nil, let w = window {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { _ = NSApp.setActivationPolicy(.accessory) }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
