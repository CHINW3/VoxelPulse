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
    enum Action { case importLyrics, refetchLyrics, checkUpdates, openPrivacy(String) }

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

    var body: some View {
        TabView {
            LookTab(model: model).tabItem { Label("Look", systemImage: "cube.transparent") }
            LyricsTab(model: model).tabItem { Label("Lyrics", systemImage: "quote.bubble") }
            SoundTab(model: model).tabItem { Label("Sound", systemImage: "waveform") }
            GlowTab(model: model).tabItem { Label("Edge Glow", systemImage: "rectangle.dashed") }
            PerformanceTab(model: model).tabItem { Label("Performance", systemImage: "gauge.with.dots.needle.33percent") }
            GeneralTab(model: model).tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(minWidth: 640, minHeight: 560)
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

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "VoxelPulse Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 680, height: 620))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
