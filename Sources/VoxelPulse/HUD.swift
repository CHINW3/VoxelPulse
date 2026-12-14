import AppKit

/// A small message that appears briefly near the bottom of the main screen,
/// e.g. "Lyrics 0.1 s earlier" after a shortcut. Clicks pass through it.
@MainActor
final class HUD {
    static let shared = HUD()

    private var panel: NSPanel?
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    func show(_ text: String, symbol: String? = nil) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let attributed = NSMutableAttributedString()
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let attachment = NSTextAttachment()
            attachment.image = image.withSymbolConfiguration(.init(pointSize: 17, weight: .semibold))
            attributed.append(NSAttributedString(attachment: attachment))
            attributed.append(NSAttributedString(string: "  "))
        }
        attributed.append(NSAttributedString(string: text))
        attributed.addAttributes([.font: NSFont.systemFont(ofSize: 17, weight: .semibold),
                                  .foregroundColor: NSColor.white],
                                 range: NSRange(location: 0, length: attributed.length))
        label.attributedStringValue = attributed
        label.sizeToFit()

        let size = NSSize(width: label.frame.width + 44, height: 48)
        let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.12)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        label.frame.origin = NSPoint(x: 22, y: (size.height - label.frame.height) / 2)

        hideWork?.cancel()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }

        let work = DispatchWorkItem { [weak panel] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel?.animator().alphaValue = 0 },
                                                completionHandler: { panel?.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.state = .active
        blur.blendingMode = .behindWindow
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 24
        blur.layer?.masksToBounds = true
        blur.autoresizingMask = [.width, .height]
        blur.addSubview(label)
        p.contentView = blur
        return p
    }
}
