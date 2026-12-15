import AppKit
import Foundation

/// What is playing right now, sampled from the player app.
struct NowPlaying: Equatable {
    var id: String          // stable per track (Music persistent ID)
    var title: String
    var artist: String
    var album: String
    var duration: Double    // seconds
    var position: Double    // seconds, at `sampledAt`
    var sampledAt: CFTimeInterval
    var isPlaying: Bool
    var source: String      // "Music" or "Spotify"
    /// Lyrics stored in the Music library for this track (plain, untimed), if any.
    var libraryLyrics: String?
    /// The two most vivid hues (0…1) of the album artwork, if it has any colour.
    var albumHues: (Double, Double)?
    /// The album cover image (Apple Music only).
    var artwork: Data?

    /// Playback position extrapolated to now.
    func positionNow(_ now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        isPlaying ? position + (now - sampledAt) : position
    }

    static func == (a: NowPlaying, b: NowPlaying) -> Bool {
        a.id == b.id && a.isPlaying == b.isPlaying
    }
}

/// Polls Apple Music (first) and Spotify (fallback) with AppleScript.
/// Apple Music also posts a distributed notification on every play/pause/skip,
/// which triggers an immediate refresh so lyrics react instantly.
final class NowPlayingMonitor: NSObject {
    static let musicID = "com.apple.Music"
    static let spotifyID = "com.spotify.client"

    /// Called on the main thread whenever a fresh sample arrives (nil = nothing playing).
    var onUpdate: ((NowPlaying?) -> Void)?
    private(set) var current: NowPlaying?
    private(set) var lastError: String?

    private let queue = DispatchQueue(label: "app.voxelpulse.nowplaying", qos: .userInitiated)
    private var timer: Timer?
    private var musicScript: NSAppleScript?
    private var spotifyScript: NSAppleScript?
    private var lyricsScript: NSAppleScript?
    private var lyricsCache: [String: String] = [:]
    private var artworkScript: NSAppleScript?
    private var hueCache: [String: [Double]] = [:]
    private var artCache: [String: Data] = [:]
    private var polling = false

    private static let sep = "\u{1E}"

    // Returns: id, title, artist, album, duration (s), position (s), state
    private static let musicSource = """
    tell application id "com.apple.Music"
        set s to player state as text
        if s is "stopped" then return "stopped"
        set t to current track
        set d to (character id 30)
        set pid to ""
        try
            set pid to persistent ID of t
        end try
        return pid & d & (name of t) & d & (artist of t) & d & (album of t) & d & ((duration of t) as text) & d & ((player position) as text) & d & s
    end tell
    """

    private static let musicLyricsSource = """
    tell application id "com.apple.Music"
        try
            return lyrics of current track
        on error
            return ""
        end try
    end tell
    """

    private static let artworkSource = """
    tell application id "com.apple.Music"
        try
            return raw data of artwork 1 of current track
        on error
            return ""
        end try
    end tell
    """

    private static let spotifySource = """
    tell application id "com.spotify.client"
        set s to player state as text
        if s is "stopped" then return "stopped"
        set t to current track
        set d to (character id 30)
        return (id of t) & d & (name of t) & d & (artist of t) & d & (album of t) & d & (((duration of t) / 1000) as text) & d & ((player position) as text) & d & s
    end tell
    """

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.poll() }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playerInfoChanged),
            name: NSNotification.Name("com.apple.Music.playerInfo"), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playerInfoChanged),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        poll()
    }

    enum Command: String {
        case playPause = "playpause"
        case next = "next track"
        case previous = "previous track"
    }

    /// Play/pause, next or previous in whichever player is in use.
    func send(_ command: Command) {
        let spotify = current?.source == "Spotify"
        let app = spotify ? Self.spotifyID : Self.musicID
        let source = "tell application id \"\(app)\" to \(command.rawValue)"
        queue.async { [weak self] in
            var err: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&err)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.poll() }
        }
    }

    /// Opens Apple Music.
    func openMusic() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.musicID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func playerInfoChanged() { poll() }

    private func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func poll() {
        guard !polling else { return }
        polling = true
        let musicRunning = isRunning(Self.musicID)
        let spotifyRunning = isRunning(Self.spotifyID)

        queue.async { [weak self] in
            guard let self else { return }
            var result: NowPlaying?
            var error: String?

            // Apple Music first.
            if musicRunning {
                if self.musicScript == nil { self.musicScript = NSAppleScript(source: Self.musicSource) }
                switch self.run(self.musicScript, source: "Music") {
                case .success(let np): result = np
                case .failure(let e): error = e
                }
            }
            // Spotify only if Music isn't actively playing.
            if (result == nil || result?.isPlaying == false) && spotifyRunning {
                if self.spotifyScript == nil { self.spotifyScript = NSAppleScript(source: Self.spotifySource) }
                if case .success(let np) = self.run(self.spotifyScript, source: "Spotify"),
                   let np, np.isPlaying || result == nil {
                    result = np
                }
            }

            // Library lyrics for Music tracks (fetched once per track).
            if var np = result, np.source == "Music" {
                if let cached = self.lyricsCache[np.id] {
                    np.libraryLyrics = cached.isEmpty ? nil : cached
                } else {
                    if self.lyricsScript == nil { self.lyricsScript = NSAppleScript(source: Self.musicLyricsSource) }
                    var err: NSDictionary?
                    let text = self.lyricsScript?.executeAndReturnError(&err).stringValue ?? ""
                    self.lyricsCache[np.id] = text
                    np.libraryLyrics = text.isEmpty ? nil : text
                }
                // Album artwork and its colours (fetched once per track). The two
                // caches are filled and emptied together, so a song played again
                // after the cache was emptied gets its artwork back.
                if self.artCache[np.id] == nil {
                    if self.artworkScript == nil { self.artworkScript = NSAppleScript(source: Self.artworkSource) }
                    var err: NSDictionary?
                    let data = self.artworkScript?.executeAndReturnError(&err).data ?? Data()
                    if self.artCache.count >= 20 {
                        self.artCache.removeAll()
                        self.hueCache.removeAll()
                    }
                    self.hueCache[np.id] = Self.dominantHues(data) ?? []
                    self.artCache[np.id] = data
                }
                if let art = self.artCache[np.id], !art.isEmpty { np.artwork = art }
                if let h = self.hueCache[np.id], h.count == 2 { np.albumHues = (h[0], h[1]) }
                result = np
            }

            DispatchQueue.main.async {
                self.polling = false
                self.lastError = error
                self.current = result
                self.onUpdate?(result)
            }
        }
    }

    /// The two most vivid, distinct hues in an image, or nil for grey artwork.
    static func dominantHues(_ data: Data) -> [Double]? {
        guard !data.isEmpty, let image = NSImage(data: data),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = 16, h = 16
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        var candidates: [(hue: Double, score: Double)] = []
        for i in 0..<(w * h) {
            let c = NSColor(srgbRed: CGFloat(pixels[i * 4]) / 255, green: CGFloat(pixels[i * 4 + 1]) / 255,
                            blue: CGFloat(pixels[i * 4 + 2]) / 255, alpha: 1)
            var hu: CGFloat = 0, sa: CGFloat = 0, br: CGFloat = 0, al: CGFloat = 0
            c.getHue(&hu, saturation: &sa, brightness: &br, alpha: &al)
            if sa > 0.25 && br > 0.2 { candidates.append((Double(hu), Double(sa * br))) }
        }
        guard candidates.count >= 6 else { return nil }
        // Vote into 24 hue buckets weighted by vividness.
        var buckets = [Double](repeating: 0, count: 24)
        for c in candidates { buckets[min(23, Int(c.hue * 24))] += c.score }
        let first = buckets.indices.max { buckets[$0] < buckets[$1] }!
        func distance(_ a: Int, _ b: Int) -> Int { min(abs(a - b), 24 - abs(a - b)) }
        let second = buckets.indices.filter { distance($0, first) >= 3 }.max { buckets[$0] < buckets[$1] }
        let h1 = (Double(first) + 0.5) / 24
        let h2 = second.map { (Double($0) + 0.5) / 24 } ?? (h1 + 0.5).truncatingRemainder(dividingBy: 1)
        return [h1, h2]
    }

    private enum Outcome { case success(NowPlaying?), failure(String) }

    private func run(_ script: NSAppleScript?, source: String) -> Outcome {
        guard let script else { return .failure("Couldn't build the AppleScript") }
        var err: NSDictionary?
        // Music reads the position somewhere during the call, so stamp the
        // sample with the middle of the round trip, not its start.
        let before = CACurrentMediaTime()
        let out = script.executeAndReturnError(&err)
        let sampledAt = (before + CACurrentMediaTime()) / 2
        if let err {
            let code = err[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 {
                return .failure("Allow VoxelPulse to control \(source) in System Settings › Privacy & Security › Automation")
            }
            return .success(nil) // e.g. no current track (radio stream between songs)
        }
        guard let text = out.stringValue, text != "stopped" else { return .success(nil) }
        let f = text.components(separatedBy: Self.sep)
        guard f.count >= 7 else { return .success(nil) }
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let id = f[0].isEmpty ? "\(f[1])|\(f[2])" : f[0]
        return .success(NowPlaying(
            id: id, title: f[1], artist: f[2], album: f[3],
            duration: num(f[4]), position: num(f[5]), sampledAt: sampledAt,
            isPlaying: f[6] == "playing", source: source, libraryLyrics: nil))
    }
}
