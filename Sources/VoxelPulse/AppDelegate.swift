import AppKit
import AVFoundation
import IOKit.ps
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings.shared
    private let analyzer = AudioAnalyzer()
    private var engine: RenderEngine!
    private var windows: [WallpaperWindow] = []
    private var statusItem: NSStatusItem!

    private var capture: AudioCapture?
    private var audioStatus = "Starting…"

    private let nowPlaying = NowPlayingMonitor()
    private let lyrics = LyricsController()
    private var lyricsTimer: Timer?

    private var cycleTimer: Timer?
    private var powerTimer: Timer?
    private var screensAsleep = false
    private var onBattery = false

    private let settingsWindow = SettingsWindowController()
    private var lastTrackID: String?
    private var lastSoundAt = CACurrentMediaTime()
    private var savingEnergy = false
    private var statusTick = 0
    private var outputLatency = 0.0
    private var lastDropCount = 0
    private var appliedLyricsOpacity: Double = -1

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            engine = try RenderEngine(analyzer: analyzer)
        } catch {
            let alert = NSAlert()
            alert.messageText = "VoxelPulse can't start"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        analyzer.sensitivity = settings.sensitivity
        setUpStatusItem()
        rebuildWindows()
        startAudio()
        scheduleCycle()
        startLyrics()
        Updater.shared.scheduleChecks()
        setUpSettingsWindow()
        registerHotKeys()
        outputLatency = OutputLatency.current()
        refreshStatusIcon()
        // First launch: open the simple settings with a short welcome.
        if !UserDefaults.standard.bool(forKey: "welcomeOpened") {
            UserDefaults.standard.set(true, forKey: "welcomeOpened")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.openSettings() }
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(screensChanged),
                       name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(occlusionChanged),
                       name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        nc.addObserver(self, selector: #selector(updatePauseState),
                       name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)

        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wc.addObserver(self, selector: #selector(screensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wc.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wc.addObserver(self, selector: #selector(screensDidWake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        powerTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPowerSource() }
        }
        checkPowerSource()
    }

    func applicationWillTerminate(_ notification: Notification) {
        nowPlaying.stop()
        capture?.stop()
    }

    // MARK: Windows

    @objc private func screensChanged() {
        rebuildWindows()
    }

    private func rebuildWindows() {
        windows.forEach { $0.hideAll() }
        windows = NSScreen.screens.map { screen in
            let w = WallpaperWindow(screen: screen, engine: engine)
            w.wallpaperView.renderScale = settings.quality.renderScale
            w.wallpaperView.preferredFramesPerSecond = savingEnergy ? min(20, settings.fps) : settings.fps
            w.showAll()
            return w
        }
        makeDisplayNamesUnique()
        applyDisplaySetup()
        updatePauseState()
    }

    /// Two monitors of the same model share a name, and in rare cases (no serial
    /// number) an ID too. Number the repeats so each display keeps its own
    /// settings and can be told apart in menus: "DELL U2720Q", "DELL U2720Q (2)".
    private func makeDisplayNamesUnique() {
        var keys: [String: Int] = [:], names: [String: Int] = [:]
        for w in windows {
            let k = (keys[w.displayKey] ?? 0) + 1
            keys[w.displayKey] = k
            if k > 1 { w.displayKey += "#\(k)" }
            let n = (names[w.displayName] ?? 0) + 1
            names[w.displayName] = n
            w.displayLabel = n > 1 ? "\(w.displayName) (\(n))" : w.displayName
        }
    }

    /// The lyric style saved for a display.
    private func lyricStyle(for w: WallpaperWindow) -> LyricStyle {
        settings.lyricStyle(forDisplay: w.displayKey, legacyName: w.displayName, isMain: w.isMainDisplay)
    }

    private func displayInfos() -> [DisplayInfo] {
        windows.map { DisplayInfo(id: $0.displayKey, name: $0.displayLabel, legacyName: $0.displayName, isMain: $0.isMainDisplay) }
    }

    /// Applies the multi-display mode and each display's lyric style.
    private func applyDisplaySetup() {
        let screens = NSScreen.screens
        let canvas = screens.reduce(CGRect.null) { $0.union($1.frame) }
        for (i, w) in windows.enumerated() {
            let frame = screens.indices.contains(i) ? screens[i].frame : w.frame
            switch settings.displayMode {
            case .same:
                w.wallpaperView.sceneOffset = 0
                w.wallpaperView.spanRect = nil
            case .different:
                w.wallpaperView.sceneOffset = i
                w.wallpaperView.spanRect = nil
            case .span:
                w.wallpaperView.sceneOffset = 0
                w.wallpaperView.spanRect = frame.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
                w.wallpaperView.spanCanvas = canvas.size
            }
            w.lyricsView.style = settings.lyricsEnabled
                ? lyricStyle(for: w)
                : .off
            w.lyricsWindow.setLayer(settings.lyricsLayer)
            // One Screen mode: other displays keep their normal desktop picture.
            if settings.dualPreset == .single && !w.isMainDisplay {
                w.hideAll()
            } else if !w.isVisible {
                w.showAll()
            }
        }
    }

    // MARK: Lyrics

    private func startLyrics() {
        // NowPlayingMonitor always calls back on the main thread.
        nowPlaying.onUpdate = { [weak self] np in
            MainActor.assumeIsolated { self?.lyrics.update(np) }
        }
        nowPlaying.start()
        lyricsTimer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickLyrics() }
        }
        RunLoop.main.add(lyricsTimer!, forMode: .common)
    }

    /// Lyric colours: the picked colour, or the album artwork's colours.
    private func currentPalette() -> LyricPalette {
        if let hue = LyricColors.all[settings.lyricColor].hue {
            return LyricPalette.from(main: hue, support: hue + 0.5)
        }
        if let album = nowPlaying.current?.albumHues {
            return LyricPalette.from(main: album.0, support: album.1)
        }
        return LyricPalette.from(hue: engine.uniforms.hue)
    }

    private func tickLyrics() {
        trackEnergy()
        refreshSettingsStatus()
        if statusTick % 90 == 0 { outputLatency = OutputLatency.current() }
        if let id = lyrics.track?.id, id != lastTrackID {
            let first = lastTrackID == nil
            lastTrackID = id
            if settings.shuffleStyles && settings.lyricsEnabled { shuffleLyricStyles() }
            if settings.sceneEverySong && !first { nextScene() }
        }
        // New background on the drop.
        if engine.dropCount != lastDropCount {
            lastDropCount = engine.dropCount
            if settings.sceneOnDrop { nextScene() }
        }
        engine.setArtwork(nowPlaying.current?.artwork, track: nowPlaying.current?.id)
        if appliedLyricsOpacity != settings.lyricsOpacity {
            appliedLyricsOpacity = settings.lyricsOpacity
            windows.forEach { $0.lyricsWindow.alphaValue = CGFloat(settings.lyricsOpacity) }
        }
        let palette = currentPalette()
        engine.glowColors = (LyricPalette.rgb(palette.current), LyricPalette.rgb(palette.history))
        guard settings.lyricsEnabled else {
            engine.lyricsVisible = false
            return
        }
        let frame = lyrics.frame(offset: totalOffset(), hideWhenPaused: settings.hideWhenPaused, syncedOnly: settings.syncedOnly)
        let floating = settings.lyricsLayer == .floating
        var visible = false
        for w in windows where floating || !w.wallpaperView.isPaused {
            w.lyricsView.render(frame, beat: engine.uniforms.beat, palette: palette)
            visible = visible || w.lyricsView.isShowingLyrics
        }
        engine.lyricsVisible = visible
    }

    /// A random style on each display for the new song (not saved).
    private func shuffleLyricStyles() {
        let pool = LyricStyle.singleWord + LyricStyle.wholeLine
        var last: LyricStyle?
        for w in windows {
            var pick = pool.randomElement() ?? .spotlight
            while pick == last && pool.count > 1 { pick = pool.randomElement() ?? .spotlight }
            last = pick
            w.lyricsView.style = pick
        }
    }

    /// Energy saver: after 30 s without music, draw at 20 fps.
    private func trackEnergy() {
        let now = CACurrentMediaTime()
        if analyzer.secondsSinceInput < 1.5 && analyzer.snapshot().level > 0.03 { lastSoundAt = now }
        let saving = settings.energySaver && now - lastSoundAt > 30
        if saving != savingEnergy {
            savingEnergy = saving
            applyFrameRate()
        }
    }

    private func applyFrameRate() {
        let fps = savingEnergy ? min(20, settings.fps) : settings.fps
        windows.forEach { $0.wallpaperView.preferredFramesPerSecond = fps }
    }

    @objc private func occlusionChanged() { updatePauseState() }
    @objc private func screensDidSleep() { screensAsleep = true; updatePauseState() }
    @objc private func screensDidWake() { screensAsleep = false; updatePauseState() }

    private func checkPowerSource() {
        let snapshot = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(snapshot).takeUnretainedValue() as String
        let battery = type == kIOPMBatteryPowerKey
        if battery != onBattery {
            onBattery = battery
            updatePauseState()
        }
    }

    @objc private func updatePauseState() {
        let globalPause = settings.paused
            || screensAsleep
            || (settings.pauseOnBattery && onBattery)
            || ProcessInfo.processInfo.isLowPowerModeEnabled && settings.pauseOnBattery
        for w in windows {
            // Stop drawing when a full-screen app or Space hides the desktop.
            let hidden = !w.occlusionState.contains(.visible)
            w.wallpaperView.isPaused = globalPause || hidden
        }
    }

    // MARK: Audio

    private func startAudio() {
        capture?.stop()
        capture = nil
        analyzer.reset()

        switch settings.audioSource {
        case .off:
            audioStatus = "Audio off: ambient mode"
        case .system:
            let c = SystemAudioCapture(analyzer: analyzer)
            do {
                try c.start()
                capture = c
                audioStatus = "Listening to system audio"
            } catch {
                audioStatus = "⚠︎ \(error.localizedDescription)"
            }
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    guard self.settings.audioSource == .microphone else { return }
                    guard granted else {
                        self.audioStatus = "⚠︎ Microphone access was denied"
                        return
                    }
                    let c = MicrophoneCapture(analyzer: self.analyzer)
                    do {
                        try c.start()
                        self.capture = c
                        self.audioStatus = "Listening to the microphone"
                    } catch {
                        self.audioStatus = "⚠︎ \(error.localizedDescription)"
                    }
                }
            }
            audioStatus = "Waiting for microphone permission…"
        }
    }

    // MARK: Scene cycling

    private func scheduleCycle() {
        cycleTimer?.invalidate()
        cycleTimer = nil
        guard settings.autoCycle else { return }
        cycleTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(settings.cycleMinutes * 60), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.nextScene() }
        }
    }

    @objc private func nextScene() {
        setScene((settings.scene + 1) % Scenes.all.count)
    }

    private func setScene(_ index: Int) {
        settings.scene = index
        engine.switchScene(to: index)
    }

    // MARK: Menu

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        refreshStatusIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // What's playing
        let np = nowPlaying.current
        let head = NSMenuItem(title: np.map { "♪ \($0.title) — \($0.artist)" } ?? "VoxelPulse", action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        if let e = nowPlaying.lastError {
            let warn = NSMenuItem(title: "⚠︎ \(e)", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
        }
        if np != nil {
            menu.addItem(item(np?.isPlaying == true ? "Pause Music" : "Play Music", #selector(musicPlayPause)))
            menu.addItem(item("Next Song", #selector(musicNext)))
            menu.addItem(item("Previous Song", #selector(musicPrevious)))
        } else {
            menu.addItem(item("Open Apple Music", #selector(openMusic)))
        }
        menu.addItem(.separator())

        // Lyrics essentials
        let show = item("Show Lyrics", #selector(toggleLyrics), key: "l")
        show.state = settings.lyricsEnabled ? .on : .off
        menu.addItem(show)
        menu.addItem(item("Tap to Sync  (⌃⌥T as a line starts)", #selector(tapSync), key: "t"))
        menu.addItem(.separator())

        // Background
        let bg = NSMenuItem(title: "Background: \(Scenes.all[settings.scene].name)", action: nil, keyEquivalent: "")
        let bgMenu = NSMenu()
        for (i, scene) in Scenes.all.enumerated() {
            func voxel(_ shader: Int) -> Bool { shader < 6 || shader == 15 }
            if i > 0 && voxel(scene.shader) != voxel(Scenes.all[i - 1].shader) { bgMenu.addItem(.separator()) }
            let it = NSMenuItem(title: scene.name, action: #selector(pickScene(_:)), keyEquivalent: i < 9 ? "\(i + 1)" : "")
            it.tag = i
            it.target = self
            it.state = settings.scene == i ? .on : .off
            bgMenu.addItem(it)
        }
        bg.submenu = bgMenu
        menu.addItem(bg)
        menu.addItem(item("Next Background", #selector(nextScene), key: "n"))

        // Screens
        let screens = NSMenuItem(title: "Screens", action: nil, keyEquivalent: "")
        let scMenu = NSMenu()
        for (i, p) in DualPreset.allCases.enumerated() {
            let it = NSMenuItem(title: p.title, action: #selector(pickPreset(_:)), keyEquivalent: "")
            it.tag = i
            it.target = self
            it.state = settings.dualPreset == p ? .on : .off
            it.toolTip = p.detail
            it.isEnabled = windows.count > 1 || p == .single
            scMenu.addItem(it)
        }
        screens.submenu = scMenu
        menu.addItem(screens)
        menu.addItem(.separator())

        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(item(settings.paused ? "Resume Wallpaper" : "Pause Wallpaper", #selector(togglePause), key: "p"))
        if let r = Updater.shared.available {
            menu.addItem(item("Install Update \(r.version)…", #selector(installUpdate)))
        }
        if !lyrics.plainText.isEmpty {
            menu.addItem(item("Copy Lyrics", #selector(copyLyrics)))
        }
        let more = NSMenuItem(title: "More", action: nil, keyEquivalent: "")
        let moreMenu = NSMenu()
        fillMoreMenu(moreMenu)
        more.submenu = moreMenu
        menu.addItem(more)
        menu.addItem(.separator())
        menu.addItem(item("Quit VoxelPulse", #selector(quit), key: "q"))
    }

    /// Everything else, for people who like menus.
    private func fillMoreMenu(_ menu: NSMenu) {

        let status = NSMenuItem(title: audioStatus, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        menu.addItem(lyricsMenu())
        menu.addItem(glowMenu())
        menu.addItem(displayMenu())
        menu.addItem(.separator())

        // Scenes
        for (i, scene) in Scenes.all.enumerated() {
            let item = NSMenuItem(title: scene.name, action: #selector(pickScene(_:)), keyEquivalent: "")
            item.tag = i
            item.state = settings.scene == i ? .on : .off
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(item("Next Scene", #selector(nextScene)))
        let cycle = submenu("Auto-Cycle Scenes", options: [("Off", 0), ("Every minute", 1), ("Every 5 minutes", 5), ("Every 15 minutes", 15)],
                            selected: settings.autoCycle ? settings.cycleMinutes : 0, action: #selector(pickCycle(_:)))
        menu.addItem(cycle)
        menu.addItem(.separator())

        // Look & sound
        menu.addItem(submenu("Audio Source", options: AudioSource.allCases.enumerated().map { ($1.title, $0) },
                             selected: AudioSource.allCases.firstIndex(of: settings.audioSource) ?? 0,
                             action: #selector(pickAudio(_:))))
        menu.addItem(submenu("Sensitivity", options: [("Low", 60), ("Normal", 100), ("High", 160), ("Extreme", 250)],
                             selected: Int((settings.sensitivity * 100).rounded()), action: #selector(pickSensitivity(_:))))
        menu.addItem(submenu("Reactivity", options: [("Subtle", 50), ("Normal", 100), ("Wild", 160)],
                             selected: Int((settings.intensity * 100).rounded()), action: #selector(pickIntensity(_:))))
        let palette = submenu("Palette", options: Palettes.all.enumerated().map { ($1.name, $0) },
                              selected: settings.palette, action: #selector(pickPalette(_:)))
        palette.submenu?.addItem(.separator())
        let drift = item("Slowly Drift Colours", #selector(toggleDrift))
        drift.state = settings.driftColors ? .on : .off
        palette.submenu?.addItem(drift)
        menu.addItem(palette)
        menu.addItem(.separator())

        // Performance
        menu.addItem(submenu("Quality", options: Quality.allCases.map { ($0.title, $0.rawValue) },
                             selected: settings.quality.rawValue, action: #selector(pickQuality(_:))))
        menu.addItem(submenu("Frame Rate", options: [("30 fps", 30), ("60 fps", 60), ("120 fps (ProMotion)", 120)],
                             selected: settings.fps, action: #selector(pickFPS(_:))))
        let battery = item("Pause on Battery / Low Power", #selector(toggleBatteryPause))
        battery.state = settings.pauseOnBattery ? .on : .off
        menu.addItem(battery)
                menu.addItem(.separator())

        menu.addItem(updatesMenu())
        menu.addItem(.separator())

        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
    }

    private func lyricsMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Lyrics", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let status = NSMenuItem(title: nowPlaying.lastError ?? lyrics.status, action: nil, keyEquivalent: "")
        status.isEnabled = false
        sub.addItem(status)
        sub.addItem(.separator())

        let show = item("Show Lyrics", #selector(toggleLyrics))
        show.state = settings.lyricsEnabled ? .on : .off
        sub.addItem(show)
        sub.addItem(.separator())

        // One style picker per display.
        for (i, w) in windows.enumerated() {
            let label = w.isMainDisplay ? "\(w.displayLabel) (main)" : w.displayLabel
            let current = lyricStyle(for: w)
            let m = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            let styles = NSMenu()
            let groups: [(String, [LyricStyle])] = [("Kinetic", LyricStyle.singleWord),
                                                    ("Composed", LyricStyle.wholeLine),
                                                    ("", [.off])]
            for (g, (heading, list)) in groups.enumerated() {
                if g > 0 { styles.addItem(.separator()) }
                if !heading.isEmpty {
                    let h = NSMenuItem(title: heading, action: nil, keyEquivalent: "")
                    h.isEnabled = false
                    styles.addItem(h)
                }
                for style in list {
                    let k = LyricStyle.allCases.firstIndex(of: style) ?? 0
                    let it = NSMenuItem(title: style.title, action: #selector(pickLyricStyle(_:)), keyEquivalent: "")
                    it.target = self
                    it.tag = i * 100 + k
                    it.state = style == current ? .on : .off
                    styles.addItem(it)
                }
            }
            m.submenu = styles
            sub.addItem(m)
        }
        sub.addItem(.separator())

        let offset = settings.lyricOffset
        let timing = NSMenuItem(title: String(format: "Timing: %+.2f s", offset), action: nil, keyEquivalent: "")
        timing.isEnabled = false
        sub.addItem(timing)
        let earlier = item("Show Lyrics Earlier", #selector(lyricsEarlier), key: "]")
        let later = item("Show Lyrics Later", #selector(lyricsLater), key: "[")
        sub.addItem(earlier)
        sub.addItem(later)
        sub.addItem(item("Reset Timing", #selector(lyricsResetTiming)))
        sub.addItem(.separator())

        sub.addItem(submenu("Lyric Colours", options: LyricColors.all.enumerated().map { ($1.name, $0) },
                            selected: settings.lyricColor, action: #selector(pickLyricColor(_:))))
        sub.addItem(submenu("Show Lyrics", options: LyricsLayer.allCases.enumerated().map { ($1.title, $0) },
                            selected: LyricsLayer.allCases.firstIndex(of: settings.lyricsLayer) ?? 0,
                            action: #selector(pickLyricsLayer(_:))))
        sub.addItem(.separator())
        sub.addItem(item("Search Lyrics Again", #selector(refetchLyrics)))
        sub.addItem(item("Import Lyrics for This Song…", #selector(importLyrics)))
        parent.submenu = sub
        return parent
    }

    private func glowMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Edge Glow", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        func add(_ title: String, _ options: [(String, Int)], _ value: Float, _ action: Selector) {
            let m = submenu(title, options: options, selected: Int((value * 100).rounded()), action: action)
            sub.addItem(m)
        }
        add("Brightness", [("Off", 0), ("Soft", 50), ("Normal", 100), ("Bright", 170)], settings.glowBrightness, #selector(pickGlowBrightness(_:)))
        add("Width", [("Thin", 50), ("Normal", 100), ("Wide", 180), ("Huge", 300)], settings.glowWidth, #selector(pickGlowWidth(_:)))
        add("Speed", [("Slow", 40), ("Normal", 100), ("Fast", 250), ("Hyper", 600)], settings.glowSpeed, #selector(pickGlowSpeed(_:)))
        let particles = item("Sparkles", #selector(toggleGlowParticles))
        particles.state = settings.glowParticles ? .on : .off
        sub.addItem(particles)
        parent.submenu = sub
        return parent
    }

    private func updatesMenu() -> NSMenuItem {
        let up = Updater.shared
        let parent = NSMenuItem(title: up.available != nil ? "Update Available ✦" : "Updates", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let version = NSMenuItem(title: "VoxelPulse \(up.currentVersion)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        sub.addItem(version)
        if !up.status.isEmpty {
            let st = NSMenuItem(title: up.status, action: nil, keyEquivalent: "")
            st.isEnabled = false
            sub.addItem(st)
        }
        sub.addItem(.separator())
        if let r = up.available {
            sub.addItem(item("Install Version \(r.version)…", #selector(installUpdate)))
        }
        sub.addItem(item("Check for Updates…", #selector(checkForUpdates), key: "u"))
        let auto = item("Check Automatically", #selector(toggleAutoUpdate))
        auto.state = up.autoCheck ? .on : .off
        sub.addItem(auto)
        parent.submenu = sub
        return parent
    }

    @objc private func checkForUpdates() {
        Task { await Updater.shared.check(userInitiated: true) }
    }

    @objc private func installUpdate() {
        guard let r = Updater.shared.available else { return }
        Updater.shared.offer(r)
    }

    @objc private func toggleAutoUpdate() { Updater.shared.autoCheck.toggle() }

    private func displayMenu() -> NSMenuItem {
        submenu("Display Setup", options: DisplayMode.allCases.enumerated().map { ($1.title, $0) },
                selected: DisplayMode.allCases.firstIndex(of: settings.displayMode) ?? 0,
                action: #selector(pickDisplayMode(_:)))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func submenu(_ title: String, options: [(String, Int)], selected: Int, action: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (name, tag) in options {
            let i = NSMenuItem(title: name, action: action, keyEquivalent: "")
            i.tag = tag
            i.target = self
            i.state = tag == selected ? .on : .off
            sub.addItem(i)
        }
        parent.submenu = sub
        return parent
    }

    // MARK: Actions

    @objc private func pickScene(_ sender: NSMenuItem) { setScene(sender.tag) }

    @objc private func toggleLyrics() {
        settings.lyricsEnabled.toggle()
        applyDisplaySetup()
    }

    @objc private func pickLyricStyle(_ sender: NSMenuItem) {
        let i = sender.tag / 100, k = sender.tag % 100
        guard windows.indices.contains(i), LyricStyle.allCases.indices.contains(k) else { return }
        settings.setLyricStyle(LyricStyle.allCases[k], forDisplay: windows[i].displayKey)
        if !settings.lyricsEnabled { settings.lyricsEnabled = true }
        applyDisplaySetup()
    }

    @objc private func pickLyricColor(_ sender: NSMenuItem) { settings.lyricColor = sender.tag }

    @objc private func pickLyricsLayer(_ sender: NSMenuItem) {
        settings.lyricsLayer = LyricsLayer.allCases[sender.tag]
        applyDisplaySetup()
    }

    @objc private func pickGlowBrightness(_ sender: NSMenuItem) { settings.glowBrightness = Float(sender.tag) / 100 }
    @objc private func pickGlowWidth(_ sender: NSMenuItem) { settings.glowWidth = Float(sender.tag) / 100 }
    @objc private func pickGlowSpeed(_ sender: NSMenuItem) { settings.glowSpeed = Float(sender.tag) / 100 }
    @objc private func toggleGlowParticles() { settings.glowParticles.toggle() }

    @objc private func importLyrics() {
        guard let track = lyrics.track else {
            let a = NSAlert()
            a.messageText = "Play a song in Apple Music first"
            a.informativeText = "Imported lyrics are saved for the song that's playing."
            a.runModal()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Lyrics for “\(track.title)”"
        panel.message = "Choose an .lrc file (timed) or a .txt file (plain lyrics)."
        panel.allowedContentTypes = [.plainText, .text, .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            try lyrics.importLyrics(text)
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't import those lyrics"
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }

    @objc private func lyricsEarlier() {
        settings.lyricOffset = min(2, settings.lyricOffset + 0.1)
        showTimingHUD()
    }
    @objc private func lyricsLater() {
        settings.lyricOffset = max(-2, settings.lyricOffset - 0.1)
        showTimingHUD()
    }

    private func showTimingHUD() {
        let o = settings.lyricOffset
        let text = abs(o) < 0.05 ? "Lyrics timing: normal"
            : String(format: "Lyrics %.1f s %@", abs(o), o > 0 ? "earlier" : "later")
        HUD.shared.show(text, symbol: "metronome")
    }

    // MARK: Music controls

    @objc private func musicPlayPause() { nowPlaying.send(.playPause) }
    @objc private func musicNext() { nowPlaying.send(.next) }
    @objc private func musicPrevious() { nowPlaying.send(.previous) }
    @objc private func openMusic() { nowPlaying.openMusic() }

    @objc private func copyLyrics() {
        let text = lyrics.plainText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        HUD.shared.show("Lyrics copied", symbol: "doc.on.doc")
    }

    /// Clears every setting and restarts VoxelPulse.
    private func resetAllSettings() {
        let a = NSAlert()
        a.messageText = "Reset all settings?"
        a.informativeText = "VoxelPulse restarts with its original settings. Your imported lyrics are kept."
        a.addButton(withTitle: "Reset")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        settings.resetAll()
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
    @objc private func lyricsResetTiming() { settings.lyricOffset = 0 }

    @objc private func pickDisplayMode(_ sender: NSMenuItem) {
        settings.displayMode = DisplayMode.allCases[sender.tag]
        applyDisplaySetup()
    }

    @objc private func pickCycle(_ sender: NSMenuItem) {
        settings.autoCycle = sender.tag > 0
        if sender.tag > 0 { settings.cycleMinutes = sender.tag }
        scheduleCycle()
    }

    @objc private func pickAudio(_ sender: NSMenuItem) {
        settings.audioSource = AudioSource.allCases[sender.tag]
        startAudio()
    }

    @objc private func pickSensitivity(_ sender: NSMenuItem) {
        settings.sensitivity = Float(sender.tag) / 100
        analyzer.sensitivity = settings.sensitivity
    }

    @objc private func pickIntensity(_ sender: NSMenuItem) {
        settings.intensity = Float(sender.tag) / 100
    }

    @objc private func pickPalette(_ sender: NSMenuItem) { settings.palette = sender.tag }

    @objc private func toggleDrift() { settings.driftColors.toggle() }

    @objc private func pickQuality(_ sender: NSMenuItem) {
        settings.quality = Quality(rawValue: sender.tag) ?? .balanced
        windows.forEach { $0.wallpaperView.renderScale = settings.quality.renderScale }
    }

    @objc private func pickFPS(_ sender: NSMenuItem) {
        settings.fps = sender.tag
        applyFrameRate()
    }

    @objc private func toggleBatteryPause() {
        settings.pauseOnBattery.toggle()
        updatePauseState()
    }

    @objc private func togglePause() {
        settings.paused.toggle()
        updatePauseState()
        refreshStatusIcon()
    }

    /// The menu-bar icon shows when the wallpaper is paused.
    private func refreshStatusIcon() {
        let name = settings.paused ? "pause.circle" : "cube.transparent"
        statusItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "VoxelPulse")
    }

    // MARK: Sync

    /// Lyric timing in use: your nudges, this song's Tap-to-Sync, minus the speaker delay.
    private func totalOffset() -> Double {
        baseOffset() + (lyrics.track.map { settings.songOffset($0.id) } ?? 0)
    }

    private func baseOffset() -> Double {
        settings.lyricOffset - (settings.autoLatency ? outputLatency : 0)
    }

    @objc private func tapSync() {
        guard let track = lyrics.track else {
            settingsWindow.model.syncFeedback = "Play a song in Apple Music first."
            return
        }
        guard let value = lyrics.tapSyncOffset(base: baseOffset(), current: totalOffset()) else {
            settingsWindow.model.syncFeedback = "No line starts near here. Tap right as a line begins."
            return
        }
        let change = value - settings.songOffset(track.id)
        settings.setSongOffset(value, for: track.id)
        let feedback: String
        if abs(change) < 0.05 {
            feedback = "✓ Already in sync."
        } else {
            feedback = String(format: "✓ Synced: lyrics moved %.1f s %@.", abs(change), change > 0 ? "earlier" : "later")
        }
        settingsWindow.model.syncFeedback = feedback
        refreshSettingsStatus(force: true)
    }

    private func resetSongSync() {
        if let id = lyrics.track?.id { settings.setSongOffset(0, for: id) }
        settingsWindow.model.syncFeedback = "Timing reset."
        refreshSettingsStatus(force: true)
    }

    // MARK: Screen presets

    @objc private func pickPreset(_ sender: NSMenuItem) {
        guard DualPreset.allCases.indices.contains(sender.tag) else { return }
        applyPreset(DualPreset.allCases[sender.tag])
    }

    private func applyPreset(_ p: DualPreset) {
        settings.dualPreset = p
        if !settings.lyricsEnabled { settings.lyricsEnabled = true }
        let main = windows.first(where: { $0.isMainDisplay })
        for w in windows {
            let isMain = w === main
            let style: LyricStyle
            switch p {
            case .single: style = isMain ? .spotlight : .off
            case .duo: style = isMain ? .spotlight : .karaoke
            case .visualsAndLyrics: style = isMain ? .off : .karaoke
            case .panorama: style = isMain ? .spotlight : .karaoke
            case .mirror: style = main.map { lyricStyle(for: $0) } ?? .spotlight
            }
            settings.setLyricStyle(style, forDisplay: w.displayKey)
        }
        switch p {
        case .panorama: settings.displayMode = .span
        default: settings.displayMode = .same
        }
        applyDisplaySetup()
        updatePauseState()
        settingsWindow.model.dualPreset = p
        settingsWindow.model.setDisplays(displayInfos())
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func refetchLyrics() { lyrics.refetch() }

    // MARK: Settings window

    @objc private func openSettings() {
        settingsWindow.model.setDisplays(displayInfos())
        refreshSettingsStatus(force: true)
        settingsWindow.show()
    }

    private func setUpSettingsWindow() {
        let m = settingsWindow.model
        m.onChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case .scene: self.engine.switchScene(to: self.settings.scene)
            case .audio: self.startAudio()
            case .display: self.applyDisplaySetup()
            case .render:
                self.windows.forEach { $0.wallpaperView.renderScale = self.settings.quality.renderScale }
                if !self.settings.energySaver { self.savingEnergy = false }
                self.applyFrameRate()
            case .cycle: self.scheduleCycle()
            case .hotkeys: self.registerHotKeys()
            case .pause: self.updatePauseState()
            case .sensitivity: self.analyzer.sensitivity = self.settings.sensitivity
            case .other: break
            }
        }
        m.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .importLyrics: self.importLyrics()
            case .refetchLyrics: self.lyrics.refetch()
            case .checkUpdates: Task { await Updater.shared.check(userInitiated: true) }
            case .tapSync: self.tapSync()
            case .media(let c): self.nowPlaying.send(c)
            case .openMusic: self.nowPlaying.openMusic()
            case .resetAll: self.resetAllSettings()
            case .resetSongSync: self.resetSongSync()
            case .preset(let p): self.applyPreset(p)
            case .openPrivacy(let pane):
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    /// Keeps the open Settings window's status lines current (twice a second).
    private func refreshSettingsStatus(force: Bool = false) {
        statusTick += 1
        guard force || (settingsWindow.isVisible && statusTick % 15 == 0) else { return }
        let m = settingsWindow.model
        if let np = nowPlaying.current {
            let v = "\(np.title) — \(np.artist)"
            if m.nowPlaying != v { m.nowPlaying = v }
        }
        let ls = nowPlaying.lastError ?? lyrics.status
        if m.lyricsStatus != ls { m.lyricsStatus = ls }
        let audio = savingEnergy ? audioStatus + " · energy saver on (no music)" : audioStatus
        if m.audioStatus != audio { m.audioStatus = audio }
        let music: String
        if let e = nowPlaying.lastError { music = e }
        else if nowPlaying.current != nil { music = "Allowed ✓" }
        else { music = "Allowed once Music is playing" }
        if m.musicAccess != music { m.musicAccess = music }
        if m.updateStatus != Updater.shared.status { m.updateStatus = Updater.shared.status }
        var info: [String] = []
        if let id = lyrics.track?.id {
            let so = settings.songOffset(id)
            if abs(so) >= 0.05 { info.append(String(format: "This song: %.1f s %@", abs(so), so > 0 ? "earlier" : "later")) }
        }
        if abs(settings.lyricOffset) >= 0.05 {
            info.append(String(format: "All songs: %.1f s %@", abs(settings.lyricOffset), settings.lyricOffset > 0 ? "earlier" : "later"))
        }
        if settings.autoLatency && outputLatency >= 0.03 {
            info.append(String(format: "Speaker delay: %.2f s (corrected)", outputLatency))
        }
        let infoText = info.isEmpty ? "No timing changes." : info.joined(separator: " · ")
        if m.syncInfo != infoText { m.syncInfo = infoText }
        let trackID = nowPlaying.current?.id
        if m.artworkTrack != trackID {
            m.artworkTrack = trackID
            m.artwork = nowPlaying.current?.artwork.flatMap { NSImage(data: $0) }
            m.syncFeedback = ""
        }
        if m.musicProblem != nowPlaying.lastError { m.musicProblem = nowPlaying.lastError }
        if let np = nowPlaying.current, np.duration > 0 {
            m.progress = min(1, max(0, np.positionNow() / np.duration))
            m.elapsedText = Self.clock(np.positionNow()) + " / " + Self.clock(np.duration)
        } else {
            m.progress = 0
            m.elapsedText = ""
        }
        if m.isPlaying != (nowPlaying.current?.isPlaying ?? false) { m.isPlaying = nowPlaying.current?.isPlaying ?? false }
        let badge = lyrics.timing.badge
        if m.timingBadge != badge { m.timingBadge = badge }
        m.reload()
    }

    private static func clock(_ t: Double) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Keyboard shortcuts

    private func registerHotKeys() {
        HotKeys.shared.unregisterAll()
        guard settings.hotkeys else { return }
        HotKeys.shared.register([
            .init(keyCode: HotKeys.Key.right, label: "Next scene") { [weak self] in
                guard let self else { return }
                self.nextScene()
                HUD.shared.show(Scenes.all[self.settings.scene].name, symbol: "photo.on.rectangle")
            },
            .init(keyCode: HotKeys.Key.left, label: "Previous scene") { [weak self] in
                guard let self else { return }
                self.setScene((self.settings.scene + Scenes.all.count - 1) % Scenes.all.count)
                HUD.shared.show(Scenes.all[self.settings.scene].name, symbol: "photo.on.rectangle")
            },
            .init(keyCode: HotKeys.Key.l, label: "Toggle lyrics") { [weak self] in
                guard let self else { return }
                self.toggleLyrics()
                HUD.shared.show(self.settings.lyricsEnabled ? "Lyrics on" : "Lyrics off", symbol: "quote.bubble")
            },
            .init(keyCode: HotKeys.Key.s, label: "Next lyric style") { [weak self] in self?.cycleLyricStyles() },
            .init(keyCode: HotKeys.Key.rightBracket, label: "Lyrics earlier") { [weak self] in self?.lyricsEarlier() },
            .init(keyCode: HotKeys.Key.leftBracket, label: "Lyrics later") { [weak self] in self?.lyricsLater() },
            .init(keyCode: HotKeys.Key.p, label: "Pause") { [weak self] in
                guard let self else { return }
                self.togglePause()
                HUD.shared.show(self.settings.paused ? "Wallpaper paused" : "Wallpaper playing",
                                symbol: self.settings.paused ? "pause.fill" : "play.fill")
            },
            .init(keyCode: HotKeys.Key.comma, label: "Settings") { [weak self] in self?.openSettings() },
            .init(keyCode: HotKeys.Key.t, label: "Tap to Sync") { [weak self] in
                guard let self else { return }
                self.tapSync()
                HUD.shared.show(self.settingsWindow.model.syncFeedback, symbol: "hand.tap.fill")
            },
            .init(keyCode: HotKeys.Key.space, label: "Play/Pause music") { [weak self] in self?.musicPlayPause() },
            .init(keyCode: HotKeys.Key.n, label: "Next song") { [weak self] in self?.musicNext() },
            .init(keyCode: HotKeys.Key.b, label: "Previous song") { [weak self] in self?.musicPrevious() },
        ])
    }

    /// Moves every display to the next lyric style and saves it.
    private func cycleLyricStyles() {
        let all = LyricStyle.singleWord + LyricStyle.wholeLine
        for w in windows {
            let cur = lyricStyle(for: w)
            let i = all.firstIndex(of: cur) ?? -1
            settings.setLyricStyle(all[(i + 1) % all.count], forDisplay: w.displayKey)
        }
        if !settings.lyricsEnabled { settings.lyricsEnabled = true }
        applyDisplaySetup()
        if let main = windows.first(where: { $0.isMainDisplay }) {
            HUD.shared.show(lyricStyle(for: main).title, symbol: "textformat")
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
