import AppKit
import CoreImage
import QuartzCore

/// The extra lyric styles. Each one only reacts to "this word is now being sung"
/// (and, for a few, to the playback position or the beat every frame).
extension LyricsOverlayView {

    // MARK: Shared helpers

    /// Deterministic pseudo-random 0…1, so a line always lays out the same way.
    func rnd(_ a: Int, _ b: Int) -> CGFloat {
        let x = sin(Double(a) * 12.9898 + Double(b) * 78.233) * 43758.5453
        return CGFloat(x - floor(x))
    }

    func now(_ delay: CFTimeInterval = 0) -> CFTimeInterval { CACurrentMediaTime() + delay }

    func remove(_ l: CALayer, after: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { l.removeFromSuperlayer() }
    }

    func animate(_ l: CALayer, _ key: String, from: Any?, to: Any?, duration: CFTimeInterval,
                 delay: CFTimeInterval = 0, timing: CAMediaTimingFunctionName = .easeOut) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: timing)
        if delay > 0 {
            a.beginTime = now(delay)
            a.fillMode = .backwards
        }
        l.add(a, forKey: key + "\(delay)")
    }

    func spring(_ l: CALayer, _ key: String, from: Any, to: Any, damping: CGFloat = 12,
                stiffness: CGFloat = 220, delay: CFTimeInterval = 0) {
        let a = CASpringAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.damping = damping
        a.stiffness = stiffness
        a.duration = a.settlingDuration
        if delay > 0 {
            a.beginTime = now(delay)
            a.fillMode = .backwards
        }
        l.add(a, forKey: key + "spring\(delay)")
    }

    /// Fades a layer out with an optional move/scale, then removes it.
    func dismiss(_ l: CALayer, dx: CGFloat = 0, dy: CGFloat = 0, scale: CGFloat = 1, duration: Double = 0.3) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.opacity = 0
        l.position = CGPoint(x: l.position.x + dx, y: l.position.y + dy)
        if scale != 1 { l.transform = CATransform3DScale(l.transform, scale, scale, 1) }
        CATransaction.commit()
    }

    func container() -> CALayer {
        let c = CALayer()
        c.frame = bounds
        stage.addSublayer(c)
        return c
    }

    /// One text layer per letter, laid out as the word would be.
    func letters(_ word: String, size: CGFloat, color: CGColor, center: CGPoint) -> [CATextLayer] {
        let f = font(size)
        let total = (word as NSString).size(withAttributes: [.font: f]).width
        var x = center.x - total / 2
        var out: [CATextLayer] = []
        for ch in word {
            let s = String(ch)
            let w = (s as NSString).size(withAttributes: [.font: f]).width
            if ch != " " {
                let l = textLayer(s, size: size, color: color)
                l.position = CGPoint(x: x + w / 2, y: center.y)
                out.append(l)
            }
            x += w
        }
        return out
    }

    func bigSize(_ word: String, fraction: CGFloat = 0.16, maxWidth: CGFloat = 0.84) -> CGFloat {
        var size = H * fraction
        let m = measure(word, size)
        if m.width > W * maxWidth { size *= (W * maxWidth) / m.width }
        return size
    }

    /// A faint preview of the next line under the one-word styles.
    func updateUpNext(_ f: LyricFrame, li: Int?) {
        let wanted: String
        if Settings.shared.upNext, let li, li + 1 < f.lines.count,
           style != .article,  // the page already shows plenty of text
           LyricStyle.singleWord.contains(style) || LyricStyle.wholeLine.contains(style) {
            wanted = f.lines[li + 1].text
        } else {
            wanted = ""
        }
        guard wanted != upNextText else { return }
        upNextText = wanted
        if let old = upNextLayer { dismiss(old, dy: 10, duration: 0.25) }
        upNextLayer = nil
        guard !wanted.isEmpty else { return }
        let l = paragraphLayer("↓ " + wanted, size: H * 0.028, color: CGColor(gray: 1, alpha: 0.5), width: W * 0.7)
        l.shadowOpacity = 0.3
        stage.addSublayer(l)
        place(l, at: CGPoint(x: W / 2, y: H * 0.17))
        animate(l, "opacity", from: 0, to: 1, duration: 0.4)
        upNextLayer = l
    }

    func clearStyles() {
        if let u = upNextLayer { dismiss(u) }
        upNextLayer = nil
        upNextText = ""
        var gone: [CALayer] = tickerLayers + chromaGhosts
        if let s = solo { gone.append(s) }
        if let g = group { gone.append(g) }
        if let r = reel { gone.append(r) }
        for l in gone { dismiss(l, dy: 20) }
        solo = nil
        tickerLayers = []
        group = nil; groupWords = []; groupExtras = []; groupFilled = 0; groupCenters = []
        caret = nil; chromaGhosts = []; starPath = nil; starLengths = []
        reel = nil; reelLines = []; reelOffsets = []; reelKey = ""
        articleClear()
    }

    func resetStyles() {
        upNextLayer = nil; upNextText = ""
        solo = nil; soloCount = 0
        tickerLayers = []
        group = nil; groupWords = []; groupExtras = []; groupFilled = 0; groupCenters = []
        caret = nil; chromaGhosts = []; starPath = nil; starLengths = []
        reel = nil; reelLines = []; reelOffsets = []; reelKey = ""
        articleReset()
    }

    // MARK: Single-word styles

    func wordPush(_ word: String) {
        let center = CGPoint(x: W / 2, y: H * 0.48)
        let old = solo
        soloCount += 1

        switch style {
        case .slam:
            if let old { dismiss(old, scale: 0.8, duration: 0.12) }
            let l = textLayer(word, size: bigSize(word), color: palette.white)
            stage.addSublayer(l)
            place(l, at: center)
            animate(l, "transform.scale", from: 2.8, to: 1, duration: 0.13, timing: .easeIn)
            animate(l, "opacity", from: 0, to: 1, duration: 0.08)
            // Impact shake.
            let shake = CAKeyframeAnimation(keyPath: "position")
            shake.isAdditive = true
            shake.values = [CGPoint.zero, CGPoint(x: 16, y: -10), CGPoint(x: -12, y: 8),
                            CGPoint(x: 7, y: -4), CGPoint.zero].map { NSValue(point: $0) }
            shake.duration = 0.26
            shake.beginTime = now(0.12)
            l.add(shake, forKey: "shake")
            solo = l

        case .streak:
            if let old { dismiss(old, dy: H * 0.35, duration: 0.2) }
            let size = bigSize(word)
            let l = textLayer(word, size: size, color: palette.current)
            // Ghost copies form a motion trail that collapses into the word.
            for k in 1...5 {
                let g = textLayer(word, size: size, color: palette.current)
                g.opacity = 0
                g.shadowOpacity = 0
                blur(g, radius: CGFloat(k) * 2.5)
                stage.addSublayer(g)
                place(g, at: center)
                let start = CGPoint(x: center.x, y: center.y - H * 0.4 - CGFloat(k) * size * 0.45)
                animate(g, "position", from: NSValue(point: start), to: NSValue(point: center), duration: 0.22 + Double(k) * 0.03)
                animate(g, "opacity", from: 0.55 / Double(k), to: 0, duration: 0.3 + Double(k) * 0.04)
                remove(g, after: 0.6)
            }
            stage.addSublayer(l)
            place(l, at: center)
            animate(l, "position", from: NSValue(point: CGPoint(x: center.x, y: center.y - H * 0.4)),
                    to: NSValue(point: center), duration: 0.22)
            animate(l, "opacity", from: 0, to: 1, duration: 0.1)
            solo = l

        case .tilt:
            if let old { dismiss(old, dx: W * 0.25, duration: 0.25) }
            let color = soloCount % 2 == 0 ? palette.current : palette.history
            let l = textLayer(word, size: bigSize(word, maxWidth: 0.75), color: color)
            l.transform = CATransform3DMakeRotation(0.14, 0, 0, 1)
            stage.addSublayer(l)
            place(l, at: center)
            spring(l, "position.x", from: center.x - W * 0.3, to: center.x, damping: 16, stiffness: 200)
            animate(l, "opacity", from: 0, to: 1, duration: 0.15)
            solo = l

        case .bounce:
            if let old {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.3)
                CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
                old.opacity = 0
                old.position.y -= H * 0.4
                old.transform = CATransform3DMakeRotation(rnd(soloCount, 3) > 0.5 ? 0.3 : -0.3, 0, 0, 1)
                CATransaction.commit()
            }
            let l = textLayer(word, size: bigSize(word), color: palette.white)
            stage.addSublayer(l)
            place(l, at: center)
            spring(l, "position.y", from: H + l.bounds.height, to: center.y, damping: 9, stiffness: 170)
            let squash = CAKeyframeAnimation(keyPath: "transform.scale.y")
            squash.values = [1, 1, 0.72, 1.12, 0.96, 1]
            squash.keyTimes = [0, 0.3, 0.38, 0.5, 0.62, 1]
            squash.duration = 0.75
            l.add(squash, forKey: "squash")
            solo = l

        case .ripple:
            if let old { dismiss(old, scale: 0.9, duration: 0.15) }
            let size = bigSize(word)
            let l = textLayer(word, size: size, color: palette.white)
            stage.addSublayer(l)
            place(l, at: center)
            popIn(l, from: 0.8)
            for k in 0..<3 {
                let ring = textLayer(word, size: size, color: k % 2 == 0 ? palette.current : palette.history)
                ring.opacity = 0
                ring.shadowOpacity = 0
                stage.insertSublayer(ring, below: l)
                place(ring, at: center)
                let g = CAAnimationGroup()
                let sc = CABasicAnimation(keyPath: "transform.scale")
                sc.fromValue = 1
                sc.toValue = 1.45 + 0.45 * CGFloat(k)
                let op = CABasicAnimation(keyPath: "opacity")
                op.fromValue = 0.65
                op.toValue = 0
                g.animations = [sc, op]
                g.duration = 0.75
                g.timingFunction = CAMediaTimingFunction(name: .easeOut)
                g.beginTime = now(Double(k) * 0.09)
                g.fillMode = .backwards
                ring.add(g, forKey: "ripple")
                remove(ring, after: 1.2)
            }
            solo = l

        case .aperture:
            if let old { dismiss(old, duration: 0.2) }
            let l = textLayer(word, size: bigSize(word), color: palette.white)
            stage.addSublayer(l)
            place(l, at: center)
            let mask = CAShapeLayer()
            mask.frame = l.bounds
            let mid = CGPoint(x: l.bounds.midX, y: l.bounds.midY)
            let big = hypot(l.bounds.width, l.bounds.height) / 2 + 4
            func circle(_ r: CGFloat) -> CGPath {
                CGPath(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2), transform: nil)
            }
            mask.path = circle(big)
            l.mask = mask
            animate(mask, "path", from: circle(2), to: circle(big), duration: 0.38)
            // Ring flashing outwards.
            let ring = CAShapeLayer()
            ring.frame = bounds
            ring.fillColor = nil
            ring.strokeColor = palette.current
            ring.lineWidth = 3
            ring.opacity = 0
            func ringPath(_ r: CGFloat) -> CGPath {
                CGPath(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2), transform: nil)
            }
            ring.path = ringPath(big * 1.4)
            stage.addSublayer(ring)
            animate(ring, "path", from: ringPath(l.bounds.height * 0.2), to: ringPath(big * 1.4), duration: 0.55)
            animate(ring, "opacity", from: 1, to: 0, duration: 0.55)
            remove(ring, after: 0.6)
            solo = l

        case .shatter:
            if let old {
                // Blow the previous word's letters apart.
                for (i, piece) in (old.sublayers ?? []).enumerated() {
                    let dx = (rnd(soloCount, i) - 0.5) * W * 0.7
                    let dy = (rnd(i, soloCount) - 0.5) * H * 0.7
                    CATransaction.begin()
                    CATransaction.setAnimationDuration(0.55)
                    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                    piece.position = CGPoint(x: piece.position.x + dx, y: piece.position.y + dy)
                    piece.transform = CATransform3DMakeRotation((rnd(i, 7) - 0.5) * 6, 0, 0, 1)
                    piece.opacity = 0
                    CATransaction.commit()
                }
                remove(old, after: 0.6)
            }
            let c = container()
            for (i, piece) in letters(word, size: bigSize(word), color: palette.white, center: center).enumerated() {
                c.addSublayer(piece)
                let from = CGPoint(x: piece.position.x + (rnd(i, soloCount + 11) - 0.5) * W * 0.6,
                                   y: piece.position.y + (rnd(soloCount + 5, i) - 0.5) * H * 0.6)
                spring(piece, "position", from: NSValue(point: from), to: NSValue(point: piece.position),
                       damping: 15, stiffness: 160)
                animate(piece, "transform.rotation.z", from: (rnd(i, 3) - 0.5) * 4, to: 0, duration: 0.45)
                animate(piece, "opacity", from: 0, to: 1, duration: 0.2)
            }
            solo = c

        case .springy:
            if let old { dismiss(old, dy: -H * 0.08, duration: 0.2) }
            let c = container()
            for (i, piece) in letters(word, size: bigSize(word), color: palette.white, center: center).enumerated() {
                piece.foregroundColor = i % 2 == 0 ? palette.white : palette.current
                c.addSublayer(piece)
                spring(piece, "transform.scale", from: 0.01, to: 1, damping: 9, stiffness: 260, delay: Double(i) * 0.035)
                spring(piece, "position.y", from: piece.position.y - H * 0.06, to: piece.position.y,
                       damping: 9, stiffness: 260, delay: Double(i) * 0.035)
            }
            solo = c

        case .ticker:
            let size = bigSize(word, fraction: 0.11, maxWidth: 0.6)
            let l = textLayer(word, size: size, color: palette.current)
            stage.addSublayer(l)
            place(l, at: CGPoint(x: center.x + W * 0.3, y: center.y))
            let spacing = size * 0.35
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            l.position = center
            var x = center.x - l.bounds.width / 2 - spacing
            for (k, prev) in tickerLayers.reversed().enumerated() {
                prev.position = CGPoint(x: x - prev.bounds.width / 2, y: center.y)
                prev.foregroundColor = k == 0 ? palette.history : palette.white
                prev.opacity = max(0.15, 0.85 - Float(k) * 0.22)
                x -= prev.bounds.width + spacing
            }
            CATransaction.commit()
            animate(l, "opacity", from: 0, to: 1, duration: 0.2)
            tickerLayers.append(l)
            while let first = tickerLayers.first, tickerLayers.count > 6 {
                tickerLayers.removeFirst()
                dismiss(first, dx: -W * 0.1)
            }

        case .neon, .flip, .wave, .cinematic:
            premiumWord(word, center: center, old: old)

        default:
            break
        }
    }

    // MARK: Line styles

    /// Starts a new line container and lays out its words (centred, wrapped).
    func newGroup(_ line: LyricLine, start: CGFloat = 0.085, rows: Int = 3, rowHeight: CGFloat = 1.15,
                  center: CGPoint? = nil) {
        if let g = group { dismiss(g, dy: H * 0.05) }
        let g = container()
        group = g
        groupWords = []
        groupExtras = []
        groupFilled = 0
        let words = line.words.map(\.text)
        groupFont = fittingSize(words, start: H * start, minimum: H * 0.03, maxRows: rows, maxWidth: W * 0.82)
        let sizes = words.map { measure($0, groupFont) }
        groupCenters = flow(sizes, maxWidth: W * 0.82, spacing: groupFont * 0.22, rowHeight: groupFont * rowHeight,
                            center: center ?? CGPoint(x: W / 2, y: H / 2)).centers
    }

    // Marker — the line is written in pale ink; a highlighter sweeps each word as it's sung.
    func marker(_ line: LyricLine, li: Int, wi: Int, lineChanged: Bool) {
        if lineChanged {
            newGroup(line, rowHeight: 1.35)
            guard let g = group else { return }
            for (i, w) in line.words.enumerated() {
                let t = textLayer(w.text, size: groupFont, color: palette.white)
                t.position = groupCenters[i]
                t.opacity = 0.4
                let bar = CALayer()
                bar.backgroundColor = palette.current
                bar.opacity = 0.85
                bar.cornerRadius = groupFont * 0.08
                bar.anchorPoint = CGPoint(x: 0, y: 0.5)
                bar.bounds = CGRect(x: 0, y: 0, width: 0, height: groupFont * 0.55)
                bar.position = CGPoint(x: t.frame.minX + 2, y: t.position.y - groupFont * 0.12)
                g.addSublayer(bar)
                g.addSublayer(t)
                groupWords.append(t)
                groupExtras.append(bar)
            }
            animate(g, "opacity", from: 0, to: 1, duration: 0.3)
        }
        while groupFilled <= wi, groupFilled < groupWords.count {
            let i = groupFilled
            let w = line.words[i]
            CATransaction.begin()
            CATransaction.setAnimationDuration(i < wi ? 0.08 : min(0.7, max(0.12, w.end - w.start)))
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
            groupExtras[i].bounds.size.width = groupWords[i].bounds.width - 4
            groupWords[i].opacity = 1
            CATransaction.commit()
            groupFilled += 1
        }
    }

    // Typewriter — letters appear as they're sung, with a blinking caret.
    func typewriterBuild(_ line: LyricLine) {
        newGroup(line)
        guard let g = group else { return }
        for (i, w) in line.words.enumerated() {
            let t = textLayer(w.text, size: groupFont, color: palette.white)
            t.alignmentMode = .left
            t.string = ""
            t.position = groupCenters[i]
            g.addSublayer(t)
            groupWords.append(t)
        }
        let c = CALayer()
        c.backgroundColor = palette.current
        c.bounds = CGRect(x: 0, y: 0, width: max(3, groupFont * 0.07), height: groupFont * 0.95)
        g.addSublayer(c)
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1
        blink.toValue = 0
        blink.duration = 0.45
        blink.autoreverses = true
        blink.repeatCount = .infinity
        c.add(blink, forKey: "blink")
        caret = c
    }

    func typewriterTick(_ line: LyricLine, wi: Int, position: Double) {
        guard groupWords.count == line.words.count else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, w) in line.words.enumerated() {
            var n = 0
            if i < wi { n = w.text.count }
            else if i == wi {
                let p = (position - w.start) / max(0.05, w.end - w.start)
                n = Int((Double(w.text.count) * min(1, max(0, p * 1.2))).rounded(.up))
            }
            let s = String(w.text.prefix(n))
            if (groupWords[i].string as? String) != s { groupWords[i].string = s }
        }
        if let c = caret, wi < groupWords.count {
            let t = groupWords[wi]
            let typed = (t.string as? String) ?? ""
            let width = (typed as NSString).size(withAttributes: [.font: font(groupFont)]).width
            c.position = CGPoint(x: t.frame.minX + 3 + width + c.bounds.width, y: t.position.y)
        }
        CATransaction.commit()
    }

    // Collage — every word is a cut-out paper scrap slapped onto the screen.
    func collage(_ line: LyricLine, li: Int, wi: Int, lineChanged: Bool) {
        if lineChanged {
            if let g = group { dismiss(g, dy: -H * 0.05) }
            group = container()
            groupExtras = []
            groupWords = []
            groupFont = fittingSize(line.words.map(\.text), start: H * 0.08, minimum: H * 0.03, maxRows: 3, maxWidth: W * 0.7)
        }
        guard let g = group else { return }
        let papers: [(CGColor, CGColor)] = [
            (CGColor(gray: 0.97, alpha: 1), CGColor(gray: 0.05, alpha: 1)),
            (palette.current, CGColor(gray: 0.05, alpha: 1)),
            (CGColor(gray: 0.08, alpha: 1), palette.white),
            (palette.history, CGColor(gray: 0.05, alpha: 1)),
        ]
        var added: [CALayer] = []
        while groupExtras.count <= wi, groupExtras.count < line.words.count {
            let i = groupExtras.count
            let (paper, ink) = papers[Int(rnd(li, i) * 4) % 4]
            let size = groupFont * (0.85 + 0.3 * rnd(i, li))
            let t = textLayer(line.words[i].text, size: size, color: ink)
            t.shadowOpacity = 0
            let card = CALayer()
            card.backgroundColor = paper
            card.bounds = t.bounds.insetBy(dx: -size * 0.16, dy: -size * 0.04)
            card.cornerRadius = 2
            card.shadowColor = CGColor(gray: 0, alpha: 1)
            card.shadowOpacity = 0.5
            card.shadowRadius = 6
            card.shadowOffset = CGSize(width: 0, height: -3)
            t.position = CGPoint(x: card.bounds.midX, y: card.bounds.midY)
            card.addSublayer(t)
            card.transform = CATransform3DMakeRotation((rnd(li + 3, i) - 0.5) * 0.25, 0, 0, 1)
            g.addSublayer(card)
            groupExtras.append(card)
            added.append(card)
        }
        let sizes = groupExtras.map { $0.bounds.size }
        let centers = flow(sizes, maxWidth: W * 0.78, spacing: groupFont * 0.18, rowHeight: groupFont * 1.5,
                           center: CGPoint(x: W / 2, y: H / 2)).centers
        for (i, card) in groupExtras.enumerated() where added.contains(card) {
            place(card, at: centers[i])
            animate(card, "transform.scale", from: 1.7, to: 1, duration: 0.14, timing: .easeIn)
            animate(card, "opacity", from: 0, to: 1, duration: 0.08)
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        for (i, card) in groupExtras.enumerated() where !added.contains(card) { card.position = centers[i] }
        CATransaction.commit()
    }

    // Word Cloud — words land all over the screen; the sung word is big and bright.
    func cloud(_ line: LyricLine, li: Int, wi: Int, lineChanged: Bool) {
        if lineChanged {
            if let g = group { dismiss(g, scale: 1.15) }
            group = container()
            groupWords = []
        }
        guard let g = group else { return }
        // 4×3 grid of slots in a shuffled (but stable) order.
        let slots = (0..<12).sorted { rnd(li, $0) < rnd(li, $1) }
        while groupWords.count <= wi, groupWords.count < line.words.count {
            let i = groupWords.count
            let word = line.words[i].text
            let t = textLayer(word, size: bigSize(word, fraction: 0.11, maxWidth: 0.42), color: palette.current)
            let slot = slots[i % 12]
            let col = CGFloat(slot % 4), row = CGFloat(slot / 4)
            let p = CGPoint(x: W * (0.16 + col * 0.227 + (rnd(i, li + 1) - 0.5) * 0.08),
                            y: H * (0.24 + row * 0.26 + (rnd(li + 2, i) - 0.5) * 0.08))
            g.addSublayer(t)
            place(t, at: p)
            popIn(t, from: 0.4, blurFrom: 10)
            groupWords.append(t)
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.3)
        for (i, t) in groupWords.enumerated() where i != wi {
            let s = 0.42 + 0.2 * rnd(i, li + 9)
            t.transform = CATransform3DMakeScale(s, s, 1)
            t.foregroundColor = i % 3 == 0 ? palette.history : palette.white
            t.opacity = 0.6
        }
        if wi < groupWords.count {
            groupWords[wi].transform = CATransform3DIdentity
            groupWords[wi].foregroundColor = palette.current
            groupWords[wi].opacity = 1
        }
        CATransaction.commit()
    }

    // Chroma — the line in white; the sung word glitches with red/cyan ghosts on the beat.
    func chroma(_ line: LyricLine, wi: Int, lineChanged: Bool) {
        if lineChanged {
            newGroup(line)
            guard let g = group else { return }
            for (i, w) in line.words.enumerated() {
                let t = textLayer(w.text, size: groupFont, color: palette.white)
                t.position = groupCenters[i]
                t.opacity = 0.3
                g.addSublayer(t)
                groupWords.append(t)
            }
            animate(g, "opacity", from: 0, to: 1, duration: 0.25)
        }
        guard let g = group, wi < groupWords.count else { return }
        chromaGhosts.forEach { $0.removeFromSuperlayer() }
        chromaGhosts = []
        groupFilled = wi
        let word = groupWords[wi]
        for color in [CGColor(red: 1, green: 0.1, blue: 0.35, alpha: 1), CGColor(red: 0.1, green: 0.9, blue: 1, alpha: 1)] {
            let ghost = textLayer(line.words[wi].text, size: groupFont, color: color)
            ghost.shadowOpacity = 0
            ghost.opacity = 0.8
            ghost.compositingFilter = "screenBlendMode"
            g.insertSublayer(ghost, below: word)
            place(ghost, at: word.position)
            chromaGhosts.append(ghost)
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        for (i, t) in groupWords.enumerated() { t.opacity = i <= wi ? 1 : 0.3 }
        CATransaction.commit()
        spring(word, "transform.scale", from: 1.25, to: 1, damping: 12, stiffness: 300)
    }

    func chromaTick(beat: Float) {
        guard chromaGhosts.count == 2, groupFilled < groupWords.count else { return }
        let target = groupWords[groupFilled]
        let jitter = 2 + CGFloat(beat) * 14
        let t = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (k, g) in chromaGhosts.enumerated() {
            let dir: CGFloat = k == 0 ? -1 : 1
            g.position = CGPoint(x: target.position.x + dir * jitter + CGFloat(sin(t * 37)) * 1.5,
                                 y: target.position.y + CGFloat(cos(t * 29 + Double(k))) * jitter * 0.3)
        }
        CATransaction.commit()
    }

    // Stars — words become stars, joined one by one into a constellation.
    func stars(_ line: LyricLine, li: Int, wi: Int, lineChanged: Bool) {
        if lineChanged {
            if let g = group { dismiss(g) }
            let g = container()
            group = g
            groupWords = []
            groupExtras = []
            let n = line.words.count
            groupCenters = (0..<n).map { i in
                CGPoint(x: W * (0.14 + 0.72 * (CGFloat(i) + 0.5) / CGFloat(n)),
                        y: H * (0.28 + 0.44 * rnd(li, i)))
            }
            let path = CGMutablePath()
            starLengths = [0]
            for (i, p) in groupCenters.enumerated() {
                if i == 0 { path.move(to: p) } else {
                    path.addLine(to: p)
                    starLengths.append(starLengths[i - 1] + hypot(p.x - groupCenters[i - 1].x, p.y - groupCenters[i - 1].y))
                }
            }
            let s = CAShapeLayer()
            s.path = path
            s.fillColor = nil
            s.strokeColor = CGColor(gray: 1, alpha: 0.45)
            s.lineWidth = 1.5
            s.lineDashPattern = [6, 5]
            s.strokeEnd = 0
            g.addSublayer(s)
            starPath = s
        }
        guard let g = group else { return }
        let size = H * 0.05
        while groupWords.count <= wi, groupWords.count < line.words.count {
            let i = groupWords.count
            let p = groupCenters[i]
            let dot = CAShapeLayer()
            let r = size * 0.14
            dot.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
            dot.fillColor = palette.current
            dot.shadowColor = palette.current
            dot.shadowOpacity = 1
            dot.shadowRadius = 8
            dot.shadowOffset = .zero
            dot.position = p
            g.addSublayer(dot)
            spring(dot, "transform.scale", from: 0.01, to: 1, damping: 8, stiffness: 300)
            let t = textLayer(line.words[i].text, size: size, color: palette.white)
            t.position = CGPoint(x: p.x, y: p.y + size * 0.85)
            g.addSublayer(t)
            popIn(t, from: 0.6, blurFrom: 8)
            groupWords.append(t)
            groupExtras.append(dot)
        }
        let total = max(1, starLengths.last ?? 1)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        starPath?.strokeEnd = wi < starLengths.count ? starLengths[wi] / total : 1
        for (i, t) in groupWords.enumerated() {
            t.foregroundColor = i == wi ? palette.current : palette.white
            t.opacity = i == wi ? 1 : 0.7
        }
        CATransaction.commit()
    }

    // Tunnel — each line flies in from the depths; the old one rushes past the camera.
    func tunnel(_ line: LyricLine, wi: Int, lineChanged: Bool) {
        if lineChanged {
            if let old = group {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.45)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
                CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
                old.transform = CATransform3DMakeScale(3.2, 3.2, 1)
                old.opacity = 0
                CATransaction.commit()
                group = nil
            }
            let g = container()
            group = g
            groupWords = []
            let words = line.words.map(\.text)
            groupFont = fittingSize(words, start: H * 0.085, minimum: H * 0.03, maxRows: 3, maxWidth: W * 0.82)
            let centers = flow(words.map { measure($0, groupFont) }, maxWidth: W * 0.82, spacing: groupFont * 0.22,
                               rowHeight: groupFont * 1.15, center: CGPoint(x: W / 2, y: H / 2)).centers
            for (i, w) in words.enumerated() {
                let t = textLayer(w, size: groupFont, color: palette.white)
                t.position = centers[i]
                t.opacity = 0.35
                g.addSublayer(t)
                groupWords.append(t)
            }
            animate(g, "transform.scale", from: 0.12, to: 1, duration: 0.5)
            animate(g, "opacity", from: 0, to: 1, duration: 0.4)
        }
        guard wi < groupWords.count else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        for (i, t) in groupWords.enumerated() {
            t.opacity = i <= wi ? 1 : 0.35
            t.foregroundColor = i == wi ? palette.current : palette.white
        }
        CATransaction.commit()
        spring(groupWords[wi], "transform.scale", from: 1.3, to: 1, damping: 12, stiffness: 280)
    }

    // Scroll — the whole song as a rolling list, the sung line big in the middle.
    func scroll(_ f: LyricFrame, li: Int) {
        let key = "\(f.trackID ?? "")#\(f.lines.count)"
        if reel == nil || reelKey != key {
            if let r = reel { dismiss(r) }
            let r = CALayer()
            r.bounds = bounds
            r.position = CGPoint(x: W / 2, y: H / 2)
            stage.addSublayer(r)
            reel = r
            reelKey = key
            reelLines = []
            reelOffsets = []
            let size = H * 0.05
            var y = H / 2
            for line in f.lines {
                let t = paragraphLayer(line.text, size: size, color: palette.white, width: W * 0.8)
                y -= t.bounds.height / 2
                t.position = CGPoint(x: W / 2, y: y)
                reelOffsets.append(H / 2 - y)
                y -= t.bounds.height / 2 + size * 0.5
                t.opacity = 0.3
                t.transform = CATransform3DMakeScale(0.8, 0.8, 1)
                r.addSublayer(t)
                reelLines.append(t)
            }
            animate(r, "opacity", from: 0, to: 1, duration: 0.4)
        }
        guard let r = reel, li < reelLines.count else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        r.position = CGPoint(x: W / 2, y: H / 2 + reelOffsets[li])
        for (i, t) in reelLines.enumerated() {
            let d = abs(i - li)
            t.opacity = d == 0 ? 1 : max(0.08, 0.5 - Float(d) * 0.1)
            t.foregroundColor = d == 0 ? palette.current : palette.white
            let s: CGFloat = d == 0 ? 1.15 : 0.8
            t.transform = CATransform3DMakeScale(s, s, 1)
        }
        CATransaction.commit()
    }
}
