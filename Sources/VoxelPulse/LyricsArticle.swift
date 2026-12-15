import AppKit
import QuartzCore

/// Draws a slice of laid-out text with TextKit, so the highlighter marks
/// (measured with the same layout manager) line up exactly with the words.
final class ArticleTextLayer: CALayer {
    var textLayout: NSLayoutManager?
    /// Kept here because a layout manager doesn't keep its text alive.
    var textStorage: NSTextStorage?
    var glyphRange = NSRange(location: 0, length: 0)
    /// Where the text container's origin sits, in this layer's y-down space.
    var textOrigin = CGPoint.zero

    override func draw(in ctx: CGContext) {
        guard let lm = textLayout, glyphRange.length > 0 else { return }
        ctx.saveGState()
        // TextKit draws top-down; flip the layer's bottom-up space to match.
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        lm.drawGlyphs(forGlyphRange: glyphRange, at: textOrigin)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}

/// Original filler prose for the Article style: ordinary magazine and novel
/// passages that each sung line is dropped into, so every line looks like a
/// clipping from a different article with the lyric highlighted in it.
enum ArticleProse {
    static let passages: [String] = [
        "The market opened early that morning, long before the first trams came down the hill. Vendors unrolled their awnings in silence, stacking crates of pears and late tomatoes while the street sweepers worked their way along the gutters. By seven the square was loud with radios and the smell of bread, and the pigeons had taken up their usual places along the fountain's rim, waiting for whatever the day might drop.",
        "Researchers have long suspected that the shape of a coastline changes the weather above it. In a study published this spring, a team of climatologists tracked sea breezes along three hundred kilometres of shore and found that even small headlands bend the wind enough to decide where afternoon storms will form. The results surprised the authors, who had expected the effect to vanish over open water.",
        "She kept the letters in a biscuit tin at the back of the wardrobe, tied with a ribbon that had long since lost its colour. Every winter she took them out, read the first line of each, and put them back without finishing any of them. It was not that she had forgotten what they said. It was that she remembered it too well, and preferred the version she carried in her head.",
        "The new library is built almost entirely of timber, its reading rooms stepping down the slope toward the river in a series of wide terraces. Architects describe the building as a long conversation with the landscape: windows frame the old willows on the bank, and in the late afternoon the light falls across the tables in long amber bands that the staff have learned to plan their day around.",
        "For most of the century the railway was the only reliable way across the plateau. Trains ran twice a day in summer and once a week in winter, when the snow drifted higher than the carriages and crews went ahead with shovels and lanterns. Older residents still talk about the year the line closed for a month, and how the whole valley seemed to hold its breath until the whistle came back.",
        "Good coffee, the owner insists, is mostly a matter of patience. He weighs every dose, waits out every bloom, and refuses to rush a pour no matter how long the queue becomes. Regulars have stopped complaining. Some of them now arrive early simply to watch him work, leaning on the counter while the kettle ticks and the room fills slowly with the smell of roasted fruit and smoke.",
        "Night fell quickly over the harbour. One by one the boats came in, their engines coughing as they nosed against the pilings, and the men threw their ropes ashore without a word. Somewhere above the town a dog was barking at nothing. The lighthouse began its slow turn, sweeping the water and the rooftops and the hills beyond, and for a moment everything it touched seemed to stand perfectly still.",
        "Critics were divided when the exhibition opened. Some called it the most ambitious show the museum had attempted in a decade; others dismissed it as noise. What no one disputed was the crowd. On the first weekend the queue stretched around the block and into the park, where people sat on the grass with paper cups and waited, quite cheerfully, for hours.",
        "The garden had been abandoned for years before the new owners arrived. Brambles had swallowed the greenhouse and ivy had pulled down half of the wall, but beneath it all the old beds were still there, edged in brick and laid out with a precision that suggested someone had once cared about them very much. By the second summer the roses were flowering again.",
        "Engineers say the bridge was designed to move. In high winds the deck can sway nearly a metre from side to side, a motion that is perfectly safe but deeply unsettling to anyone walking across. Signs at either end advise pedestrians to keep going and not to look down, advice that most of them, judging by the photographs, cheerfully ignore.",
    ]

    /// A passage split around a point, so a lyric can sit in the middle of it.
    static func around(seed: Int, minimum: Int) -> (before: String, after: String) {
        var text = ""
        var i = abs(seed) % passages.count
        while text.count < minimum * 2 + 200 {
            text += (text.isEmpty ? "" : " ") + passages[i]
            i = (i + 3) % passages.count
        }
        // Break at a word boundary near the middle.
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        let cut = words.count / 2 + (abs(seed) % 7) - 3
        let b = words[..<max(1, cut)].joined(separator: " ")
        let a = words[max(1, cut)...].joined(separator: " ")
        return (String(b.suffix(minimum * 2)), String(a.prefix(minimum * 2)))
    }
}

/// Article — every sung line appears inside a page of ordinary article text,
/// like a zoomed-in photo of a magazine page: big serif prose cropped at the
/// edges, the lyric in bold, and a highlighter block sweeping across each word
/// as it's sung. Each new line lands in a different article.
extension LyricsOverlayView {

    func article(_ lines: [LyricLine], li: Int, wi: Int, lineChanged: Bool) {
        if lineChanged || articlePage == nil || articleLine != li {
            articleBuild(lines[li].words, index: li)
        }
        articleMark(lines[li], upTo: wi)
    }

    /// No one is singing (intro, instrumental break, pause, no lyrics found):
    /// keep a page of the article on screen, just without a highlighted line.
    func articleIdle() {
        guard articleLine != -1 else { return }
        articleBuild([], index: -1)
    }

    // MARK: Look

    /// Three kinds of paper, taken in turn so consecutive lines feel like
    /// different clippings: newsprint, white magazine stock and aged paper.
    private func articlePaper(_ look: Int) -> (paper: NSColor, ink: NSColor) {
        switch look {
        case 1: return (NSColor(srgbRed: 0.965, green: 0.955, blue: 0.93, alpha: 1), NSColor(white: 0.16, alpha: 1))
        case 2: return (NSColor(srgbRed: 0.93, green: 0.89, blue: 0.81, alpha: 1), NSColor(srgbRed: 0.20, green: 0.17, blue: 0.12, alpha: 1))
        default: return (NSColor(srgbRed: 0.91, green: 0.925, blue: 0.94, alpha: 1), NSColor(srgbRed: 0.20, green: 0.25, blue: 0.30, alpha: 1))
        }
    }

    /// Highlighter yellow, unless a lyric colour has been picked.
    private var articleMarker: CGColor {
        if LyricColors.all[Settings.shared.lyricColor].hue != nil { return palette.highlight }
        return CGColor(srgbRed: 1.0, green: 0.90, blue: 0.16, alpha: 1)
    }

    /// Lyric words not yet sung: a dark, slightly coloured ink.
    private var articleUnsung: CGColor {
        CGColor(srgbRed: 0.20, green: 0.24, blue: 0.08, alpha: 1)
    }

    private func articleFont(_ size: CGFloat, italic: Bool) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .regular)
        guard let serif = base.fontDescriptor.withDesign(.serif) else { return base }
        return NSFont(descriptor: italic ? serif.withSymbolicTraits(.italic) : serif, size: size) ?? base
    }

    /// The lyric: heavy sans, so it jumps out of the serif page.
    private func articleLyricFont(_ size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: .black)
    }

    /// Paper with a fine grain, as a repeating pattern colour.
    private func grainyPaper(_ paper: NSColor) -> CGColor {
        let n = 96
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let c = paper.usingColorSpace(.sRGB) ?? paper
        for i in 0..<(n * n) {
            let g = Double(Int.random(in: -9...9)) / 255
            px[i * 4] = UInt8(max(0, min(255, (c.redComponent + g) * 255)))
            px[i * 4 + 1] = UInt8(max(0, min(255, (c.greenComponent + g) * 255)))
            px[i * 4 + 2] = UInt8(max(0, min(255, (c.blueComponent + g * 0.9) * 255)))
            px[i * 4 + 3] = 255
        }
        let image: CGImage? = px.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let image else { return paper.cgColor }
        return NSColor(patternImage: NSImage(cgImage: image, size: NSSize(width: n, height: n))).cgColor
    }

    // MARK: Page

    /// Builds a page with `lyric` as a centred line in the middle of the
    /// article; with no words, just the article (`index` -1).
    func articleBuild(_ lyric: [LyricWord], index li: Int) {
        let look = (li + 3) % 3
        let (paperColor, ink) = articlePaper(look)

        // A close-up of the page, ~12 rows on screen; the lyric-size setting scales it.
        let size = max(18, H * 0.062 * CGFloat(Settings.shared.lyricScale))
        let rowH = size * 1.2
        let lyricSize = size * 1.25
        let lyricRowH = lyricSize * 1.2
        let sheetW = W * 1.5, sheetH = H * 1.6              // overfills the screen even when tilted
        let columnW = W * 1.08                             // just wider than the screen: text bleeds off the edges
        let margin = (sheetW - columnW) / 2
        let lyricInset = (columnW - W * 0.84) / 2           // the lyric always fits on screen

        // Same song, same clippings (a stable number from the track ID).
        let songSeed = (trackID ?? "").unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 100_003 }
        let charsPerRow = max(10, Int(columnW / (size * 0.45)))
        let need = charsPerRow * Int(sheetH * 0.55 / rowH + 2)
        let (before, after) = ArticleProse.around(seed: li * 7 + songSeed, minimum: need)

        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = rowH
        para.maximumLineHeight = rowH
        para.alignment = .justified
        // The lyric gets its own centred paragraph, like a pull quote.
        let lyricPara = NSMutableParagraphStyle()
        lyricPara.minimumLineHeight = lyricRowH
        lyricPara.maximumLineHeight = lyricRowH
        lyricPara.alignment = .center
        lyricPara.firstLineHeadIndent = lyricInset
        lyricPara.headIndent = lyricInset
        lyricPara.tailIndent = -lyricInset
        lyricPara.paragraphSpacingBefore = rowH * 0.35
        lyricPara.paragraphSpacing = rowH * 0.35
        // Italic above the lyric and upright below, as if two clippings met.
        let above: [NSAttributedString.Key: Any] = [.font: articleFont(size, italic: true), .paragraphStyle: para, .foregroundColor: ink]
        let below: [NSAttributedString.Key: Any] = [.font: articleFont(size, italic: false), .paragraphStyle: para, .foregroundColor: ink]
        // The lyric only takes up room here; its words are drawn as separate
        // layers on top so each can change colour as it's sung.
        let lyricAttrs: [NSAttributedString.Key: Any] = [.font: articleLyricFont(lyricSize), .paragraphStyle: lyricPara,
                                                         .foregroundColor: NSColor.clear]
        let text = NSMutableAttributedString(string: before, attributes: above)
        let lineStart: Int
        var wordRanges: [NSRange] = []
        if lyric.isEmpty {
            text.append(NSAttributedString(string: " ", attributes: above))
            lineStart = text.length
        } else {
            text.append(NSAttributedString(string: "\n", attributes: above))
            lineStart = text.length
            for (k, w) in lyric.enumerated() {
                if k > 0 { text.append(NSAttributedString(string: " ", attributes: lyricAttrs)) }
                wordRanges.append(NSRange(location: text.length, length: (w.text as NSString).length))
                text.append(NSAttributedString(string: w.text, attributes: lyricAttrs))
            }
            text.append(NSAttributedString(string: "\n", attributes: lyricAttrs))
        }
        text.append(NSAttributedString(string: after, attributes: below))

        let storage = NSTextStorage(attributedString: text)
        let lm = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: columnW, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        lm.addTextContainer(container)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: container)
        func rect(_ chars: NSRange) -> CGRect {
            lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: chars, actualCharacterRange: nil), in: container)
        }
        // With no lyric, centre on the join between the two clippings.
        let lineRect = lyric.isEmpty
            ? rect(NSRange(location: max(0, lineStart - 1), length: 1))
            : wordRanges.map(rect).reduce(CGRect.null) { $0.union($1) }

        // Sheet space is bottom-up; text space is top-down. Put the lyric at the
        // sheet's middle, which is the middle of the screen.
        let visible = CGRect(x: 0, y: lineRect.midY - sheetH / 2, width: columnW, height: sheetH)
        func sheetY(_ y: CGFloat) -> CGFloat { sheetH - (y - visible.minY) }

        // The paper sheet: tilted back in 3D and turned a touch, with a shadow.
        let sheet = CALayer()
        sheet.bounds = CGRect(x: 0, y: 0, width: sheetW, height: sheetH)
        // The lyric paragraph is centred in the column, and the column on the sheet.
        sheet.position = CGPoint(x: W / 2, y: H / 2)
        sheet.backgroundColor = grainyPaper(paperColor)
        // Seen from a little above: the top recedes, the bottom rows come closer.
        var tilt = CATransform3DIdentity
        tilt.m34 = -1 / 2400
        tilt = CATransform3DRotate(tilt, look == 1 ? 0.14 : 0.11, 1, 0, 0)
        tilt = CATransform3DRotate(tilt, look == 2 ? 0.012 : -0.01, 0, 0, 1)
        sheet.transform = tilt

        // Highlighter marks, behind the text, blended into the paper.
        var marks: [CALayer] = []
        let markH = lyricRowH * 0.86
        for (k, r) in wordRanges.enumerated() {
            var box = rect(r)
            if k + 1 < wordRanges.count {
                let next = rect(wordRanges[k + 1])
                if abs(next.minY - box.minY) < 1 { box.size.width = next.minX - box.minX }
            }
            let m = CALayer()
            m.backgroundColor = articleMarker
            m.shadowColor = articleMarker
            m.shadowOpacity = 0.6
            m.shadowRadius = size * 0.08
            m.shadowOffset = .zero
            m.cornerRadius = markH * 0.12
            m.anchorPoint = CGPoint(x: 0, y: 0.5)
            m.bounds = CGRect(x: 0, y: 0, width: 0, height: markH)
            // A hand-drawn stroke: a little low, a little crooked.
            m.position = CGPoint(x: margin + box.minX - size * 0.1,
                                 y: sheetY(box.midY) - lyricRowH * 0.06 + CGFloat(k % 2 == 0 ? 1 : -1) * size * 0.02)
            m.setValue(box.width + size * 0.2, forKey: "fullWidth")
            m.transform = CATransform3DMakeRotation(k % 2 == 0 ? -0.008 : 0.006, 0, 0, 1)
            sheet.addSublayer(m)
            marks.append(m)
        }
        // The lyric's words, dark until sung.
        var words: [CATextLayer] = []
        for (k, r) in wordRanges.enumerated() {
            let box = rect(r)
            let t = CATextLayer()
            t.string = lyric[k].text
            t.font = articleLyricFont(lyricSize)
            t.fontSize = lyricSize
            t.foregroundColor = articleUnsung
            t.contentsScale = scale
            t.alignmentMode = .left
            t.bounds = CGRect(x: 0, y: 0, width: box.width + lyricSize, height: lyricRowH)
            t.anchorPoint = CGPoint(x: 0, y: 0.5)
            t.position = CGPoint(x: margin + box.minX, y: sheetY(box.midY) + lyricRowH * 0.02)
            t.shadowColor = CGColor(gray: 1, alpha: 1)
            t.shadowOpacity = 0
            t.shadowRadius = lyricSize * 0.12
            t.shadowOffset = .zero
            words.append(t)
        }

        // The text twice: a soft, out-of-focus copy for the page and a sharp
        // copy that only shows around the highlighted line (depth of field).
        let lyricBand = (lineRect.height / 2 + rowH * 1.6) / sheetH   // half-height, as a fraction
        let centre = (sheetY(lineRect.midY)) / sheetH
        func pageText(sharp: Bool) -> ArticleTextLayer {
            let t = ArticleTextLayer()
            t.textLayout = lm
            t.textStorage = storage
            t.glyphRange = lm.glyphRange(forBoundingRect: visible, in: container)
            t.textOrigin = CGPoint(x: 0, y: -visible.minY)
            t.contentsScale = scale
            t.frame = CGRect(x: margin, y: 0, width: columnW, height: sheetH)
            t.setNeedsDisplay()
            let mask = CAGradientLayer()
            mask.frame = t.bounds
            mask.startPoint = CGPoint(x: 0.5, y: 0)
            mask.endPoint = CGPoint(x: 0.5, y: 1)
            let fade = 0.12
            let lo = max(0, centre - lyricBand), hi = min(1, centre + lyricBand)
            mask.locations = [0, NSNumber(value: max(0, lo - fade)), NSNumber(value: lo),
                              NSNumber(value: hi), NSNumber(value: min(1, hi + fade)), 1]
            let on = CGColor(gray: 0, alpha: 1), off = CGColor(gray: 0, alpha: 0)
            mask.colors = sharp ? [off, off, on, on, off, off] : [on, on, off, off, on, on]
            if !sharp {
                // Soften rather than hide the sharp band in the blurred copy, so nothing pops.
                mask.colors = [on, on, CGColor(gray: 0, alpha: 0.0), CGColor(gray: 0, alpha: 0.0), on, on]
            }
            t.mask = mask
            if !sharp { blur(t, radius: max(2, size * 0.075)) }
            return t
        }
        sheet.addSublayer(pageText(sharp: false))
        sheet.addSublayer(pageText(sharp: true))
        words.forEach { sheet.addSublayer($0) }

        // The camera: each clipping slowly pushes in and drifts.
        let page = CALayer()
        page.frame = bounds
        page.sublayerTransform = CATransform3DIdentity
        page.addSublayer(sheet)
        let push = CABasicAnimation(keyPath: "transform")
        push.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        // Scaling about the screen's centre keeps the lyric centred.
        push.toValue = NSValue(caTransform3D: CATransform3DMakeScale(1.035, 1.035, 1))
        push.duration = lyric.isEmpty ? 30 : 12
        push.timingFunction = CAMediaTimingFunction(name: .easeOut)
        push.fillMode = .forwards
        push.isRemovedOnCompletion = false
        page.add(push, forKey: "push")

        // Cut to the new clipping: it slides up into place as the old one drops away.
        if let old = articlePage { dismiss(old, dy: H * 0.08, duration: 0.35) }
        stage.addSublayer(page)
        animate(page, "position.y", from: page.position.y - H * 0.1, to: page.position.y, duration: 0.45, timing: .easeOut)
        animate(page, "opacity", from: 0, to: 1, duration: 0.25)
        articlePage = page
        articleMarks = marks
        articleWords = words
        articleMarked = 0
        articleLine = li
    }

    /// Sweeps the highlighter under every word up to `wi`; the word being
    /// sung fills over its own length.
    func articleMark(_ line: LyricLine, upTo wi: Int) {
        while articleMarked <= wi, articleMarked < articleMarks.count, articleMarked < line.words.count {
            let k = articleMarked
            let m = articleMarks[k]
            let full = (m.value(forKey: "fullWidth") as? CGFloat) ?? 0
            let w = line.words[k]
            CATransaction.begin()
            CATransaction.setAnimationDuration(k < wi ? 0.08 : min(0.6, max(0.14, w.end - w.start)))
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            m.bounds.size.width = full
            if k < articleWords.count {
                // Sung: white, glowing on the highlighter.
                articleWords[k].foregroundColor = CGColor(gray: 1, alpha: 1)
                articleWords[k].shadowOpacity = 0.9
            }
            CATransaction.commit()
            articleMarked += 1
        }
    }

    /// Fades the page away (instrumental break, pause, song change).
    func articleClear() {
        if let p = articlePage { dismiss(p, dy: 0, duration: 0.3) }
        articlePage = nil
        articleMarks = []
        articleWords = []
        articleMarked = 0
        articleLine = nil
    }

    /// Removes the page at once (style switched).
    func articleReset() {
        articlePage?.removeFromSuperlayer()
        articlePage = nil
        articleMarks = []
        articleWords = []
        articleMarked = 0
        articleLine = nil
    }
}
