import AppKit
import CoreImage
import QuartzCore

/// Text colours, derived from the wallpaper palette.
struct LyricPalette {
    let current: CGColor      // the word being sung (Line Builder)
    let history: CGColor      // words already sung
    let spotlightTrail: CGColor
    let highlight: CGColor    // karaoke box
    let white = CGColor(gray: 1, alpha: 1)

    /// Wallpaper-palette colours (used when no lyric colour is picked).
    static func from(hue: Float) -> LyricPalette {
        from(main: 0.94 + Double(hue), support: 0.58 + Double(hue))
    }

    /// Colours built from a main hue (sung word, highlights) and a support hue.
    static func from(main: Double, support: Double) -> LyricPalette {
        LyricPalette(current: color(main, 0.62, 1.0),
                     history: color(support, 0.5, 1.0),
                     spotlightTrail: color(support - 0.04, 0.45, 0.95),
                     highlight: color(main, 0.75, 1.0))
    }

    static func color(_ h: Double, _ s: Double, _ b: Double) -> CGColor {
        var x = h.truncatingRemainder(dividingBy: 1)
        if x < 0 { x += 1 }
        return NSColor(calibratedHue: x, saturation: s, brightness: b, alpha: 1).cgColor
    }

    /// sRGB components of a colour, for the shader's edge glow.
    static func rgb(_ c: CGColor) -> SIMD3<Float> {
        let n = NSColor(cgColor: c)?.usingColorSpace(.sRGB)
        return SIMD3(Float(n?.redComponent ?? 1), Float(n?.greenComponent ?? 1), Float(n?.blueComponent ?? 1))
    }
}

/// Transparent layer that sits on top of the wallpaper and animates the lyrics.
final class LyricsOverlayView: NSView {
    var style: LyricStyle = .off {
        didSet { if style != oldValue { reset() } }
    }
    private(set) var isShowingLyrics = false

    let stage = CALayer()
    var trackID: String?
    var lineIndex: Int?
    var wordIndex: Int?
    var palette = LyricPalette.from(hue: 0)
    var countdownLayer: CALayer?
    var neonGlow: CATextLayer?
    // Spotlight
    var spotCurrent: CATextLayer?
    var spotTrail: [CATextLayer] = []
    // Line builder
    var lineLayers: [CATextLayer] = []
    var lineFontSize: CGFloat = 40
    // Karaoke
    var page: CALayer?
    var pageWords: [CATextLayer] = []
    var pageFrames: [CGRect] = []
    var highlight: CALayer?
    // Title card
    var titleCard: CALayer?
    // Other styles (see LyricsStyles.swift)
    var solo: CALayer?                 // the current big word (single-word styles)
    var soloCount = 0
    var tickerLayers: [CATextLayer] = []
    var group: CALayer?                // container for the current line (line styles)
    var groupWords: [CATextLayer] = []
    var groupExtras: [CALayer] = []    // marker bars, cards, star dots…
    var groupFilled = 0
    var groupFont: CGFloat = 40
    var groupCenters: [CGPoint] = []
    var caret: CALayer?
    var chromaGhosts: [CATextLayer] = []
    var starPath: CAShapeLayer?
    var starLengths: [CGFloat] = []
    var reel: CALayer?
    var reelLines: [CATextLayer] = []
    var reelOffsets: [CGFloat] = []
    var reelKey = ""
    var upNextLayer: CATextLayer?
    var upNextText = ""
    var fontCache: [String: NSFont] = [:]
    var articlePage: CALayer?          // Article: the current clipping
    var articleMarks: [CALayer] = []   // Article: highlighter under each sung word
    var articleWords: [CATextLayer] = [] // Article: the lyric's words, drawn over the page
    var articleMarked = 0
    var articleLine: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.backgroundColor = .clear
        layer?.addSublayer(stage)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.bounds = bounds
        stage.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    var W: CGFloat { bounds.width }
    var H: CGFloat { bounds.height }
    var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    // MARK: Entry point (called ~30×/s)

    func render(_ f: LyricFrame, beat: Float, palette: LyricPalette) {
        self.palette = palette
        guard style != .off else { return }

        if f.trackID != trackID {
            trackID = f.trackID
            clearLyrics()
            hideTitle()
        }

        // Title card
        if let card = f.titleCard, f.lineIndex == nil {
            if titleCard == nil { showTitle(card.title, card.artist) }
        } else if titleCard != nil {
            hideTitle()
        }

        updateCountdown(f.countdown)

        // Lyrics
        if let li = f.lineIndex, let wi = f.wordIndex, li < f.lines.count, wi < f.lines[li].words.count {
            let line = f.lines[li]
            let lineChanged = li != lineIndex
            if lineChanged || wi != wordIndex {
                switch style {
                case .spotlight:
                    // Show any skipped words quickly so the trail stays complete.
                    let from = (lineChanged || wordIndex == nil) ? wi : min(wi, (wordIndex ?? wi) + 1)
                    for k in from...wi { spotlightPush(line.words[k].text) }
                case .line, .journal, .newspaper:
                    lineBuilder(line, wordIndex: wi, lineChanged: lineChanged)
                case .karaoke:
                    if lineChanged { buildPage(f.lines, current: li) }
                    updatePage(wordIndex: wi)
                case .slam, .streak, .tilt, .bounce, .ripple, .aperture, .shatter, .springy, .ticker,
                     .neon, .flip, .wave, .cinematic:
                    wordPush(line.words[wi].text)
                case .marker:
                    marker(line, li: li, wi: wi, lineChanged: lineChanged)
                case .typewriter:
                    if lineChanged { typewriterBuild(line) }
                case .collage:
                    collage(line, li: li, wi: wi, lineChanged: lineChanged)
                case .cloud:
                    cloud(line, li: li, wi: wi, lineChanged: lineChanged)
                case .chroma:
                    chroma(line, wi: wi, lineChanged: lineChanged)
                case .stars:
                    stars(line, li: li, wi: wi, lineChanged: lineChanged)
                case .tunnel:
                    tunnel(line, wi: wi, lineChanged: lineChanged)
                case .scroll:
                    scroll(f, li: li)
                case .gradient:
                    gradientLine(line, wi: wi, lineChanged: lineChanged)
                case .article:
                    article(f.lines, li: li, wi: wi, lineChanged: lineChanged)
                case .poster:
                    poster(line, wi: wi, lineChanged: lineChanged)
                case .off:
                    break
                }
            }
            updateUpNext(f, li: li)
            // Styles that animate every frame.
            if style == .typewriter { typewriterTick(line, wi: wi, position: f.position) }
            if style == .chroma { chromaTick(beat: beat) }
            if style == .neon { neonTick(beat: beat) }
            lineIndex = li
            wordIndex = wi
            isShowingLyrics = true
        } else if f.shouldHideLyrics {
            if lineIndex != nil { clearLyrics() }
        } else if lineIndex != nil {
            clearLyrics()
        }
        // Article keeps its page on screen while no one is singing.
        if style == .article && lineIndex == nil { articleIdle() }

        // Text size, vertical position, and a little breath on the beat.
        let settings = Settings.shared
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if style == .article {
            // The page fills the screen and stays centred; its text size
            // already follows the lyric-size setting.
            stage.transform = CATransform3DIdentity
        } else {
            let s = (1 + 0.035 * CGFloat(beat)) * CGFloat(settings.lyricScale)
            var t = CATransform3DMakeTranslation(0, settings.lyricPosition.offset * H, 0)
            t = CATransform3DScale(t, s, s, 1)
            stage.transform = t
        }
        CATransaction.commit()
    }

    func reset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.sublayers?.forEach { $0.removeFromSuperlayer() }
        CATransaction.commit()
        spotCurrent = nil; spotTrail = []
        lineLayers = []
        page = nil; pageWords = []; pageFrames = []; highlight = nil
        titleCard = nil
        lineIndex = nil; wordIndex = nil; trackID = nil
        isShowingLyrics = false
        resetStyles()
    }

    func clearLyrics() {
        var gone: [CALayer] = spotTrail + lineLayers
        if let c = spotCurrent { gone.append(c) }
        if let p = page { gone.append(p) }
        for l in gone { fadeAway(l, rise: 24) }
        spotCurrent = nil; spotTrail = []
        lineLayers = []
        page = nil; pageWords = []; pageFrames = []; highlight = nil
        lineIndex = nil; wordIndex = nil
        isShowingLyrics = false
        clearStyles()
    }

    // MARK: Text helpers

    func font(_ size: CGFloat) -> NSFont {
        let choice = Settings.shared.lyricFont
        let key = "\(choice.rawValue)-\(Int(size * 10))"
        if let f = fontCache[key] { return f }
        func designed(_ design: NSFontDescriptor.SystemDesign, _ weight: NSFont.Weight) -> NSFont {
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            if let d = base.fontDescriptor.withDesign(design), let f = NSFont(descriptor: d, size: size) { return f }
            return base
        }
        let f: NSFont
        switch choice {
        case .rounded: f = designed(.rounded, .heavy)
        case .serif: f = designed(.serif, .black)
        case .mono: f = designed(.monospaced, .bold)
        case .condensed: f = NSFont.systemFont(ofSize: size, weight: .black, width: .condensed)
        case .marker: f = NSFont(name: "MarkerFelt-Wide", size: size) ?? designed(.rounded, .heavy)
        }
        if fontCache.count > 400 { fontCache.removeAll() }
        fontCache[key] = f
        return f
    }

    func measure(_ text: String, _ size: CGFloat) -> CGSize {
        let s = (text as NSString).size(withAttributes: [.font: font(size)])
        return CGSize(width: ceil(s.width) + 6, height: ceil(s.height) + 4)
    }

    func textLayer(_ text: String, size: CGFloat, color: CGColor) -> CATextLayer {
        let l = CATextLayer()
        l.string = text
        l.font = font(size)
        l.fontSize = size
        l.foregroundColor = color
        l.alignmentMode = .center
        l.contentsScale = scale
        l.bounds = CGRect(origin: .zero, size: measure(text, size))
        // Keep ordinary text crisp. Styles that are meant to glow (Spotlight,
        // Neon, Line Builder, etc.) opt into a stronger shadow explicitly;
        // applying a large glow to every word makes unrelated backgrounds muddy.
        l.shadowColor = palette.current
        l.shadowOpacity = 0.12
        l.shadowRadius = max(1, size * 0.035)
        l.shadowOffset = .zero
        return l
    }

    func paragraphLayer(_ text: String, size: CGFloat, color: CGColor, width: CGFloat) -> CATextLayer {
        let l = textLayer(text, size: size, color: color)
        l.isWrapped = true
        let r = (text as NSString).boundingRect(with: CGSize(width: width - 8, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin],
                                                attributes: [.font: font(size)])
        l.bounds = CGRect(x: 0, y: 0, width: width, height: ceil(r.height) + 6)
        return l
    }

    func blur(_ l: CALayer, radius: CGFloat) {
        guard let f = CIFilter(name: "CIGaussianBlur") else { return }
        f.name = "blur"
        f.setValue(radius, forKey: kCIInputRadiusKey)
        l.filters = [f]
    }

    func place(_ l: CALayer, at p: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.position = p
        CATransaction.commit()
    }

    func popIn(_ l: CALayer, from: CGFloat, blurFrom: CGFloat = 0) {
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = from
        spring.toValue = 1
        spring.damping = 14
        spring.stiffness = 260
        spring.duration = spring.settlingDuration
        l.add(spring, forKey: "pop")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.14
        l.add(fade, forKey: "fadeIn")

        if blurFrom > 0 {
            blur(l, radius: 0)
            let b = CABasicAnimation(keyPath: "filters.blur.inputRadius")
            b.fromValue = blurFrom
            b.toValue = 0
            b.duration = 0.22
            b.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(b, forKey: "unblur")
        }
    }

    func fadeAway(_ l: CALayer, rise: CGFloat) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.opacity = 0
        l.position.y += rise
        CATransaction.commit()
    }

    /// Centres of words laid out in centred, wrapped rows.
    func flow(_ sizes: [CGSize], maxWidth: CGFloat, spacing: CGFloat, rowHeight: CGFloat,
                      center: CGPoint) -> (centers: [CGPoint], rows: Int) {
        var rows: [[Int]] = []
        var row: [Int] = []
        var rowW: CGFloat = 0
        for (i, s) in sizes.enumerated() {
            if !row.isEmpty && rowW + spacing + s.width > maxWidth {
                rows.append(row); row = []; rowW = 0
            }
            rowW += (row.isEmpty ? 0 : spacing) + s.width
            row.append(i)
        }
        if !row.isEmpty { rows.append(row) }

        var centers = [CGPoint](repeating: .zero, count: sizes.count)
        let top = center.y + CGFloat(rows.count - 1) * rowHeight / 2
        for (r, idx) in rows.enumerated() {
            let width = idx.reduce(0) { $0 + sizes[$1].width } + spacing * CGFloat(idx.count - 1)
            var x = center.x - width / 2
            for i in idx {
                centers[i] = CGPoint(x: x + sizes[i].width / 2, y: top - CGFloat(r) * rowHeight)
                x += sizes[i].width + spacing
            }
        }
        return (centers, rows.count)
    }

    /// Largest font (≤ start) at which the words fit in `maxRows` rows.
    func fittingSize(_ words: [String], start: CGFloat, minimum: CGFloat, maxRows: Int, maxWidth: CGFloat) -> CGFloat {
        var size = start
        while size > minimum {
            let sizes = words.map { measure($0, size) }
            let widest = sizes.map(\.width).max() ?? 0
            let rows = flow(sizes, maxWidth: maxWidth, spacing: size * 0.25, rowHeight: size, center: .zero).rows
            if rows <= maxRows && widest <= maxWidth { break }
            size *= 0.92
        }
        return size
    }

    // MARK: Spotlight — one giant word, previous words shrink into a trail above

    func spotlightPush(_ word: String) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.32)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))

        if let cur = spotCurrent { spotTrail.insert(cur, at: 0) }

        var size = H * 0.17
        let m = measure(word, size)
        if m.width > W * 0.86 { size *= (W * 0.86) / m.width }
        let big = textLayer(word, size: size, color: palette.white)
        big.shadowColor = palette.current
        big.shadowOpacity = 1
        big.shadowRadius = max(8, size * 0.24)
        stage.addSublayer(big)
        place(big, at: CGPoint(x: W / 2, y: H * 0.46))
        popIn(big, from: 0.55, blurFrom: 16)
        spotCurrent = big

        // Trail: small words stacked above the big one, newest closest.
        let small = H * 0.042
        var y = big.position.y + big.bounds.height * 0.36
        for (k, l) in spotTrail.enumerated() {
            l.removeAnimation(forKey: "pop")
            let s = small / l.fontSize
            let h = l.bounds.height * s
            y += h * 0.5
            l.transform = CATransform3DMakeScale(s, s, 1)
            l.position = CGPoint(x: W / 2, y: y)
            l.foregroundColor = k == 0 ? palette.spotlightTrail : palette.white
            let alphas: [Float] = [1, 0.7, 0.4]
            l.opacity = alphas[min(k, 2)]
            l.shadowOpacity = 0.2
            y += h * 0.42
        }
        CATransaction.commit()

        while spotTrail.count > 3 {
            fadeAway(spotTrail.removeLast(), rise: 12)
        }
    }

    // MARK: Line Builder — the line grows word by word

    func lineBuilder(_ line: LyricLine, wordIndex wi: Int, lineChanged: Bool) {
        if lineChanged {
            for l in lineLayers { fadeAway(l, rise: 30) }
            lineLayers = []
            lineFontSize = fittingSize(line.words.map(\.text), start: H * 0.105, minimum: H * 0.035,
                                       maxRows: 3, maxWidth: W * 0.84)
        }
        let size = lineFontSize
        var added: [CATextLayer] = []
        while lineLayers.count <= wi {
            let l = textLayer(line.words[lineLayers.count].text, size: size, color: palette.current)
            stage.addSublayer(l)
            lineLayers.append(l)
            added.append(l)
        }

        let sizes = lineLayers.map { $0.bounds.size }
        let layout = flow(sizes, maxWidth: W * 0.84, spacing: size * 0.22, rowHeight: size * 1.05,
                          center: CGPoint(x: W / 2, y: H * 0.5))
        for l in added {
            place(l, at: layout.centers[lineLayers.firstIndex(of: l)!])
            popIn(l, from: 1.35, blurFrom: 8)
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for (i, l) in lineLayers.enumerated() {
            if !added.contains(l) { l.position = layout.centers[i] }
            let active = i == wi
            l.foregroundColor = active ? palette.current : palette.history
            l.shadowColor = active ? palette.current : palette.history
            l.shadowOpacity = active ? 0.95 : 0.42
            l.shadowRadius = active ? max(7, size * 0.2) : max(3, size * 0.09)
        }
        CATransaction.commit()
    }

    // MARK: Karaoke — whole verse, current word boxed, upcoming lines blurred

    func buildPage(_ lines: [LyricLine], current li: Int) {
        if let old = page { fadeAway(old, rise: H * 0.06) }
        let p = CALayer()
        p.frame = bounds
        stage.addSublayer(p)
        page = p
        pageWords = []
        pageFrames = []

        let maxW = W * 0.8
        let line = lines[li]
        let size = fittingSize(line.words.map(\.text), start: H * 0.06, minimum: H * 0.028, maxRows: 3, maxWidth: maxW)
        let rowH = size * 1.25
        let sizes = line.words.map { measure($0.text, size) }
        let layout = flow(sizes, maxWidth: maxW, spacing: size * 0.24, rowHeight: rowH, center: CGPoint(x: W / 2, y: H * 0.52))
        let blockTop = H * 0.52 + CGFloat(layout.rows) * rowH / 2
        let blockBottom = H * 0.52 - CGFloat(layout.rows) * rowH / 2

        let hl = CALayer()
        hl.backgroundColor = palette.highlight
        hl.cornerRadius = size * 0.22
        hl.opacity = 0
        p.addSublayer(hl)
        highlight = hl

        for (i, w) in line.words.enumerated() {
            let l = textLayer(w.text, size: size, color: CGColor(gray: 0.55, alpha: 1))
            l.position = layout.centers[i]
            p.addSublayer(l)
            pageWords.append(l)
            pageFrames.append(l.frame)
        }

        // Previous line, faded, above.
        let small = size * 0.62
        if li > 0 {
            let prev = paragraphLayer(lines[li - 1].text, size: small, color: CGColor(gray: 1, alpha: 0.35), width: maxW)
            prev.position = CGPoint(x: W / 2, y: blockTop + prev.bounds.height / 2 + small * 0.4)
            prev.shadowOpacity = 0
            p.addSublayer(prev)
        }
        // Next two lines, blurred, below.
        var y = blockBottom - small * 0.5
        for (k, j) in [li + 1, li + 2].enumerated() where j < lines.count {
            let next = paragraphLayer(lines[j].text, size: small, color: CGColor(gray: 1, alpha: k == 0 ? 0.55 : 0.35), width: maxW)
            next.position = CGPoint(x: W / 2, y: y - next.bounds.height / 2)
            next.shadowOpacity = 0
            blur(next, radius: k == 0 ? 2.5 : 5)
            p.addSublayer(next)
            y -= next.bounds.height + small * 0.25
        }

        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = p.position.y - H * 0.06
        rise.toValue = p.position.y
        rise.duration = 0.35
        rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
        p.add(rise, forKey: "rise")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.3
        p.add(fade, forKey: "fade")
    }

    func updatePage(wordIndex wi: Int) {
        guard let hl = highlight, wi < pageFrames.count else { return }
        let r = pageFrames[wi]
        let pad = (pageWords.first?.fontSize ?? 20) * 0.12
        let target = r.insetBy(dx: -pad, dy: -pad * 0.2)

        CATransaction.begin()
        if hl.opacity == 0 {
            CATransaction.setDisableActions(true)
            hl.frame = target
            hl.opacity = 1
        } else {
            CATransaction.setAnimationDuration(0.16)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            hl.frame = target
        }
        CATransaction.commit()

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        for (i, l) in pageWords.enumerated() {
            if i < wi { l.foregroundColor = palette.white; l.shadowOpacity = 0.45 }
            else if i == wi { l.foregroundColor = CGColor(gray: 0.06, alpha: 1); l.shadowOpacity = 0 }
            else { l.foregroundColor = CGColor(gray: 0.55, alpha: 1); l.shadowOpacity = 0.45 }
        }
        CATransaction.commit()

        // Little bounce on the boxed word.
        let b = CASpringAnimation(keyPath: "transform.scale")
        b.fromValue = 1.18
        b.toValue = 1
        b.damping = 12
        b.stiffness = 300
        b.duration = b.settlingDuration
        pageWords[wi].add(b, forKey: "bounce")
        hl.add(b, forKey: "bounce")
    }

    // MARK: Title card

    /// Three dots that fill up before the singing comes back after a break.
    func updateCountdown(_ progress: Double?) {
        guard let progress, style != .off else {
            if let c = countdownLayer {
                countdownLayer = nil
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.25)
                CATransaction.setCompletionBlock { c.removeFromSuperlayer() }
                c.opacity = 0
                CATransaction.commit()
            }
            return
        }
        let size = H * 0.022
        if countdownLayer == nil {
            let c = CALayer()
            c.frame = CGRect(x: W / 2 - size * 3, y: H / 2 - size / 2, width: size * 6, height: size)
            for i in 0..<3 {
                let d = CALayer()
                d.frame = CGRect(x: CGFloat(i) * size * 2.25, y: 0, width: size, height: size)
                d.cornerRadius = size / 2
                d.backgroundColor = palette.white
                d.opacity = 0.2
                c.addSublayer(d)
            }
            stage.addSublayer(c)
            countdownLayer = c
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, d) in (countdownLayer?.sublayers ?? []).enumerated() {
            let fill = min(1, max(0, progress * 3 - Double(i)))
            d.opacity = Float(0.2 + 0.8 * fill)
            d.backgroundColor = fill >= 1 ? palette.current : palette.white
            let s = 1 + 0.25 * CGFloat(fill)
            d.transform = CATransform3DMakeScale(s, s, 1)
        }
        CATransaction.commit()
    }

    func showTitle(_ title: String, _ artist: String) {
        let card = CALayer()
        card.frame = bounds
        let big = style == .spotlight ? H * 0.085 : H * 0.065
        let t = paragraphLayer(title, size: big, color: palette.white, width: W * 0.8)
        let a = textLayer(artist, size: big * 0.45, color: palette.history)
        let total = t.bounds.height + a.bounds.height
        t.position = CGPoint(x: W / 2, y: H / 2 + total / 2 - t.bounds.height / 2)
        a.position = CGPoint(x: W / 2, y: t.position.y - t.bounds.height / 2 - a.bounds.height / 2)
        card.addSublayer(t)
        card.addSublayer(a)
        stage.addSublayer(card)
        titleCard = card
        popIn(t, from: 0.85, blurFrom: 12)
        popIn(a, from: 0.9, blurFrom: 8)
    }

    func hideTitle() {
        guard let c = titleCard else { return }
        fadeAway(c, rise: 20)
        titleCard = nil
    }
}
