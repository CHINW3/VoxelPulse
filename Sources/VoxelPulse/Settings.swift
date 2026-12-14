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
}

enum Scenes {
    static let all: [SceneInfo] = [
        SceneInfo(name: "Neon Avenue"),
        SceneInfo(name: "Pulse Terrain"),
        SceneInfo(name: "Spectrum Field"),
        SceneInfo(name: "Bass Tunnel"),
        SceneInfo(name: "Resonance Orb"),
        SceneInfo(name: "Voxel Rain"),
        SceneInfo(name: "Aura (lyrics backdrop)"),
        SceneInfo(name: "Warp (lyrics backdrop)"),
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
    // The whole line, animated word by word.
    case line, karaoke, marker, typewriter, collage, cloud, chroma, stars, tunnel, scroll
    case off

    static let singleWord: [LyricStyle] = [.spotlight, .slam, .streak, .tilt, .bounce, .ripple, .aperture, .shatter, .springy, .ticker]
    static let wholeLine: [LyricStyle] = [.line, .karaoke, .marker, .typewriter, .collage, .cloud, .chroma, .stars, .tunnel, .scroll]

    var title: String {
        switch self {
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
            "scene": 6,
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
        ])
    }

    var scene: Int {
        get { min(max(d.integer(forKey: "scene"), 0), Scenes.all.count - 1) }
        set { d.set(newValue, forKey: "scene") }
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

    /// Lyric style per display, keyed by the display's name. Defaults: the main
    /// display gets Spotlight, the others get Line Builder.
    func lyricStyle(forDisplay name: String, isMain: Bool) -> LyricStyle {
        let map = d.dictionary(forKey: "lyricStyles") as? [String: String] ?? [:]
        if let raw = map[name], let style = LyricStyle(rawValue: raw) { return style }
        return isMain ? .spotlight : .line
    }

    func setLyricStyle(_ style: LyricStyle, forDisplay name: String) {
        var map = d.dictionary(forKey: "lyricStyles") as? [String: String] ?? [:]
        map[name] = style.rawValue
        d.set(map, forKey: "lyricStyles")
    }
}
