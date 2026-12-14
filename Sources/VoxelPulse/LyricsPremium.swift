import AppKit
import QuartzCore

/// The showpiece lyric styles: Neon, Flip, Wave, Cinematic, Gradient and Poster.
extension LyricsOverlayView {

    // MARK: One word at a time

    func premiumWord(_ word: String, center: CGPoint, old: CALayer?) {
        switch style {
        case .neon:
            // A neon sign that flickers on, glowing in the lyric colour.
            if let old { dismiss(old, scale: 1.05, duration: 0.25) }
            let size = bigSize(word, fraction: 0.15)
            let c = container()
            let glow = textLayer(word, size: size, color: palette.current)
            glow.shadowColor = palette.current
            glow.shadowOpacity = 1
            glow.shadowRadius = size * 0.35
            blur(glow, radius: size * 0.06)
            let core = textLayer(word, size: size, color: palette.white)
            core.shadowColor = palette.current
            core.shadowOpacity = 1
            core.shadowRadius = size * 0.12
            for l in [glow, core] {
                c.addSublayer(l)
                l.position = center
            }
            let flicker = CAKeyframeAnimation(keyPath: "opacity")
            flicker.values = [0, 0.9, 0.1, 1, 0.35, 1]
            flicker.keyTimes = [0, 0.15, 0.3, 0.45, 0.6, 1]
            flicker.duration = 0.32
            c.add(flicker, forKey: "flicker")
            neonGlow = glow
            solo = c

        case .flip:
            // Words flip over like a split-flap board, in 3D.
            if let old {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.22)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
                CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
                var t = CATransform3DIdentity
                t.m34 = -1 / 600
                old.transform = CATransform3DRotate(t, .pi / 2, 1, 0, 0)
                old.opacity = 0
                CATransaction.commit()
            }
            let color = soloCount % 2 == 0 ? palette.current : palette.white
            let l = textLayer(word, size: bigSize(word), color: color)
            stage.addSublayer(l)
            place(l, at: center)
            var from = CATransform3DIdentity
            from.m34 = -1 / 600
            from = CATransform3DRotate(from, -.pi / 2, 1, 0, 0)
            let a = CASpringAnimation(keyPath: "transform")
            a.fromValue = NSValue(caTransform3D: from)
            a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            a.damping = 13
            a.stiffness = 180
            a.duration = a.settlingDuration
            a.beginTime = now(0.12)
            a.fillMode = .backwards
            l.add(a, forKey: "flip")
            solo = l

        case .wave:
            // Letters rise one after another on a wave, in alternating colours.
            if let old { dismiss(old, dy: H * 0.06, duration: 0.25) }
            let c = container()
            let pieces = letters(word, size: bigSize(word), color: palette.white, center: center)
            for (i, piece) in pieces.enumerated() {
                piece.foregroundColor = i % 3 == 1 ? palette.current : (i % 3 == 2 ? palette.history : palette.white)
                c.addSublayer(piece)
                let delay = Double(i) * 0.045
                spring(piece, "position.y", from: piece.position.y - H * 0.12, to: piece.position.y,
                       damping: 8, stiffness: 220, delay: delay)
                animate(piece, "opacity", from: 0, to: 1, duration: 0.15, delay: delay)
                // Keep a gentle sway going while the word is up.
                let sway = CABasicAnimation(keyPath: "transform.translation.y")
                sway.fromValue = -H * 0.006
                sway.toValue = H * 0.006
                sway.duration = 0.9
                sway.autoreverses = true
                sway.repeatCount = .infinity
                sway.beginTime = now(0.4 + Double(i) * 0.08)
                sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                piece.add(sway, forKey: "sway")
            }
            solo = c

        case .cinematic:
            // Film-title type: wide letter spacing, slow focus pull, thin rules.
            if let old { dismiss(old, duration: 0.5) }
            let size = bigSize(word.uppercased(), fraction: 0.09, maxWidth: 0.7)
            let c = container()
            let spaced = word.uppercased().map(String.init).joined(separator: "\u{2009}")
            let t = textLayer(spaced, size: size, color: palette.white)
            t.shadowOpacity = 0.7
            c.addSublayer(t)
            t.position = center
            let lineWidth = t.bounds.width * 0.6
            for dy in [-size * 0.85, size * 0.85] {
                let rule = CALayer()
                rule.backgroundColor = palette.current
                rule.bounds = CGRect(x: 0, y: 0, width: lineWidth, height: max(1, size * 0.025))
                rule.position = CGPoint(x: center.x, y: center.y + dy)
                c.addSublayer(rule)
                animate(rule, "bounds.size.width", from: 0, to: lineWidth, duration: 0.6, timing: .easeOut)
            }
            blur(t, radius: 0)
            animate(t, "filters.blur.inputRadius", from: size * 0.25, to: 0, duration: 0.55, timing: .easeOut)
            animate(t, "opacity", from: 0, to: 1, duration: 0.4)
            animate(t, "transform.scale", from: 1.08, to: 1, duration: 0.8, timing: .easeOut)
            solo = c

        default:
            break
        }
    }

    /// Neon glow breathes with the beat.
    func neonTick(beat: Float) {
        guard let g = neonGlow else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        g.opacity = 0.55 + 0.45 * min(1, beat * 1.4)
        CATransaction.commit()
    }

    // MARK: Whole line

    /// Gradient — the line is shown faint; sung words fill with a flowing colour gradient.
    func gradientLine(_ line: LyricLine, wi: Int, lineChanged: Bool) {
        if lineChanged {
            newGroup(line, rowHeight: 1.25)
            guard let g = group else { return }
            for (i, w) in line.words.enumerated() {
                let ghost = textLayer(w.text, size: groupFont, color: palette.white)
                ghost.opacity = 0.22
                ghost.position = groupCenters[i]
                g.addSublayer(ghost)

                // The coloured copy: a gradient masked by the word, revealed left to right.
                let grad = CAGradientLayer()
                grad.colors = [palette.current, palette.highlight, palette.history]
                grad.startPoint = CGPoint(x: 0, y: 0.5)
                grad.endPoint = CGPoint(x: 1, y: 0.5)
                grad.bounds = ghost.bounds
                grad.position = ghost.position
                let mask = textLayer(w.text, size: groupFont, color: palette.white)
                mask.shadowOpacity = 0
                mask.frame = grad.bounds
                grad.mask = mask
                let reveal = CALayer()
                reveal.backgroundColor = CGColor(gray: 1, alpha: 1)
                reveal.anchorPoint = CGPoint(x: 0, y: 0.5)
                reveal.bounds = CGRect(x: 0, y: 0, width: 0, height: grad.bounds.height)
                reveal.position = CGPoint(x: 0, y: grad.bounds.height / 2)
                let holder = CALayer()
                holder.frame = grad.frame
                holder.mask = reveal
                grad.frame = holder.bounds
                holder.addSublayer(grad)
                holder.shadowColor = palette.current
                holder.shadowOpacity = 0.8
                holder.shadowRadius = groupFont * 0.25
                holder.shadowOffset = .zero
                g.addSublayer(holder)
                groupWords.append(ghost)
                groupExtras.append(reveal)

                // Colours drift through the gradient.
                let drift = CABasicAnimation(keyPath: "locations")
                drift.fromValue = [-0.6, -0.1, 0.4]
                drift.toValue = [0.6, 1.1, 1.6]
                drift.duration = 2.4
                drift.autoreverses = true
                drift.repeatCount = .infinity
                grad.add(drift, forKey: "drift")
            }
            animate(g, "opacity", from: 0, to: 1, duration: 0.3)
        }
        while groupFilled <= wi, groupFilled < groupExtras.count {
            let i = groupFilled
            let w = line.words[i]
            CATransaction.begin()
            CATransaction.setAnimationDuration(i < wi ? 0.08 : min(0.6, max(0.12, w.end - w.start)))
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            groupExtras[i].bounds.size.width = groupWords[i].bounds.width + 4
            CATransaction.commit()
            groupFilled += 1
        }
    }

    /// Poster — every word lands on its own line, stacked like a gig poster,
    /// alternating big and small, bold and outlined.
    func poster(_ line: LyricLine, wi: Int, lineChanged: Bool) {
        if lineChanged {
            if let g = group { dismiss(g, dx: -W * 0.15, duration: 0.3) }
            let g = container()
            group = g
            groupWords = []
            groupFilled = 0
        }
        guard let g = group else { return }
        while groupFilled <= wi, groupFilled < line.words.count {
            let i = groupFilled
            let big = i % 3 != 1
            let text = big ? line.words[i].text.uppercased() : line.words[i].text.lowercased()
            let size = big ? bigSize(text, fraction: 0.11, maxWidth: 0.6) : H * 0.06
            let color = i % 2 == 0 ? palette.white : palette.current
            let l = textLayer(text, size: size, color: color)
            if !big { l.foregroundColor = palette.history }
            g.addSublayer(l)

            // Restack: newest word at the bottom, older ones pushed up.
            groupWords.append(l)
            var y = H * 0.5 - size * 0.5
            l.position = CGPoint(x: W / 2, y: y)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.28)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            for prev in groupWords.dropLast().reversed() {
                y += (prev.bounds.height + l.bounds.height) * 0.5 * 0.92
                prev.position = CGPoint(x: W / 2, y: y)
                prev.opacity = max(0.25, prev.opacity - 0.15)
            }
            CATransaction.commit()
            spring(l, "transform.scale", from: 0.4, to: 1, damping: 11, stiffness: 240)
            animate(l, "opacity", from: 0, to: 1, duration: 0.12)
            while groupWords.count > 6 {
                let first = groupWords.removeFirst()
                dismiss(first, dy: H * 0.08, duration: 0.25)
            }
            groupFilled += 1
        }
    }
}

// MARK: - Journal

extension LyricsOverlayView {
    /// A handwriting font, with fallbacks.
    func handFont(_ size: CGFloat) -> NSFont {
        for name in ["Noteworthy-Bold", "BradleyHandITCTT-Bold", "MarkerFelt-Wide"] {
            if let f = NSFont(name: name, size: size) { return f }
        }
        return NSFont.systemFont(ofSize: size, weight: .medium)
    }

    /// Journal — the lyrics are handwritten in ink on a notebook page, word by word,
    /// with scribbled underlines and doodles. A full page slides away for a new one.
    func journal(_ line: LyricLine, wi: Int, lineChanged: Bool) {
        let pageW = min(W * 0.64, H * 1.05)
        let pageH = pageW * 0.68
        let rows = 5
        let rowH = pageH * 0.78 / CGFloat(rows)
        let top = pageH * 0.14

        if lineChanged && (journalPage == nil || journalRow >= rows) {
            if let old = journalPage {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.5)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
                CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
                old.position.x -= W * 0.7
                old.transform = CATransform3DMakeRotation(0.25, 0, 0, 1)
                old.opacity = 0
                CATransaction.commit()
            }
            let page = CALayer()
            page.bounds = CGRect(x: 0, y: 0, width: pageW, height: pageH)
            page.position = CGPoint(x: W / 2, y: H / 2)
            page.backgroundColor = CGColor(red: 0.98, green: 0.95, blue: 0.88, alpha: 1)
            page.cornerRadius = 8
            page.shadowColor = CGColor(gray: 0, alpha: 1)
            page.shadowOpacity = 0.55
            page.shadowRadius = 24
            page.shadowOffset = CGSize(width: 0, height: -8)
            page.transform = CATransform3DMakeRotation((rnd(journalPages, 7) - 0.5) * 0.07, 0, 0, 1)
            // Ruled lines and the red margin.
            for r in 0..<rows {
                let rule = CALayer()
                rule.backgroundColor = CGColor(red: 0.45, green: 0.6, blue: 0.85, alpha: 0.35)
                rule.frame = CGRect(x: pageW * 0.05, y: pageH - top - CGFloat(r + 1) * rowH + rowH * 0.12,
                                    width: pageW * 0.9, height: 1)
                page.addSublayer(rule)
            }
            let margin = CALayer()
            margin.backgroundColor = CGColor(red: 0.9, green: 0.35, blue: 0.4, alpha: 0.5)
            margin.frame = CGRect(x: pageW * 0.09, y: 0, width: 1, height: pageH)
            page.addSublayer(margin)
            stage.addSublayer(page)
            spring(page, "position.x", from: W / 2 + W * 0.6, to: W / 2, damping: 16, stiffness: 140)
            animate(page, "opacity", from: 0, to: 1, duration: 0.25)
            journalPage = page
            journalRow = 0
            journalPages += 1
        }
        guard let page = journalPage else { return }

        if lineChanged {
            journalRow += 1
            journalFilled = 0
            journalX = pageW * 0.12
            // One size for the whole line, so it fits on the row.
            var size = rowH * 0.62
            let width = pageW * 0.84
            while size > rowH * 0.3,
                  (line.text as NSString).size(withAttributes: [.font: handFont(size)]).width > width {
                size *= 0.92
            }
            journalSize = size
        }

        let ink = CGColor(red: 0.1, green: 0.14, blue: 0.38, alpha: 1)
        let baselineY = pageH - top - CGFloat(journalRow) * rowH + rowH * 0.12
        while journalFilled <= wi, journalFilled < line.words.count {
            let i = journalFilled
            let w = line.words[i]
            let f = handFont(journalSize)
            let textSize = (w.text as NSString).size(withAttributes: [.font: f])
            let t = CATextLayer()
            t.string = w.text
            t.font = f
            t.fontSize = journalSize
            t.foregroundColor = i == wi && w.text.count >= 6 ? palette.current : ink
            t.contentsScale = scale
            t.anchorPoint = CGPoint(x: 0, y: 0)
            t.bounds = CGRect(x: 0, y: 0, width: ceil(textSize.width) + 4, height: ceil(textSize.height) + 2)
            t.position = CGPoint(x: journalX, y: baselineY - textSize.height * 0.18)
            t.transform = CATransform3DMakeRotation((rnd(i, journalRow * 13 + journalPages) - 0.5) * 0.06, 0, 0, 1)
            page.addSublayer(t)

            // "Write" the word: a mask uncovers it left to right at singing speed.
            let reveal = CALayer()
            reveal.backgroundColor = CGColor(gray: 1, alpha: 1)
            reveal.anchorPoint = CGPoint(x: 0, y: 0.5)
            reveal.bounds = CGRect(x: 0, y: 0, width: t.bounds.width, height: t.bounds.height * 1.4)
            reveal.position = CGPoint(x: 0, y: t.bounds.height / 2)
            t.mask = reveal
            let writeTime = i < wi ? 0.1 : min(0.6, max(0.15, w.end - w.start))
            animate(reveal, "bounds.size.width", from: 0, to: t.bounds.width, duration: writeTime, timing: .linear)

            // Big words get a scribbled underline in the accent colour.
            if w.text.count >= 6 {
                let u = CAShapeLayer()
                let path = CGMutablePath()
                let y0 = t.position.y + textSize.height * 0.05
                path.move(to: CGPoint(x: journalX, y: y0))
                var x = journalX
                var up = true
                while x < journalX + textSize.width {
                    x += journalSize * 0.35
                    path.addQuadCurve(to: CGPoint(x: min(x, journalX + textSize.width), y: y0),
                                      control: CGPoint(x: x - journalSize * 0.17, y: y0 + (up ? 3 : -3)))
                    up.toggle()
                }
                u.path = path
                u.strokeColor = palette.current
                u.fillColor = nil
                u.lineWidth = max(2, journalSize * 0.07)
                u.lineCap = .round
                page.addSublayer(u)
                animate(u, "strokeEnd", from: 0, to: 1, duration: 0.35, delay: writeTime)
            }
            journalX += textSize.width + journalSize * 0.32

            // A little doodle at the end of some lines.
            if i == line.words.count - 1, rnd(journalRow, journalPages) > 0.55 {
                let d = CATextLayer()
                d.string = ["★", "♥", "✿", "☆", "♪"][Int(rnd(journalPages, journalRow) * 5) % 5]
                d.font = NSFont.systemFont(ofSize: journalSize * 0.8)
                d.fontSize = journalSize * 0.8
                d.foregroundColor = palette.current
                d.contentsScale = scale
                d.bounds = CGRect(x: 0, y: 0, width: journalSize, height: journalSize)
                d.position = CGPoint(x: min(journalX + journalSize * 0.3, pageW * 0.93), y: baselineY + journalSize * 0.45)
                page.addSublayer(d)
                spring(d, "transform.scale", from: 0.01, to: 1, damping: 8, stiffness: 200, delay: writeTime + 0.2)
            }
            journalFilled += 1
        }
    }
}

// MARK: - Newspaper

extension LyricsOverlayView {
    func serif(_ size: CGFloat, bold: Bool) -> NSFont {
        let names = bold ? ["Didot-Bold", "TimesNewRomanPS-BoldMT", "Georgia-Bold"]
                         : ["Georgia", "TimesNewRomanPSMT", "Didot"]
        for n in names { if let f = NSFont(name: n, size: size) { return f } }
        return NSFont.systemFont(ofSize: size, weight: bold ? .heavy : .regular)
    }

    private func newsText(_ s: String, _ f: NSFont, color: CGColor, width: CGFloat? = nil) -> CATextLayer {
        let t = CATextLayer()
        t.string = s
        t.font = f
        t.fontSize = f.pointSize
        t.foregroundColor = color
        t.contentsScale = scale
        t.alignmentMode = .center
        if let width {
            t.isWrapped = true
            let r = (s as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                 options: [.usesLineFragmentOrigin], attributes: [.font: f])
            t.bounds = CGRect(x: 0, y: 0, width: width, height: ceil(r.height) + 4)
        } else {
            let sz = (s as NSString).size(withAttributes: [.font: f])
            t.bounds = CGRect(x: 0, y: 0, width: ceil(sz.width) + 6, height: ceil(sz.height) + 2)
        }
        return t
    }

    /// Newspaper — a front page spins in; each sung line is printed as the headline,
    /// word by word, and older lines drop into the columns below.
    func newspaper(_ line: LyricLine, wi: Int, lineChanged: Bool) {
        let pageW = min(W * 0.6, H * 0.95)
        let pageH = pageW * 0.78
        let ink = CGColor(red: 0.08, green: 0.07, blue: 0.06, alpha: 1)
        let paper = CGColor(red: 0.93, green: 0.91, blue: 0.85, alpha: 1)

        if journalPage == nil {
            let page = CALayer()
            page.bounds = CGRect(x: 0, y: 0, width: pageW, height: pageH)
            page.position = CGPoint(x: W / 2, y: H / 2)
            page.backgroundColor = paper
            page.shadowColor = CGColor(gray: 0, alpha: 1)
            page.shadowOpacity = 0.6
            page.shadowRadius = 26
            page.shadowOffset = CGSize(width: 0, height: -10)

            // Masthead
            let title = newsText("The Daily Lyric", serif(pageH * 0.1, bold: true), color: ink)
            title.position = CGPoint(x: pageW / 2, y: pageH * 0.88)
            page.addSublayer(title)
            let df = DateFormatter()
            df.dateFormat = "EEEE, MMMM d, yyyy"
            let np = trackTitle.isEmpty ? "" : "  ·  NOW PLAYING: \(trackTitle.uppercased())"
            let dateline = newsText(df.string(from: Date()).uppercased() + np, serif(pageH * 0.026, bold: false), color: ink)
            dateline.position = CGPoint(x: pageW / 2, y: pageH * 0.785)
            if dateline.bounds.width > pageW * 0.9 { dateline.bounds.size.width = pageW * 0.9; dateline.truncationMode = .end }
            page.addSublayer(dateline)
            for (y, h) in [(pageH * 0.81, 2.0), (pageH * 0.76, 1.0), (pageH * 0.755, 1.0)] {
                let rule = CALayer()
                rule.backgroundColor = ink
                rule.frame = CGRect(x: pageW * 0.05, y: y, width: pageW * 0.9, height: CGFloat(h))
                page.addSublayer(rule)
            }
            // Column dividers for the "stories" below the headline.
            for k in 1..<3 {
                let col = CALayer()
                col.backgroundColor = CGColor(gray: 0.1, alpha: 0.35)
                col.frame = CGRect(x: pageW * (0.05 + 0.3 * CGFloat(k)), y: pageH * 0.06, width: 1, height: pageH * 0.28)
                page.addSublayer(col)
            }
            stage.addSublayer(page)

            // The classic spinning newspaper.
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = -.pi * 6.0
            spin.toValue = -0.02
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.02
            grow.toValue = 1
            let g = CAAnimationGroup()
            g.animations = [spin, grow]
            g.duration = 0.9
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            page.add(g, forKey: "spin")
            page.transform = CATransform3DMakeRotation(-0.02, 0, 0, 1)
            journalPage = page
            newsStories = []
        }
        guard let page = journalPage else { return }

        if lineChanged {
            // Yesterday's headline becomes a story in the columns.
            if let old = newsHeadline {
                let text = old.compactMap { $0.string as? String }.joined(separator: " ")
                old.forEach { $0.removeFromSuperlayer() }
                let story = newsText(text, serif(pageH * 0.034, bold: true), color: ink, width: pageW * 0.27)
                page.addSublayer(story)
                newsStories.insert(story, at: 0)
                if newsStories.count > 3 { newsStories.removeLast().removeFromSuperlayer() }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.35)
                for (k, s) in newsStories.enumerated() {
                    s.position = CGPoint(x: pageW * (0.2 + 0.3 * CGFloat(k)), y: pageH * 0.34 - s.bounds.height / 2)
                }
                CATransaction.commit()
                animate(story, "opacity", from: 0, to: 1, duration: 0.3)
            }
            newsHeadline = []
            // Size the headline so the whole line fits on at most two rows.
            var size = pageH * 0.13
            let wide = pageW * 0.88
            while size > pageH * 0.05,
                  (line.text.uppercased() as NSString).size(withAttributes: [.font: serif(size, bold: true)]).width > wide * 1.9 {
                size *= 0.92
            }
            journalSize = size
            journalFilled = 0
            journalX = 0
            journalRow = 0
        }

        let f = serif(journalSize, bold: true)
        let rowY = [pageH * 0.64, pageH * 0.64 - journalSize * 1.05]
        while journalFilled <= wi, journalFilled < line.words.count {
            let i = journalFilled
            let word = line.words[i].text.uppercased()
            let t = newsText(word, f, color: i == wi ? ink : ink)
            let spaceW = journalSize * 0.28
            if journalX + t.bounds.width > pageW * 0.88, journalRow == 0 {
                journalRow = 1
                journalX = 0
            }
            t.anchorPoint = CGPoint(x: 0, y: 0.5)
            t.position = CGPoint(x: pageW * 0.06 + journalX, y: rowY[journalRow])
            page.addSublayer(t)
            newsHeadline?.append(t)
            journalX += t.bounds.width + spaceW
            // Each word is stamped onto the page.
            animate(t, "transform.scale", from: 1.6, to: 1, duration: 0.14, timing: .easeIn)
            animate(t, "opacity", from: 0, to: 1, duration: 0.1)
            journalFilled += 1
        }
        // Centre each headline row as it grows.
        if let words = newsHeadline {
            for row in 0...1 {
                let rowWords = words.filter { abs($0.position.y - rowY[row]) < 1 }
                guard let first = rowWords.first, let last = rowWords.last else { continue }
                let width = last.frame.maxX - first.frame.minX
                let shift = (pageW - width) / 2 - first.frame.minX
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.15)
                for w in rowWords { w.position.x += shift }
                CATransaction.commit()
            }
        }
    }
}
