import AppKit
import Metal
import MetalKit
import QuartzCore

/// Must match `struct Uniforms` in the shader (128 bytes).
struct Uniforms {
    var resolution: SIMD2<Float> = .zero
    var time: Float = 0
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var level: Float = 0
    var beat: Float = 0
    var scene: Int32 = 0
    var hue: Float = 0
    var intensity: Float = 1
    var fade: Float = 1
    var viewRect: SIMD4<Float> = .zero
    var canvas: SIMD2<Float> = .zero
    var dim: Float = 0
    var pad: Float = 0
    var glowA: SIMD4<Float> = SIMD4(0.8, 0.3, 1.0, 1)
    var glowB: SIMD4<Float> = SIMD4(0.2, 0.5, 1.0, 1)
    var glowParams: SIMD4<Float> = .zero
}

/// Shared GPU state plus the per-frame audio/scene state that every screen draws with.
final class RenderEngine {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let analyzer: AudioAnalyzer

    private var lastUpdate: CFTimeInterval = 0
    private var sceneTime: Double = 0
    private var activity: Float = 0
    private var bassFast: Float = 0
    private var bassSlow: Float = 0
    private var lastDrop: CFTimeInterval = 0
    /// Goes up by one on every detected drop (the app watches it).
    private(set) var dropCount = 0
    private var lastBeatCount = 0
    private var shown = AudioFeatures()
    private var beatEnvelope: Float = 0

    // Scene switching with a short fade through black.
    private(set) var currentScene: Int
    private var pendingScene: Int?
    private var fade: Float = 0

    private(set) var uniforms = Uniforms()
    /// Set by the app when lyrics are on screen, so busy scenes darken behind them.
    var lyricsVisible = false
    /// Edge glow colours (sRGB 0…1), set from the lyric colours / album artwork.
    var glowColors: (SIMD3<Float>, SIMD3<Float>) = (SIMD3(0.8, 0.3, 1.0), SIMD3(0.2, 0.5, 1.0))
    private var dim: Float = 0
    private(set) var spectrum = [Float](repeating: 0, count: AudioAnalyzer.bandCount)
    /// The song's cover art, for the Album Glow scene.
    private(set) var artwork: MTLTexture
    private let placeholderArt: MTLTexture
    private var artworkTrack: String?

    init(analyzer: AudioAnalyzer) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw CaptureError("Metal is not available on this Mac")
        }
        self.device = device
        self.queue = queue
        self.analyzer = analyzer

        let pd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let placeholder = device.makeTexture(descriptor: pd) else {
            throw CaptureError("Couldn't create a Metal texture")
        }
        var grey: [UInt8] = [40, 30, 60, 255]
        placeholder.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &grey, bytesPerRow: 4)
        placeholderArt = placeholder
        artwork = placeholder

        let library = try device.makeLibrary(source: shaderSource, options: nil)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "vmain")
        desc.fragmentFunction = library.makeFunction(name: "fmain")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: desc)
        currentScene = Settings.shared.scene
    }

    /// Loads the cover art of a new song (once per track).
    func setArtwork(_ data: Data?, track: String?) {
        guard track != artworkTrack else { return }
        artworkTrack = track
        guard let data, !data.isEmpty else { artwork = placeholderArt; return }
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .allocateMipmaps: true,
            .generateMipmaps: true,
            .SRGB: false,
        ]
        artwork = (try? loader.newTexture(data: data, options: options)) ?? placeholderArt
    }

    func switchScene(to index: Int) {
        guard index != currentScene || pendingScene != nil else { return }
        pendingScene = index
    }

    /// Advances shared state once per display frame (safe to call from several views).
    func update() {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.1, lastUpdate == 0 ? 1.0 / 60 : now - lastUpdate))
        guard now - lastUpdate > 0.004 else { return }
        lastUpdate = now

        let settings = Settings.shared
        // Scene clock, running at the chosen animation speed. Wrapped so Float
        // precision stays good when it runs for days.
        sceneTime = (sceneTime + Double(dt) * settings.animationSpeed).truncatingRemainder(dividingBy: 3600)
        let time = Float(sceneTime)

        // Audio, or a calm synthetic pulse when nothing is playing.
        var target = analyzer.snapshot()
        let silent = analyzer.secondsSinceInput > 1.5 || target.level < 0.02
        if silent {
            for i in 0..<AudioAnalyzer.bandCount {
                target.spectrum[i] = 0.18 + 0.12 * sinf(time * 0.8 + Float(i) * 0.35)
            }
            target.bass = 0.15 + 0.1 * sinf(time * 1.1)
            target.mid = 0.15
            target.treble = 0.1
            target.level = 0.15
        }
        // Is real music playing? (Used to rest the edge glow.)
        activity += ((silent ? 0 : 1) - activity) * min(1, dt * 0.6)
        // Drops: a big bass surge after a calmer stretch.
        bassFast += (target.bass - bassFast) * min(1, dt * 4)
        bassSlow += (target.bass - bassSlow) * min(1, dt * 0.12)
        if !silent && bassFast > 0.55 && bassFast > bassSlow * 1.9 && now - lastDrop > 25 {
            lastDrop = now
            dropCount += 1
        }

        let k = 1 - expf(-dt * 18)
        for i in 0..<AudioAnalyzer.bandCount {
            shown.spectrum[i] += (target.spectrum[i] - shown.spectrum[i]) * k
        }
        shown.bass += (target.bass - shown.bass) * k
        shown.mid += (target.mid - shown.mid) * k
        shown.treble += (target.treble - shown.treble) * k
        shown.level += (target.level - shown.level) * k

        if target.beatCount != lastBeatCount {
            lastBeatCount = target.beatCount
            if !silent { beatEnvelope = 1 }
        }
        beatEnvelope *= expf(-dt * 5.5)

        // Fade out → swap scene → fade in.
        if let next = pendingScene {
            fade = max(0, fade - dt * 3)
            if fade == 0 {
                currentScene = next
                pendingScene = nil
            }
        } else {
            fade = min(1, fade + dt * 1.5)
        }

        var hue = Palettes.all[settings.palette].hue
        if settings.driftColors { hue += time * 0.004 }

        uniforms.time = time
        uniforms.bass = shown.bass
        uniforms.mid = shown.mid
        uniforms.treble = shown.treble
        uniforms.level = shown.level
        uniforms.beat = beatEnvelope
        uniforms.scene = Int32(currentScene)
        uniforms.hue = hue
        uniforms.intensity = settings.intensity
        uniforms.fade = fade
        dim += ((lyricsVisible ? 1 : 0) - dim) * min(1, dt * 3)
        uniforms.dim = dim
        func linear(_ c: SIMD3<Float>) -> SIMD4<Float> {
            SIMD4(powf(c.x, 2.2), powf(c.y, 2.2), powf(c.z, 2.2), 1)
        }
        uniforms.glowA = linear(glowColors.0)
        uniforms.glowB = linear(glowColors.1)
        uniforms.pad = Float(settings.backgroundBrightness)
        let glowLevel = settings.glowFollowsMusic ? 0.15 + 0.85 * activity : 1
        uniforms.glowParams = SIMD4(settings.glowBrightness * glowLevel, settings.glowWidth,
                                    settings.glowSpeed, settings.glowParticles ? 1 : 0)
        spectrum = shown.spectrum
    }
}

/// One Metal view per screen. Renders below native resolution to save power;
/// the layer scales it up.
final class WallpaperView: MTKView, MTKViewDelegate {
    private let engine: RenderEngine
    var renderScale: CGFloat = 0.5 { didSet { updateDrawableSize() } }
    /// Added to the shared scene index ("different scene per display").
    var sceneOffset = 0
    /// This display's rectangle inside the shared canvas, in points (y up).
    /// Nil means the view is its own canvas.
    var spanRect: CGRect?
    var spanCanvas: CGSize = .zero

    init(frame: NSRect, engine: RenderEngine) {
        self.engine = engine
        super.init(frame: frame, device: engine.device)
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        autoResizeDrawable = false
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        layer?.isOpaque = true
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = (window?.backingScaleFactor ?? 2) * renderScale
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()),
                          height: max(1, (bounds.height * scale).rounded()))
        if drawableSize != size { drawableSize = size }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        engine.update()
        guard let pass = currentRenderPassDescriptor,
              let drawable = currentDrawable,
              let cmd = engine.queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        var u = engine.uniforms
        u.resolution = SIMD2(Float(drawableSize.width), Float(drawableSize.height))
        // Settings count scenes in menu order; the shader has its own numbers.
        let index = (Int(u.scene) + sceneOffset) % Scenes.all.count
        u.scene = Int32(Scenes.all[index].shader)
        if let r = spanRect {
            u.viewRect = SIMD4(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height))
            u.canvas = SIMD2(Float(spanCanvas.width), Float(spanCanvas.height))
        } else {
            u.viewRect = SIMD4(0, 0, Float(bounds.width), Float(bounds.height))
            u.canvas = SIMD2(Float(bounds.width), Float(bounds.height))
        }
        var spec = engine.spectrum

        enc.setRenderPipelineState(engine.pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.setFragmentBytes(&spec, length: MemoryLayout<Float>.stride * spec.count, index: 1)
        enc.setFragmentTexture(engine.artwork, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

/// A borderless window that lives on the desktop layer: under the icons and
/// every app, on all Spaces, and ignoring the mouse.
final class WallpaperWindow: NSWindow {
    let wallpaperView: WallpaperView
    let lyricsWindow: LyricsWindow
    /// The display's name as macOS gives it (identical monitors share it).
    let displayName: String
    /// What menus and Settings show; made unique by the app ("Name (2)").
    var displayLabel: String
    /// Lasting, unique key for per-display settings (made unique by the app
    /// if macOS ever reports the same ID for two displays).
    var displayKey: String
    let isMainDisplay: Bool
    var lyricsView: LyricsOverlayView { lyricsWindow.overlay }

    init(screen: NSScreen, engine: RenderEngine) {
        let bounds = NSRect(origin: .zero, size: screen.frame.size)
        wallpaperView = WallpaperView(frame: bounds, engine: engine)
        lyricsWindow = LyricsWindow(screen: screen)
        displayName = screen.localizedName
        displayLabel = screen.localizedName
        displayKey = WallpaperWindow.persistentKey(for: screen) ?? screen.localizedName
        isMainDisplay = screen == NSScreen.screens.first
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        animationBehavior = .none
        wallpaperView.autoresizingMask = [.width, .height]
        contentView = wallpaperView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The display's UUID, which macOS keeps the same across restarts and
    /// reconnections and which differs between two monitors of the same model.
    static func persistentKey(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
              let text = CFUUIDCreateString(nil, uuid) else { return nil }
        return "display:" + (text as String)
    }

    func showAll() {
        orderBack(nil)
        lyricsWindow.orderFrontRegardless()
    }

    func hideAll() {
        orderOut(nil)
        lyricsWindow.orderOut(nil)
    }
}

/// Transparent, click-through window holding the lyrics for one display.
/// Sits just above the wallpaper, or floats above every app.
final class LyricsWindow: NSWindow {
    let overlay: LyricsOverlayView

    init(screen: NSScreen) {
        overlay = LyricsOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        overlay.autoresizingMask = [.width, .height]
        contentView = overlay
        setLayer(.desktop)
    }

    func setLayer(_ layer: LyricsLayer) {
        switch layer {
        case .desktop:
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        case .floating:
            level = .floating
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        }
        orderFrontRegardless()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
