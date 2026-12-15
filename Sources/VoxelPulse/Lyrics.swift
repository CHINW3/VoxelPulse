import Foundation
import QuartzCore

struct LyricWord {
    let text: String
    let start: Double
    let end: Double
}

struct LyricLine {
    let start: Double
    /// When the line stops being shown (next line's start, or a hold after the last word).
    let end: Double
    let words: [LyricWord]
    var text: String { words.map(\.text).joined(separator: " ") }
}

/// Everything the overlays need for one frame.
struct LyricFrame {
    var trackID: String?
    var lines: [LyricLine] = []
    /// Index of the line being sung, nil during intros and instrumental breaks.
    var lineIndex: Int?
    /// Index of the word being sung within that line (last started word).
    var wordIndex: Int?
    /// Title/artist card shown at the start of a song or when no lyrics exist.
    var titleCard: (title: String, artist: String)?
    /// Playback position in seconds (for styles that animate within a word).
    var position: Double = 0
    /// 0…1 while counting down to the next line after a long instrumental gap.
    var countdown: Double?
    /// True when a user setting intentionally suppresses lyric presentation.
    var shouldHideLyrics = false
}

// MARK: - Parsing & timing

enum LyricsParser {
    /// Parses LRC, including the "enhanced" word-timed form: [00:12.30] <00:12.30> word <00:12.80> word
    static func parseLRC(_ lrc: String, duration: Double) -> [LyricLine] {
        let lineTag = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:[.:]\d+)?)\]"#)
        let wordTag = try! NSRegularExpression(pattern: #"<(\d+):(\d+(?:[.:]\d+)?)>"#)

        func seconds(_ m: String, _ s: String) -> Double {
            (Double(m) ?? 0) * 60 + (Double(s.replacingOccurrences(of: ":", with: ".")) ?? 0)
        }

        struct Raw { let time: Double; let text: String; let wordTimes: [(Double, String)] }
        var raws: [Raw] = []

        for rawLine in lrc.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            let tags = lineTag.matches(in: rawLine, range: NSRange(location: 0, length: ns.length))
            guard !tags.isEmpty else { continue }
            let afterTags = ns.substring(from: tags.last!.range.upperBound)

            // Enhanced word timings, if present.
            var wordTimes: [(Double, String)] = []
            let ans = afterTags as NSString
            let wtags = wordTag.matches(in: afterTags, range: NSRange(location: 0, length: ans.length))
            for (i, t) in wtags.enumerated() {
                let from = t.range.upperBound
                let to = i + 1 < wtags.count ? wtags[i + 1].range.location : ans.length
                let w = ans.substring(with: NSRange(location: from, length: to - from))
                    .trimmingCharacters(in: .whitespaces)
                if !w.isEmpty {
                    wordTimes.append((seconds(ans.substring(with: t.range(at: 1)), ans.substring(with: t.range(at: 2))), w))
                }
            }
            let text = wordTag.stringByReplacingMatches(in: afterTags, range: NSRange(location: 0, length: ans.length), withTemplate: "")
                .trimmingCharacters(in: .whitespaces)

            for tag in tags {
                let time = seconds(ns.substring(with: tag.range(at: 1)), ns.substring(with: tag.range(at: 2)))
                raws.append(Raw(time: time, text: text, wordTimes: wordTimes))
            }
        }
        raws.sort { $0.time < $1.time }

        var lines: [LyricLine] = []
        for (i, r) in raws.enumerated() {
            guard !r.text.isEmpty else { continue } // empty lines mark breaks
            let next = i + 1 < raws.count ? raws[i + 1].time : min(duration > 0 ? duration : r.time + 6, r.time + 8)
            lines.append(makeLine(text: r.text, start: r.time, next: next, wordTimes: r.wordTimes))
        }
        return lines
    }

    /// Rough syllable count: groups of vowels.
    static func syllables(_ word: String) -> Double {
        let vowels = Set("aeiouyàâäéèêëîïôöùûüÿæœáíóúãõåøAEIOUY")
        var count = 0
        var inVowel = false
        for ch in word {
            let v = vowels.contains(ch)
            if v && !inVowel { count += 1 }
            inVowel = v
        }
        if word.lowercased().hasSuffix("e") && count > 1 { count -= 1 } // silent e
        return Double(max(1, count))
    }

    /// Spreads plain (untimed) lyrics over the song. Rough, but better than nothing.
    static func approximate(_ plain: String, duration: Double) -> [LyricLine] {
        let texts = plain.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) }
        guard !texts.isEmpty, duration > 20 else { return [] }
        let start = duration * 0.08, end = duration * 0.92
        let step = (end - start) / Double(texts.count)
        return texts.enumerated().map { i, t in
            makeLine(text: t, start: start + Double(i) * step, next: start + Double(i + 1) * step, wordTimes: [])
        }
    }

    private static func makeLine(text: String, start: Double, next: Double, wordTimes: [(Double, String)]) -> LyricLine {
        var words: [LyricWord] = []
        if !wordTimes.isEmpty {
            for (i, wt) in wordTimes.enumerated() {
                let e = i + 1 < wordTimes.count ? wordTimes[i + 1].0 : min(next, wt.0 + 0.8)
                words.append(LyricWord(text: wt.1, start: wt.0, end: e))
            }
        } else {
            // No word timing: spread the words over most of the line, weighting
            // each by its syllables (singers stretch words, they don't rush them).
            let parts = text.split(whereSeparator: { $0 == " " }).map(String.init)
            let available = max(0.3, next - start)
            // Leave a short breath before the next line; cap the spread when an
            // instrumental gap follows so the words don't crawl.
            let sung = min(available * 0.88, Double(parts.count) * 0.55 + 1.2)
            let weights = parts.map { syllables($0) + 0.6 }
            let total = weights.reduce(0, +)
            var t = start
            for (p, w) in zip(parts, weights) {
                let d = sung * w / total
                words.append(LyricWord(text: p, start: t, end: t + d))
                t += d
            }
        }
        let lastSung = words.last?.end ?? start
        // Keep the line up until the next one, but clear it during long instrumentals.
        let end = min(next, lastSung + 3.0)
        return LyricLine(start: start, end: max(end, lastSung), words: words)
    }
}

// MARK: - LRCLIB

/// Fetches synced lyrics from lrclib.net (free, no account). Only the song's
/// title, artist, album and length are sent.
enum LyricsService {
    struct Result { let synced: String?; let plain: String? }

    /// The service couldn't be reached (offline, timeout, server error or rate
    /// limit). Unlike "no lyrics found", this is worth trying again later.
    struct Unreachable: Error {}

    private static var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpAdditionalHeaders = ["User-Agent": "VoxelPulse/1.0 (macOS live wallpaper)"]
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    static func fetch(title: String, artist: String, album: String, duration: Double) async throws -> Result? {
        if let r = try await get(title: title, artist: artist, album: album, duration: duration), r.synced != nil { return r }
        // Retry with a cleaned-up title ("Song (feat. X) - Remastered 2011" → "Song").
        let clean = cleanTitle(title)
        let primaryArtist = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first?
            .trimmingCharacters(in: .whitespaces) ?? artist
        if let r = try await search(title: clean, artist: primaryArtist, duration: duration) { return r }
        if let r = try await get(title: clean, artist: primaryArtist, album: album, duration: duration), r.synced != nil { return r }
        // Last try: a free-text search ("artist title"), which forgives spelling differences.
        if let r = try await search(query: "\(primaryArtist) \(clean)", duration: duration) { return r }
        return try await get(title: clean, artist: primaryArtist, album: album, duration: duration)
    }

    static func cleanTitle(_ t: String) -> String {
        var s = t
        for pattern in [#"\s*[\(\[](feat|ft|with)\.?[^\)\]]*[\)\]]"#, #"\s+-\s+.*(remaster|version|edit|live|mix).*$"#] {
            s = s.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func get(title: String, artist: String, album: String, duration: Double) async throws -> Result? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        guard let url = c.url else { return nil }
        let (data, status) = try await load(url)
        guard status == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return Result(synced: nonEmpty(obj["syncedLyrics"]), plain: nonEmpty(obj["plainLyrics"]))
    }

    private static func search(title: String? = nil, artist: String? = nil, query: String? = nil, duration: Double) async throws -> Result? {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        if let query {
            c.queryItems = [URLQueryItem(name: "q", value: query)]
        } else {
            c.queryItems = [URLQueryItem(name: "track_name", value: title ?? ""), URLQueryItem(name: "artist_name", value: artist ?? "")]
        }
        guard let url = c.url else { return nil }
        let (data, status) = try await load(url)
        guard status == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let candidates = arr.filter { nonEmpty($0["syncedLyrics"]) != nil }
        let best = candidates.min { a, b in
            abs(((a["duration"] as? Double) ?? 0) - duration) < abs(((b["duration"] as? Double) ?? 0) - duration)
        }
        guard let best, abs(((best["duration"] as? Double) ?? duration) - duration) < 5 else { return nil }
        return Result(synced: nonEmpty(best["syncedLyrics"]), plain: nonEmpty(best["plainLyrics"]))
    }

    /// Returns the body and HTTP status. Throws `Unreachable` when there was no
    /// usable answer (network error, server error or rate limit); a 404 is an
    /// answer ("not found") and is returned normally.
    private static func load(_ url: URL) async throws -> (Data, Int) {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw Unreachable()
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 0 || status == 429 || status >= 500 { throw Unreachable() }
        return (data, status)
    }

    private static func nonEmpty(_ v: Any?) -> String? {
        guard let s = v as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }
}

// MARK: - Controller

/// Tracks the song, loads its lyrics and answers "which word is being sung now?".
/// Lives on the main thread, like the timer and menu that use it.
/// How trustworthy the timing of the current song's lyrics is.
enum LyricsTiming {
    case none, synced, estimated, imported

    var badge: String {
        switch self {
        case .none: return ""
        case .synced: return "Synced"
        case .estimated: return "Estimated timing"
        case .imported: return "Your lyrics"
        }
    }
}

@MainActor
final class LyricsController {
    private(set) var status = "Waiting for Apple Music…"
    private var timings: [String: LyricsTiming] = [:]

    /// Timing quality of the song that's playing.
    var timing: LyricsTiming { track.flatMap { timings[$0.id] } ?? .none }

    /// The current song's lyrics as plain text, one line per line.
    var plainText: String { lines.map(\.text).joined(separator: "\n") }
    private(set) var track: NowPlaying?
    private var lines: [LyricLine] = []
    private var cache: [String: [LyricLine]] = [:]
    private var loadingID: String?
    /// Songs whose lyrics lookup couldn't reach the service: how many tries so
    /// far, and when to try again.
    private var retries: [String: (attempts: Int, at: CFTimeInterval)] = [:]

    // Smoothed playback clock (AppleScript samples are ~1 s apart and slightly jittery).
    private var clockPosition: Double = 0
    private var clockAt: CFTimeInterval = 0
    private var playing = false
    private var pausedAt: CFTimeInterval?

    func update(_ np: NowPlaying?) {
        guard let np else {
            track = nil
            playing = false
            status = "Nothing playing in Apple Music"
            return
        }
        let changed = np.id != track?.id
        let predicted = playing ? clockPosition + (np.sampledAt - clockAt) : clockPosition
        let drift = np.position - predicted
        if changed || np.isPlaying != playing || abs(drift) > 0.35 {
            clockPosition = np.position
            clockAt = np.sampledAt
        } else if abs(drift) > 0.02 {
            // Glide toward the reported position so words never jump.
            clockPosition = predicted + drift * 0.3
            clockAt = np.sampledAt
        }
        if np.isPlaying { pausedAt = nil } else if pausedAt == nil { pausedAt = CACurrentMediaTime() }
        playing = np.isPlaying
        track = np

        if changed {
            lines = cache[np.id] ?? []
            if cache[np.id] == nil { load(np) } else { describe(np) }
        } else if cache[np.id] == nil, loadingID == nil,
                  let retry = retries[np.id], CACurrentMediaTime() >= retry.at {
            // The last lookup couldn't reach the service: try again.
            load(np)
        }
    }

    private func describe(_ np: NowPlaying) {
        let n = cache[np.id]?.count ?? 0
        status = n > 0 ? "♪ \(np.title) — \(np.artist)" : "♪ \(np.title) — no lyrics found"
    }

    // MARK: Lyrics saved on disk (so songs you've heard work offline)

    private static var cacheFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoxelPulse/Lyrics", isDirectory: true)
    }

    private static func fileKey(_ np: NowPlaying) -> String {
        "\(np.artist) - \(np.title)"
            .components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "_")
    }

    private static func cacheURL(for np: NowPlaying) -> URL {
        cacheFolder.appendingPathComponent(fileKey(np)).appendingPathExtension("lrc")
    }

    private static func saveToDisk(_ lrc: String, for np: NowPlaying) {
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        try? lrc.write(to: cacheURL(for: np), atomically: true, encoding: .utf8)
    }

    /// Forgets the saved lyrics for this song and searches again
    /// (for when the wrong lyrics were matched).
    func refetch() {
        guard let np = track else { return }
        try? FileManager.default.removeItem(at: Self.cacheURL(for: np))
        cache[np.id] = nil
        retries[np.id] = nil
        lines = []
        loadingID = nil
        load(np, skipDisk: true)
    }

    // MARK: Imported lyrics

    private static var importFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("VoxelPulse/Lyrics", isDirectory: true)
    }

    private static func importURL(for np: NowPlaying) -> URL {
        let key = "\(np.artist) - \(np.title)"
            .components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "_")
        return importFolder.appendingPathComponent(key).appendingPathExtension("lrc")
    }

    /// Saves your own lyrics (LRC with timings, or plain text) for the current song.
    func importLyrics(_ text: String) throws {
        guard let np = track else { throw CaptureError("Play the song in Apple Music first") }
        try FileManager.default.createDirectory(at: Self.importFolder, withIntermediateDirectories: true)
        try text.write(to: Self.importURL(for: np), atomically: true, encoding: .utf8)
        var parsed = LyricsParser.parseLRC(text, duration: np.duration)
        if parsed.isEmpty { parsed = LyricsParser.approximate(text, duration: np.duration) }
        cache[np.id] = parsed
        timings[np.id] = .imported
        lines = parsed
        status = "♪ \(np.title) — your imported lyrics"
    }

    private func load(_ np: NowPlaying, skipDisk: Bool = false) {
        guard loadingID != np.id else { return }
        // Your own imported lyrics always win, even over lyrics downloaded earlier.
        if let text = try? String(contentsOf: Self.importURL(for: np), encoding: .utf8) {
            var parsed = LyricsParser.parseLRC(text, duration: np.duration)
            if parsed.isEmpty { parsed = LyricsParser.approximate(text, duration: np.duration) }
            if !parsed.isEmpty {
                cache[np.id] = parsed
                timings[np.id] = .imported
                lines = parsed
                status = "♪ \(np.title) — your imported lyrics"
                return
            }
        }
        // Lyrics downloaded on an earlier play.
        if !skipDisk, let text = try? String(contentsOf: Self.cacheURL(for: np), encoding: .utf8) {
            let parsed = LyricsParser.parseLRC(text, duration: np.duration)
            if !parsed.isEmpty {
                cache[np.id] = parsed
                timings[np.id] = .synced
                lines = parsed
                describe(np)
                return
            }
        }
        loadingID = np.id
        status = "♪ \(np.title) — looking for lyrics…"
        Task { [weak self] in
            let result: LyricsService.Result?
            do {
                result = try await LyricsService.fetch(title: np.title, artist: np.artist, album: np.album, duration: np.duration)
            } catch {
                // Couldn't reach the service (e.g. offline just after wake). Don't
                // remember "no lyrics" for this song; try again with a growing delay.
                guard let self else { return }
                if self.loadingID == np.id { self.loadingID = nil }
                let attempts = (self.retries[np.id]?.attempts ?? 0) + 1
                let delay = min(600, 15 * pow(2, Double(attempts - 1))) // 15 s, 30 s, 1 min … 10 min
                self.retries[np.id] = (attempts, CACurrentMediaTime() + delay)
                if self.track?.id == np.id {
                    // Meanwhile show the Music library's lyrics, if any, without caching them.
                    let fallback = Self.lines(from: nil, for: np)
                    self.lines = fallback
                    self.timings[np.id] = fallback.isEmpty ? LyricsTiming.none : .estimated
                    self.status = "♪ \(np.title) — couldn't reach the lyrics service, will try again"
                }
                return
            }
            let parsed = Self.lines(from: result, for: np)
            if let synced = result?.synced { Self.saveToDisk(synced, for: np) }
            guard let self else { return }
            self.retries[np.id] = nil
            self.cache[np.id] = parsed
            self.timings[np.id] = parsed.isEmpty ? LyricsTiming.none : (result?.synced != nil ? .synced : .estimated)
            if self.loadingID == np.id { self.loadingID = nil }
            if self.track?.id == np.id {
                self.lines = parsed
                self.describe(np)
                if result?.synced == nil, !parsed.isEmpty {
                    self.status = "♪ \(np.title) — approximate timing (no synced lyrics)"
                }
            }
        }
    }

    private nonisolated static func lines(from result: LyricsService.Result?, for np: NowPlaying) -> [LyricLine] {
        if let synced = result?.synced {
            let parsed = LyricsParser.parseLRC(synced, duration: np.duration)
            if !parsed.isEmpty { return parsed }
        }
        // Fall back to the lyrics stored in the Music library, spread over the song.
        if let plain = np.libraryLyrics ?? result?.plain {
            return LyricsParser.approximate(plain, duration: np.duration)
        }
        return []
    }

    /// "Tap to Sync": the listener tapped just as a line started. Returns the
    /// per-song correction that makes the nearest line start exactly there.
    /// `base` is every other offset in use; `current` is base + this song's correction.
    func tapSyncOffset(base: Double, current: Double, now: CFTimeInterval = CACurrentMediaTime()) -> Double? {
        guard track != nil, playing, !lines.isEmpty else { return nil }
        let reaction = 0.18 // people tap a little after they hear the line start
        let raw = clockPosition + (now - clockAt) - reaction
        let shown = raw + current
        guard let line = lines.min(by: { abs($0.start - shown) < abs($1.start - shown) }),
              abs(line.start - shown) < 6 else { return nil }
        return line.start - raw - base
    }

    func frame(offset: Double, hideWhenPaused: Bool = true, syncedOnly: Bool = false,
               now: CFTimeInterval = CACurrentMediaTime()) -> LyricFrame {
        guard let track else { return LyricFrame() }
        // "Only synced lyrics": skip songs whose timing would only be guessed.
        if syncedOnly && timings[track.id] == .estimated {
            var hidden = LyricFrame(trackID: track.id)
            hidden.shouldHideLyrics = true
            return hidden
        }
        // Paused for a few seconds: let the lyrics fade away until playback resumes.
        if hideWhenPaused, let p = pausedAt, now - p > 3 {
            var hidden = LyricFrame(trackID: track.id)
            hidden.shouldHideLyrics = true
            return hidden
        }
        var f = LyricFrame(trackID: track.id, lines: lines)
        let pos = (playing ? clockPosition + (now - clockAt) : clockPosition) + offset
        f.position = pos

        if let i = lines.lastIndex(where: { $0.start <= pos }), pos < lines[i].end {
            f.lineIndex = i
            f.wordIndex = lines[i].words.lastIndex(where: { $0.start <= pos }) ?? 0
        }
        // Countdown dots in the last 3 s before a line that follows a long gap.
        if f.lineIndex == nil, let next = lines.firstIndex(where: { $0.start > pos }) {
            let gapStart = next > 0 ? lines[next - 1].end : 0
            let left = lines[next].start - pos
            if lines[next].start - gapStart >= 5, left <= 3, left > 0 {
                f.countdown = 1 - left / 3
            }
        }
        // Title card for the first seconds of a song (until the first line), or
        // for the first 8 s when no lyrics exist.
        let firstLine = lines.first?.start ?? 8
        if f.lineIndex == nil, pos < min(firstLine - 0.4, 8), pos >= 0 {
            f.titleCard = (track.title, track.artist)
        }
        if !playing && f.lineIndex == nil { f.titleCard = nil }
        return f
    }
}
