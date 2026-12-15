import Foundation

enum AudioSource: String, CaseIterable {
    case system, microphone, off

    var title: String {
        switch self {
        case .system: return "System Audio (Spotify, Music, browser…)"
        case .microphone: return "Microphone"
        case .off: return "None (ambient animation)"
        }
    }
}

struct SceneInfo {
    let name: String
    /// Which scene the shader draws.
    let shader: Int
}

enum Scenes {
    static let all: [SceneInfo] = [
        SceneInfo(name: "Aura", shader: 6),
        SceneInfo(name: "Silk", shader: 8),
        SceneInfo(name: "Liquid", shader: 9),
        SceneInfo(name: "Bokeh Lights", shader: 10),
        SceneInfo(name: "Aurora", shader: 11),
        SceneInfo(name: "Waves", shader: 12),
        SceneInfo(name: "Nebula", shader: 13),
        SceneInfo(name: "Album Glow", shader: 14),
        SceneInfo(name: "Neon Avenue (voxel)", shader: 0),
        SceneInfo(name: "Pulse Terrain (voxel)", shader: 1),
        SceneInfo(name: "Spectrum Field (voxel)", shader: 2),
        SceneInfo(name: "Bass Tunnel (voxel)", shader: 3),
        SceneInfo(name: "Resonance Orb (voxel)", shader: 4),
        SceneInfo(name: "Voxel Rain (voxel)", shader: 5),
        // New in 1.7. Added at the end so saved scene choices keep their place.
        SceneInfo(name: "Ripple Planet (voxel)", shader: 15),
        SceneInfo(name: "Kaleidoscope", shader: 16),
        SceneInfo(name: "Vortex", shader: 17),
    ]
}

/// How the background scene is laid out over several displays.
enum DisplayMode: String, CaseIterable {
    case same, different, span

    var title: String {
        switch self {
        case .same: return "Same Scene on Every Display"
        case .different: return "Different Scene per Display"
        case .span: return "Span One Scene Across Displays"
        }
    }
}

/// What a display shows of the lyrics.
enum LyricStyle: String, CaseIterable {
    // One word at a time, big in the middle.
    case spotlight, slam, streak, tilt, bounce, ripple, aperture, shatter, springy, ticker
    case neon, flip, wave, cinematic
    // The whole line, animated word by word.
    case line, karaoke, marker, typewriter, collage, cloud, chroma, stars, tunnel, scroll
    case gradient, poster, journal, newspaper, article
    case off

    // The public picker intentionally exposes only the strongest, most distinct modes.
    static let singleWord: [LyricStyle] = [.spotlight, .streak, .wave, .neon, .cinematic]
    static let wholeLine: [LyricStyle] = [.karaoke, .gradient, .stars, .article]
    static let legacyWholeLine: Set<LyricStyle> = [
        .line, .marker, .typewriter, .collage, .cloud, .chroma, .tunnel, .scroll,
        .poster, .journal, .newspaper
    ]

    /// Short name, e.g. "Neon".
    var name: String { String(title.split(separator: ":").first ?? Substring(title)) }

    /// What the style does, e.g. "glowing sign that flickers on".
    var detail: String {
        let parts = title.split(separator: ":", maxSplits: 1)
        return parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
    }

    var title: String {
        switch self {
        case .neon: return "Neon: glowing sign that flickers on"
        case .flip: return "Flip: words flip over in 3D"
        case .wave: return "Wave: letters rise on a wave"
        case .cinematic: return "Cinematic: film-title type with a focus pull"
        case .newspaper: return "Newspaper: every line is front-page news"
        case .article: return "Article: each line highlighted inside a magazine page"
        case .journal: return "Notebook: handwritten on a notebook page"
        case .gradient: return "Gradient: words fill with flowing colour"
        case .poster: return "Poster: words stack like a gig poster"
        case .spotlight: return "Spotlight: big word, trail above"
        case .slam: return "Slam: words crash in and shake"
        case .streak: return "Streak: words rush up with motion blur"
        case .tilt: return "Tilt: slanted words slide across"
        case .bounce: return "Bounce: words drop and bounce"
        case .ripple: return "Ripple: echoes ring out from each word"
        case .aperture: return "Aperture: words open from a circle"
        case .shatter: return "Shatter: letters fly apart and regroup"
        case .springy: return "Springy: letters pop one by one"
        case .ticker: return "Ticker: words stream sideways"
        case .line: return "Line Builder: the line grows word by word"
        case .karaoke: return "Karaoke: verse with a sliding box"
        case .marker: return "Marker: highlighter sweeps the line"
        case .typewriter: return "Typewriter: typed as it's sung"
        case .collage: return "Collage: cut-out paper words"
        case .cloud: return "Word Cloud: words scattered around"
        case .chroma: return "Chroma: RGB-split glitch on each word"
        case .stars: return "Stars: words joined like constellations"
        case .tunnel: return "Tunnel: lines fly in from the depths"
        case .scroll: return "Scroll: the whole song rolls by"
        case .off: return "No Lyrics"
        }
    }
}


/// A visual mode is a complete pairing of a background scene and lyric treatment.
struct VisualMode: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let scene: Int
    let lyrics: LyricStyle
    let symbol: String

    static let all: [VisualMode] = [
        .init(id: "aurora", name: "Aurora", description: "Soft flowing colour with floating words", scene: 4, lyrics: .wave, symbol: "sparkles"),
        .init(id: "neon", name: "Neon City", description: "Voxel city lights with glowing lyrics", scene: 8, lyrics: .neon, symbol: "sun.max.fill"),
        .init(id: "deep-space", name: "Deep Space", description: "Nebula atmosphere with connected words", scene: 6, lyrics: .stars, symbol: "sparkles"),
        .init(id: "liquid", name: "Liquid", description: "Fluid motion with fast-moving words", scene: 2, lyrics: .streak, symbol: "drop.fill"),
        .init(id: "cinema", name: "Cinema", description: "Slow cinematic backdrop and titles", scene: 3, lyrics: .cinematic, symbol: "film"),
        .init(id: "pulse", name: "Pulse", description: "Reactive waves with bold lyric hits", scene: 5, lyrics: .spotlight, symbol: "waveform.path"),
        .init(id: "karaoke", name: "Karaoke", description: "Atmospheric backdrop with sing-along lines", scene: 0, lyrics: .karaoke, symbol: "text.quote"),
        .init(id: "album", name: "Album Glow", description: "Artwork-inspired colour with gradient lyrics", scene: 7, lyrics: .gradient, symbol: "opticaldisc"),
        .init(id: "article", name: "Article", description: "Lyrics highlighted inside magazine pages", scene: 0, lyrics: .article, symbol: "newspaper")
    ]
}

/// Where lyrics are drawn.
enum LyricsLayer: String, CaseIterable {
    case desktop, floating

    var title: String {
        switch self {
        case .desktop: return "On the Desktop (behind windows)"
        case .floating: return "Floating (above windows, click-through)"
        }
    }
}

/// Typefaces for the lyrics.
enum LyricFont: String, CaseIterable {
    case rounded, serif, mono, condensed, marker

    var title: String {
        switch self {
        case .rounded: return "Rounded"
        case .serif: return "Classic Serif"
        case .mono: return "Typewriter Mono"
        case .condensed: return "Tall Condensed"
        case .marker: return "Hand-drawn Marker"
        }
    }
}

/// Where on screen the lyrics sit.
enum LyricPosition: String, CaseIterable {
    case upper, center, lower

    var title: String {
        switch self {
        case .upper: return "Upper Third"
        case .center: return "Centre"
        case .lower: return "Lower Third"
        }
    }

    /// Vertical shift as a fraction of the screen height.
    var offset: CGFloat {
        switch self {
        case .upper: return 0.17
        case .center: return 0
        case .lower: return -0.2
        }
    }
}

/// One-tap layouts for two (or more) displays.
enum DualPreset: String, CaseIterable {
    case single, duo, visualsAndLyrics, panorama, mirror

    var title: String {
        switch self {
        case .single: return "One Screen"
        case .duo: return "Duo"
        case .visualsAndLyrics: return "Visuals + Lyrics"
        case .panorama: return "Panorama"
        case .mirror: return "Mirror"
        }
    }

    var detail: String {
        switch self {
        case .single: return "Lyrics and visuals on the main screen only. Other screens keep their normal desktop picture."
        case .duo: return "Main screen: one big word at a time. Other screen: the whole line."
        case .visualsAndLyrics: return "Main screen: visuals only. Other screen: karaoke lyrics."
        case .panorama: return "One background stretched across both screens, lyrics on each."
        case .mirror: return "Both screens show exactly the same thing."
        }
    }

    var icon: String {
        switch self {
        case .single: return "display"
        case .duo: return "rectangle.split.2x1"
        case .visualsAndLyrics: return "sparkles.tv"
        case .panorama: return "pano"
        case .mirror: return "rectangle.on.rectangle"
        }
    }
}

/// Lyric colour themes. Hue 0…1; nil = take the colours from the album artwork.
enum LyricColors {
    static let all: [(name: String, hue: Double?)] = [
        ("Album Artwork", nil),
        ("Violet", 0.76), ("Magenta", 0.88), ("Gold", 0.12), ("Cyan", 0.52),
        ("Lime", 0.25), ("Blue", 0.62), ("Red", 0.0), ("Jade", 0.43),
        ("Orange", 0.07), ("Yellow", 0.15), ("Orchid", 0.83), ("Green", 0.33),
    ]
}

enum Palettes {
    static let all: [(name: String, hue: Float)] = [
        ("Synthwave", 0.00),
        ("Ember", 0.12),
        ("Acid", 0.30),
        ("Ocean", 0.50),
        ("Ultraviolet", 0.72),
    ]
}

enum Quality: Int, CaseIterable {
    case battery = 0, balanced = 1, sharp = 2

    var title: String {
        switch self {
        case .battery: return "Battery Saver"
        case .balanced: return "Balanced"
        case .sharp: return "Retina"
        }
    }

    /// Fraction of the native backing resolution we render at.
    var renderScale: CGFloat {
        switch self {
        case .battery: return 0.33
        case .balanced: return 0.5
        case .sharp: return 1.0
        }
    }
}

final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "sceneV2": 0,
            "audioSource": AudioSource.system.rawValue,
            "sensitivity": 1.0,
            "intensity": 1.0,
            "quality": Quality.balanced.rawValue,
            "fps": 60,
            "autoCycle": false,
            "cycleMinutes": 5,
            "palette": 0,
            "driftColors": true,
            "paused": false,
            "pauseOnBattery": false,
            "displayMode": DisplayMode.same.rawValue,
            "lyricsEnabled": true,
            "lyricOffset": 0.0,
            "lyricColor": 0,
            "lyricsLayer": LyricsLayer.desktop.rawValue,
            "glowBrightness": 1.0,
            "glowWidth": 1.0,
            "glowSpeed": 1.0,
            "glowParticles": true,
            "lyricFont": LyricFont.rounded.rawValue,
            "lyricScale": 1.0,
            "lyricPosition": LyricPosition.center.rawValue,
            "upNext": false,
            "autoLatency": true,
            "sceneEverySong": false,
            "backgroundBrightness": 1.0,
            "animationSpeed": 1.0,
            "lyricsOpacity": 1.0,
            "sceneOnDrop": false,
            "syncedOnly": false,
            "glowFollowsMusic": true,
            "dualPreset": DualPreset.duo.rawValue,
            "shuffleStyles": false,
            "hideWhenPaused": true,
            "energySaver": true,
            "hotkeys": true,
        ])
    }

    var scene: Int {
        get { min(max(d.integer(forKey: "sceneV2"), 0), Scenes.all.count - 1) }
        set { d.set(newValue, forKey: "sceneV2") }
    }
    var audioSource: AudioSource {
        get { AudioSource(rawValue: d.string(forKey: "audioSource") ?? "") ?? .system }
        set { d.set(newValue.rawValue, forKey: "audioSource") }
    }
    var sensitivity: Float {
        get { d.float(forKey: "sensitivity") }
        set { d.set(newValue, forKey: "sensitivity") }
    }
    var intensity: Float {
        get { d.float(forKey: "intensity") }
        set { d.set(newValue, forKey: "intensity") }
    }
    var quality: Quality {
        get { Quality(rawValue: d.integer(forKey: "quality")) ?? .balanced }
        set { d.set(newValue.rawValue, forKey: "quality") }
    }
    var fps: Int {
        get { d.integer(forKey: "fps") }
        set { d.set(newValue, forKey: "fps") }
    }
    var autoCycle: Bool {
        get { d.bool(forKey: "autoCycle") }
        set { d.set(newValue, forKey: "autoCycle") }
    }
    var cycleMinutes: Int {
        get { max(1, d.integer(forKey: "cycleMinutes")) }
        set { d.set(newValue, forKey: "cycleMinutes") }
    }
    var palette: Int {
        get { min(max(d.integer(forKey: "palette"), 0), Palettes.all.count - 1) }
        set { d.set(newValue, forKey: "palette") }
    }
    var driftColors: Bool {
        get { d.bool(forKey: "driftColors") }
        set { d.set(newValue, forKey: "driftColors") }
    }
    var paused: Bool {
        get { d.bool(forKey: "paused") }
        set { d.set(newValue, forKey: "paused") }
    }
    var pauseOnBattery: Bool {
        get { d.bool(forKey: "pauseOnBattery") }
        set { d.set(newValue, forKey: "pauseOnBattery") }
    }
    var displayMode: DisplayMode {
        get { DisplayMode(rawValue: d.string(forKey: "displayMode") ?? "") ?? .same }
        set { d.set(newValue.rawValue, forKey: "displayMode") }
    }
    var lyricsEnabled: Bool {
        get { d.bool(forKey: "lyricsEnabled") }
        set { d.set(newValue, forKey: "lyricsEnabled") }
    }
    /// Seconds added to the playback position (positive = lyrics earlier).
    var lyricOffset: Double {
        get { d.double(forKey: "lyricOffset") }
        set { d.set(newValue, forKey: "lyricOffset") }
    }

    var lyricColor: Int {
        get { min(max(d.integer(forKey: "lyricColor"), 0), LyricColors.all.count - 1) }
        set { d.set(newValue, forKey: "lyricColor") }
    }
    var lyricsLayer: LyricsLayer {
        get { LyricsLayer(rawValue: d.string(forKey: "lyricsLayer") ?? "") ?? .desktop }
        set { d.set(newValue.rawValue, forKey: "lyricsLayer") }
    }
    /// Edge glow: 0 = off.
    var glowBrightness: Float {
        get { d.float(forKey: "glowBrightness") }
        set { d.set(newValue, forKey: "glowBrightness") }
    }
    var glowWidth: Float {
        get { d.float(forKey: "glowWidth") }
        set { d.set(newValue, forKey: "glowWidth") }
    }
    var glowSpeed: Float {
        get { d.float(forKey: "glowSpeed") }
        set { d.set(newValue, forKey: "glowSpeed") }
    }
    var glowParticles: Bool {
        get { d.bool(forKey: "glowParticles") }
        set { d.set(newValue, forKey: "glowParticles") }
    }

    var lyricFont: LyricFont {
        get { LyricFont(rawValue: d.string(forKey: "lyricFont") ?? "") ?? .rounded }
        set { d.set(newValue.rawValue, forKey: "lyricFont") }
    }
    /// Text size multiplier (0.7…1.4).
    var lyricScale: Double {
        get { min(1.4, max(0.7, d.double(forKey: "lyricScale"))) }
        set { d.set(newValue, forKey: "lyricScale") }
    }
    var lyricPosition: LyricPosition {
        get { LyricPosition(rawValue: d.string(forKey: "lyricPosition") ?? "") ?? .center }
        set { d.set(newValue.rawValue, forKey: "lyricPosition") }
    }
    /// Show the next line faintly under single-word styles.
    private func clamped(_ key: String, _ lo: Double, _ hi: Double) -> Double {
        min(max(d.double(forKey: key), lo), hi)
    }

    /// Background brightness multiplier (0.4 = dim, 1.4 = bright).
    var backgroundBrightness: Double {
        get { clamped("backgroundBrightness", 0.3, 1.5) }
        set { d.set(newValue, forKey: "backgroundBrightness") }
    }

    /// How fast the backgrounds move (0.3 = slow motion, 2 = double speed).
    var animationSpeed: Double {
        get { clamped("animationSpeed", 0.25, 2.5) }
        set { d.set(newValue, forKey: "animationSpeed") }
    }

    /// Opacity of the lyrics (0.3…1).
    var lyricsOpacity: Double {
        get { clamped("lyricsOpacity", 0.25, 1) }
        set { d.set(newValue, forKey: "lyricsOpacity") }
    }

    /// Jump to a new background when the music drops (a big surge after a quiet part).
    var sceneOnDrop: Bool {
        get { d.bool(forKey: "sceneOnDrop") }
        set { d.set(newValue, forKey: "sceneOnDrop") }
    }

    /// Hide lyrics whose word timing would only be estimated.
    var syncedOnly: Bool {
        get { d.bool(forKey: "syncedOnly") }
        set { d.set(newValue, forKey: "syncedOnly") }
    }

    /// Fade the edge glow out while no music is playing.
    var glowFollowsMusic: Bool {
        get { d.bool(forKey: "glowFollowsMusic") }
        set { d.set(newValue, forKey: "glowFollowsMusic") }
    }

    /// Forgets every setting (keeps imported lyrics and the lyrics cache).
    func resetAll() {
        if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id) }
    }

    /// Switch to a different background whenever the song changes.
    var sceneEverySong: Bool {
        get { d.bool(forKey: "sceneEverySong") }
        set { d.set(newValue, forKey: "sceneEverySong") }
    }

    var dualPreset: DualPreset? {
        get { DualPreset(rawValue: d.string(forKey: "dualPreset") ?? "") }
        set { d.set(newValue?.rawValue ?? "", forKey: "dualPreset") }
    }

    /// Shift lyrics later by the speakers'/headphones' delay (Bluetooth is ~0.2 s behind).
    var autoLatency: Bool {
        get { d.bool(forKey: "autoLatency") }
        set { d.set(newValue, forKey: "autoLatency") }
    }

    /// Extra timing correction per song, set with "Tap to Sync" (seconds, by track id).
    func songOffset(_ id: String) -> Double { (d.dictionary(forKey: "songOffsets")?[id] as? Double) ?? 0 }
    func setSongOffset(_ value: Double, for id: String) {
        var map = d.dictionary(forKey: "songOffsets") ?? [:]
        map[id] = abs(value) < 0.01 ? nil : value
        d.set(map, forKey: "songOffsets")
    }

    var upNext: Bool {
        get { d.bool(forKey: "upNext") }
        set { d.set(newValue, forKey: "upNext") }
    }
    /// Pick a random lyric style for each display on every new song.
    var shuffleStyles: Bool {
        get { d.bool(forKey: "shuffleStyles") }
        set { d.set(newValue, forKey: "shuffleStyles") }
    }
    var hideWhenPaused: Bool {
        get { d.bool(forKey: "hideWhenPaused") }
        set { d.set(newValue, forKey: "hideWhenPaused") }
    }
    /// Drop to a low frame rate when no music has played for a while.
    var energySaver: Bool {
        get { d.bool(forKey: "energySaver") }
        set { d.set(newValue, forKey: "energySaver") }
    }
    var hotkeys: Bool {
        get { d.bool(forKey: "hotkeys") }
        set { d.set(newValue, forKey: "hotkeys") }
    }

    /// Lyric style per display, keyed by the display's lasting ID. Earlier
    /// versions keyed it by the display's name, which two identical monitors
    /// share; that entry is still read when the display has none of its own.
    /// Defaults: Spotlight on the main display and Karaoke on secondary displays.
    func lyricStyle(forDisplay key: String, legacyName: String? = nil, isMain: Bool) -> LyricStyle {
        let map = d.dictionary(forKey: "lyricStyles") as? [String: String] ?? [:]
        if let raw = map[key] ?? legacyName.flatMap({ map[$0] }), let style = LyricStyle(rawValue: raw) {
            // Keep old preference files readable while retiring the unused style pile.
            if style == .off || LyricStyle.singleWord.contains(style) || LyricStyle.wholeLine.contains(style) { return style }
            return LyricStyle.legacyWholeLine.contains(style) ? .karaoke : .spotlight
        }
        return isMain ? .spotlight : .karaoke
    }

    func setLyricStyle(_ style: LyricStyle, forDisplay key: String) {
        var map = d.dictionary(forKey: "lyricStyles") as? [String: String] ?? [:]
        map[key] = style.rawValue
        d.set(map, forKey: "lyricStyles")
    }
}
