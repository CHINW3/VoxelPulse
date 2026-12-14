import AppKit
import ServiceManagement
import SwiftUI

/// A display, as the Settings window lists it.
struct DisplayInfo: Identifiable, Equatable {
    let id: String   // the display's name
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
        for d in list { styles[d.id] = s.lyricStyle(forDisplay: d.id, isMain: d.isMain) }
    }

    func styleBinding(_ d: DisplayInfo) -> Binding<LyricStyle> {
        Binding(
            get: { self.styles[d.id] ?? self.s.lyricStyle(forDisplay: d.id, isMain: d.isMain) },
            set: { new in
                self.s.setLyricStyle(new, forDisplay: d.id)
                self.styles[d.id] = new
                self.onChange?(.display)
            })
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
        .frame(minWidth: 560, minHeight: 560)
    }
}

struct AdvancedSettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView {
            LookTab(model: model).tabItem { Label("Look", systemImage: "cube.transparent") }
            LyricsTab(model: model).tabItem { Label("Lyrics", systemImage: "quote.bubble") }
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

    private var size: Binding<Int> {
        Binding(get: { model.lyricScale < 0.9 ? 0 : (model.lyricScale > 1.12 ? 2 : 1) },
                set: { model.lyricScale = [0.8, 1.0, 1.25][$0] })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                if !welcomeShown { welcome }
                if let problem = model.musicProblem { problemBanner(problem) }
                nowPlayingCard

                card("Background", "photo.on.rectangle") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)], spacing: 10) {
                        ForEach(Array(Scenes.all.enumerated()), id: \.offset) { i, scene in
                            Button { model.scene = i } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: sceneIcon(scene.shader)).font(.title2)
                                    Text(scene.name.replacingOccurrences(of: " (voxel)", with: ""))
                                        .font(.caption).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, minHeight: 58)
                                .background(RoundedRectangle(cornerRadius: 10)
                                    .fill(model.scene == i ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.05)))
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .stroke(model.scene == i ? Color.accentColor : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    LabeledContent("Brightness") {
                        Slider(value: $model.backgroundBrightness, in: 0.3...1.5) { Text("Brightness") }.labelsHidden()
                    }
                    LabeledContent("Speed") {
                        Slider(value: $model.animationSpeed, in: 0.25...2.5) { Text("Speed") }.labelsHidden()
                    }
                    Toggle("New background for every song", isOn: $model.sceneEverySong)
                    Toggle("New background when the beat drops", isOn: $model.sceneOnDrop)
                }

                card("Lyrics", "quote.bubble") {
                    Toggle("Show lyrics", isOn: $model.lyricsEnabled).toggleStyle(.switch)
                    if model.lyricsEnabled {
                        StyleGallery(model: model)
                        HStack {
                            Text("Colour")
                            Spacer()
                            ForEach(Array(LyricColors.all.enumerated()), id: \.offset) { i, c in
                                swatch(i, hue: c.hue)
                            }
                        }
                        Picker("Size", selection: size) {
                            Text("Small").tag(0); Text("Medium").tag(1); Text("Large").tag(2)
                        }
                        .pickerStyle(.segmented)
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
                                    .fill(model.dualPreset == p ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.05)))
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .stroke(model.dualPreset == p ? Color.accentColor : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .disabled(model.displays.count < 2 && p != .single)
                        }
                    }
                }
            }
            .padding(22)
        }
        .background(PremiumBackdrop())
    }

    /// Big gradient title, like an app's welcome screen.
    private var hero: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.75), Color(red: 0.35, green: 0.4, blue: 1)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "waveform").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)
            .shadow(color: Color(red: 0.8, green: 0.3, blue: 1).opacity(0.5), radius: 12, y: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text("VoxelPulse")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.85, green: 0.75, blue: 1)],
                                                    startPoint: .leading, endPoint: .trailing))
                Text("Your music, alive on your desktop")
                    .font(.callout).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
        }
        .padding(.top, 18)
        .padding(.bottom, 4)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Welcome to VoxelPulse", systemImage: "hand.wave.fill").font(.title2.weight(.bold))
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
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.15)))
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
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.04)))
    }

    private func card<Content: View>(_ title: String, _ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .symbolRenderingMode(.hierarchical)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6))
    }

    private func swatch(_ index: Int, hue: Double?) -> some View {
        let selected = model.lyricColor == index
        return Button { model.lyricColor = index } label: {
            ZStack {
                if let hue {
                    Circle().fill(Color(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 1))
                } else {
                    Circle().fill(AngularGradient(colors: [.pink, .orange, .yellow, .green, .blue, .purple, .pink], center: .center))
                    Image(systemName: "photo").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 20, height: 20)
            .overlay(Circle().stroke(selected ? Color.primary : .clear, lineWidth: 2).padding(-3))
        }
        .buttonStyle(.plain)
        .help(LyricColors.all[index].name)
    }
}

private struct LookTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Background") {
                Picker("Scene", selection: $model.scene) {
                    ForEach(Array(Scenes.all.enumerated()), id: \.offset) { i, scene in
                        Text(scene.name).tag(i)
                    }
                }
                Picker("Change scene automatically", selection: $model.cycleMinutes) {
                    Text("Never").tag(0)
                    Text("Every minute").tag(1)
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                }
            }
            Section("Colours") {
                Picker("Scene palette", selection: $model.palette) {
                    ForEach(Array(Palettes.all.enumerated()), id: \.offset) { i, p in Text(p.name).tag(i) }
                }
                Toggle("Slowly drift colours", isOn: $model.driftColors)
            }
            Section("Several displays") {
                Picker("Layout", selection: $model.displayMode) {
                    ForEach(DisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text("Spanning draws one continuous scene across every display.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct LyricsTab: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle("Show lyrics", isOn: $model.lyricsEnabled)
                if !model.nowPlaying.isEmpty {
                    LabeledContent("Now playing", value: model.nowPlaying)
                }
                Text(model.lyricsStatus).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Search Lyrics Again") { model.onAction?(.refetchLyrics) }
                    Button("Import Lyrics for This Song…") { model.onAction?(.importLyrics) }
                }
            }
            Section("Style on each display") {
                ForEach(model.displays) { d in
                    Picker(d.isMain ? "\(d.id) (main)" : d.id, selection: model.styleBinding(d)) {
                        Section("One word at a time") {
                            ForEach(LyricStyle.singleWord, id: \.self) { Text($0.title).tag($0) }
                        }
                        Section("Whole line") {
                            ForEach(LyricStyle.wholeLine, id: \.self) { Text($0.title).tag($0) }
                        }
                        Text(LyricStyle.off.title).tag(LyricStyle.off)
                    }
                }
                Toggle("New random style for every song", isOn: $model.shuffleStyles)
            }
            Section("Text") {
                Picker("Colours", selection: $model.lyricColor) {
                    ForEach(Array(LyricColors.all.enumerated()), id: \.offset) { i, c in Text(c.name).tag(i) }
                }
                Picker("Font", selection: $model.lyricFont) {
                    ForEach(LyricFont.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("Size") {
                    Slider(value: $model.lyricScale, in: 0.7...1.4) { Text("Size") }
                        .labelsHidden()
                }
                Picker("Position", selection: $model.lyricPosition) {
                    ForEach(LyricPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Layer", selection: $model.lyricsLayer) {
                    ForEach(LyricsLayer.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Show the next line underneath", isOn: $model.upNext)
                Toggle("Hide lyrics while the music is paused", isOn: $model.hideWhenPaused)
                Toggle("Only show lyrics with real timing (skip estimated)", isOn: $model.syncedOnly)
                LabeledContent("Opacity") {
                    Slider(value: $model.lyricsOpacity, in: 0.25...1) { Text("Opacity") }.labelsHidden()
                }
            }
            Section("Timing") {
                LabeledContent("Sync") {
                    HStack {
                        Slider(value: $model.lyricOffset, in: -2...2, step: 0.05) { Text("Sync") }
                            .labelsHidden()
                        Text(String(format: "%+.2f s", model.lyricOffset))
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                        Button("Reset") { model.lyricOffset = 0 }
                    }
                }
                Toggle("Make up for speaker/headphone delay (Bluetooth, AirPlay)", isOn: $model.autoLatency)
                Text(model.syncInfo).font(.caption).foregroundStyle(.secondary)
                Text("Words too early? Slide left. Too late? Slide right. Shortcuts: ⌃⌥[ and ⌃⌥].")
                    .font(.caption).foregroundStyle(.secondary)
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
            Section("Light around the edges of each screen") {
                LabeledContent("Brightness") {
                    Slider(value: $model.glowBrightness, in: 0...2) { Text("Brightness") }.labelsHidden()
                }
                LabeledContent("Width") {
                    Slider(value: $model.glowWidth, in: 0.3...3) { Text("Width") }.labelsHidden()
                }
                LabeledContent("Speed") {
                    Slider(value: $model.glowSpeed, in: 0.2...6) { Text("Speed") }.labelsHidden()
                }
                Toggle("Sparkles", isOn: $model.glowParticles)
                Toggle("Rest the glow when no music is playing", isOn: $model.glowFollowsMusic)
                Text("The glow uses the lyric colours. Pick Album Artwork under Lyrics › Colours to match every song.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: .darkAqua)
            w.setContentSize(NSSize(width: 620, height: 720))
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


/// Dark backdrop with slow-moving coloured light, behind the simple settings.
struct PremiumBackdrop: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                Color(red: 0.04, green: 0.03, blue: 0.08)
                blob(Color(red: 1, green: 0.25, blue: 0.7), x: 0.15 + 0.1 * sin(t * 0.13), y: 0.1 + 0.06 * cos(t * 0.11))
                blob(Color(red: 0.3, green: 0.4, blue: 1), x: 0.9 + 0.08 * cos(t * 0.09), y: 0.45 + 0.1 * sin(t * 0.12))
                blob(Color(red: 0.6, green: 0.2, blue: 1), x: 0.3 + 0.1 * cos(t * 0.07), y: 0.95 + 0.05 * sin(t * 0.1))
            }
        }
        .ignoresSafeArea()
    }

    private func blob(_ c: Color, x: Double, y: Double) -> some View {
        GeometryReader { g in
            Circle()
                .fill(RadialGradient(colors: [c.opacity(0.45), c.opacity(0)], center: .center, startRadius: 0, endRadius: 260))
                .frame(width: 520, height: 520)
                .position(x: g.size.width * x, y: g.size.height * y)
                .blur(radius: 30)
        }
    }
}


/// Every lyric style as a card with a little preview. With two displays,
/// a switch at the top chooses which screen you're styling.
struct StyleGallery: View {
    @ObservedObject var model: SettingsModel
    @State private var screen = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.displays.count > 1 {
                Picker("Screen", selection: $screen) {
                    ForEach(Array(model.displays.enumerated()), id: \.offset) { i, d in
                        Text(d.isMain ? "Main screen" : d.id).tag(i)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if let d = model.displays.indices.contains(screen) ? model.displays[screen] : model.displays.first {
                let binding = model.styleBinding(d)
                section("One word at a time", LyricStyle.singleWord, binding)
                section("The whole line", LyricStyle.wholeLine, binding)
            }
        }
    }

    private func section(_ title: String, _ styles: [LyricStyle], _ selection: Binding<LyricStyle>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary).tracking(1.2)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(styles, id: \.self) { st in
                    Button { selection.wrappedValue = st } label: {
                        StyleCard(style: st, selected: selection.wrappedValue == st)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct StyleCard: View {
    let style: LyricStyle
    let selected: Bool

    private let pink = Color(red: 1, green: 0.3, blue: 0.75)
    private let blue = Color(red: 0.35, green: 0.55, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.55))
                preview
            }
            .frame(height: 58)
            Text(style.name).font(.callout.weight(.semibold)).lineLimit(1)
            Text(style.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(selected ? pink.opacity(0.18) : Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selected ? AnyShapeStyle(LinearGradient(colors: [pink, blue], startPoint: .leading, endPoint: .trailing))
                                   : AnyShapeStyle(Color.white.opacity(0.08)), lineWidth: selected ? 2 : 1))
    }

    /// A sample word drawn in the spirit of the style.
    @ViewBuilder private var preview: some View {
        let word = "Shine"
        switch style {
        case .neon:
            Text(word).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .shadow(color: pink, radius: 4).shadow(color: pink, radius: 10).shadow(color: pink.opacity(0.7), radius: 18)
        case .gradient, .chroma:
            Text("let it shine").font(.system(size: 18, weight: .heavy))
                .foregroundStyle(LinearGradient(colors: [pink, .orange, blue], startPoint: .leading, endPoint: .trailing))
        case .cinematic:
            VStack(spacing: 5) {
                Rectangle().fill(pink).frame(width: 60, height: 1)
                Text("S H I N E").font(.system(size: 15, weight: .light, design: .serif)).foregroundStyle(.white)
                Rectangle().fill(pink).frame(width: 60, height: 1)
            }
        case .newspaper:
            ZStack {
                Rectangle().fill(Color(red: 0.93, green: 0.91, blue: 0.85)).frame(width: 96, height: 50)
                VStack(spacing: 1) {
                    Text("The Daily Lyric").font(.custom("Didot-Bold", size: 10))
                    Rectangle().frame(width: 80, height: 1)
                    Text("LET IT SHINE").font(.custom("Didot-Bold", size: 13))
                }
                .foregroundStyle(.black)
            }
            .rotationEffect(.degrees(-4))
        case .journal:
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.98, green: 0.95, blue: 0.88))
                    .frame(width: 92, height: 46).rotationEffect(.degrees(-3))
                Text("let it shine").font(.custom("Noteworthy-Bold", size: 15))
                    .foregroundStyle(Color(red: 0.1, green: 0.14, blue: 0.38)).rotationEffect(.degrees(-3))
            }
        case .poster:
            VStack(spacing: -3) {
                Text("LET").font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                Text("it").font(.system(size: 10, weight: .medium)).foregroundStyle(blue)
                Text("SHINE").font(.system(size: 18, weight: .black)).foregroundStyle(pink)
            }
        case .flip:
            Text(word).font(.system(size: 24, weight: .heavy)).foregroundStyle(pink)
                .rotation3DEffect(.degrees(28), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        case .wave, .springy:
            HStack(spacing: 0) {
                ForEach(Array(word.enumerated()), id: \.offset) { i, ch in
                    Text(String(ch)).font(.system(size: 22, weight: .heavy, design: .rounded))
                        .foregroundStyle(i % 2 == 0 ? Color.white : pink)
                        .offset(y: CGFloat(sin(Double(i) * 1.2)) * 5)
                }
            }
        case .tilt:
            Text(word).font(.system(size: 24, weight: .heavy)).foregroundStyle(blue).rotationEffect(.degrees(-8))
        case .streak:
            ZStack {
                ForEach(1..<4) { k in
                    Text(word).font(.system(size: 24, weight: .heavy)).foregroundStyle(pink.opacity(0.25 / Double(k)))
                        .offset(y: CGFloat(-k * 6)).blur(radius: CGFloat(k))
                }
                Text(word).font(.system(size: 24, weight: .heavy)).foregroundStyle(pink)
            }
        case .karaoke, .marker:
            HStack(spacing: 4) {
                Text("let").foregroundStyle(.white.opacity(0.5))
                Text("it").padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 3).fill(style == .karaoke ? Color.yellow : pink))
                    .foregroundStyle(.black)
                Text("shine").foregroundStyle(.white.opacity(0.5))
            }
            .font(.system(size: 15, weight: .bold))
        case .line, .typewriter, .scroll, .tunnel, .stars, .collage, .cloud:
            HStack(spacing: 4) {
                Text("let it").foregroundStyle(blue)
                Text("shine").foregroundStyle(pink)
            }
            .font(.system(size: 16, weight: .bold, design: style == .typewriter ? .monospaced : .rounded))
        case .off:
            Image(systemName: "eye.slash").foregroundStyle(.secondary)
        default:
            Text(word).font(.system(size: 24, weight: .heavy)).foregroundStyle(.white)
                .shadow(color: blue.opacity(0.6), radius: 8)
        }
    }
}
