import CoreGraphics
import CoreText
import Foundation
import Metal
import simd
import VRHandsCore

/// Renders simple crisp 2D UI textures into MTLTexture via CoreGraphics + CoreText.
public enum TextureCanvas {
    public static func makeTexture(
        device: MTLDevice,
        width: Int,
        height: Int,
        draw: (CGContext, CGSize) -> Void
    ) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        update(texture: texture, draw: draw)
        return texture
    }

    public static func update(texture: MTLTexture, draw: (CGContext, CGSize) -> Void) {
        let width = texture.width
        let height = texture.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return
        }

        // Flip to top-left origin so drawing matches UV (0,0) top-left.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx, CGSize(width: width, height: height))

        let region = MTLRegionMake2D(0, 0, width, height)
        texture.replace(region: region, mipmapLevel: 0, withBytes: pixels, bytesPerRow: bytesPerRow)
    }

    public static func drawTitleBar(ctx: CGContext, size: CGSize, title: String, accent: CGColor) {
        let barH = size.height * 0.12
        ctx.setFillColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 0.96)
        ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: barH))

        ctx.setFillColor(accent)
        ctx.fill(CGRect(x: 0, y: barH - 3, width: size.width, height: 3))

        drawText(ctx: ctx, text: title, rect: CGRect(x: 18, y: barH * 0.22, width: size.width * 0.72, height: barH * 0.65), fontSize: barH * 0.48, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.95), alignment: .left)

        // Close button [X]
        let closeRect = CGRect(x: size.width * 0.88, y: 0, width: size.width * 0.12, height: barH)
        ctx.setFillColor(red: 0.85, green: 0.22, blue: 0.25, alpha: 0.95)
        ctx.fill(closeRect)
        drawText(ctx: ctx, text: "✕", rect: CGRect(x: closeRect.origin.x, y: barH * 0.2, width: closeRect.width, height: barH * 0.7), fontSize: barH * 0.5, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), alignment: .center)
    }

    public static func drawText(
        ctx: CGContext,
        text: String,
        rect: CGRect,
        fontSize: CGFloat,
        color: CGColor,
        alignment: CTTextAlignment = .left
    ) {
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
        var align = alignment
        let alignSetting = withUnsafePointer(to: &align) { ptr in
            CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: ptr)
        }
        let style = CTParagraphStyleCreate([alignSetting], 1)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)

        ctx.saveGState()
        // CoreText draws upright in bottom-left coordinates.
        ctx.translateBy(x: rect.origin.x, y: rect.origin.y + rect.height)
        ctx.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: rect.width, height: rect.height), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attrStr.length), path, nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }
}

/// Manages up to 3 world-anchored 3D windows, pointer raycasting, dragging, resizing, and palm menu.
public final class WindowManager: @unchecked Sendable {
    public let maxOpenWindows = 3
    private let lock = NSLock()
    private var windows: [Window3D] = []
    private var palmMenuWindow: Window3D?
    private var isPalmMenuOpen = false
    private var draggingWindowID: UUID?
    private var activeHover: (windowID: UUID, uv: SIMD2<Float>)?

    public var onMenuAction: ((WindowAppKind) -> Void)?
    public var onWindowClick: ((Window3D, SIMD2<Float>) -> Void)?
    public var onWindowScroll: ((Window3D, SIMD2<Float>) -> Void)?

    public init() {}

    public func allVisibleWindows() -> [Window3D] {
        lock.lock()
        var list = windows
        if isPalmMenuOpen, let menu = palmMenuWindow {
            list.append(menu)
        }
        lock.unlock()
        return list
    }

    public func focusedWindow() -> Window3D? {
        lock.lock()
        let focused = windows.first(where: { $0.isFocused }) ?? windows.last
        lock.unlock()
        return focused
    }

    public func togglePalmMenu(headPose: HeadPose, device: MTLDevice) {
        lock.lock()
        isPalmMenuOpen.toggle()
        if isPalmMenuOpen {
            let pos = headPose.position + headPose.forward * 0.95 + headPose.up * (-0.05)
            let menu = Window3D(
                kind: .menu,
                title: "Menú de Apps",
                position: pos,
                rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
                width: 0.62,
                height: 0.28
            )
            menu.faceHead(headPose.position)
            menu.texture = TextureCanvas.makeTexture(device: device, width: 620, height: 280) { ctx, size in
                ctx.setFillColor(red: 0.07, green: 0.09, blue: 0.14, alpha: 0.95)
                ctx.fill(CGRect(origin: .zero, size: size))
                TextureCanvas.drawTitleBar(ctx: ctx, size: size, title: "VRHands Menú (Máx 3 ventanas)", accent: CGColor(red: 0.3, green: 0.75, blue: 1.0, alpha: 1))
                let labels = ["Navegador", "Reloj", "Ajustes"]
                let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.18, 0.52, 0.95), (0.16, 0.72, 0.50), (0.62, 0.38, 0.92)]
                let pad: CGFloat = 20
                let btnW = (size.width - pad * 4) / 3
                let btnY = size.height * 0.26
                let btnH = size.height * 0.58
                for i in 0..<3 {
                    let bx = pad + CGFloat(i) * (btnW + pad)
                    ctx.setFillColor(red: colors[i].0, green: colors[i].1, blue: colors[i].2, alpha: 0.95)
                    let rect = CGRect(x: bx, y: btnY, width: btnW, height: btnH)
                    ctx.fill(rect)
                    TextureCanvas.drawText(ctx: ctx, text: labels[i], rect: CGRect(x: bx, y: btnY + btnH * 0.36, width: btnW, height: 48), fontSize: 30, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), alignment: .center)
                }
            }
            palmMenuWindow = menu
        }
        lock.unlock()
    }

    @discardableResult
    public func openWindow(kind: WindowAppKind, headPose: HeadPose) -> Window3D {
        lock.lock()
        defer { lock.unlock() }

        if let existing = windows.first(where: { $0.kind == kind }) {
            for w in windows { w.isFocused = false }
            existing.isFocused = true
            isPalmMenuOpen = false
            return existing
        }

        if windows.count >= maxOpenWindows {
            windows.removeFirst()
        }

        for w in windows { w.isFocused = false }

        let lateralOffset = Float(windows.count - 1) * 0.22
        let pos = headPose.position + headPose.forward * 1.2 + headPose.right * lateralOffset
        let (title, w, h): (String, Float, Float)
        switch kind {
        case .browser: (title, w, h) = ("Navegador 3D", 0.92, 0.60)
        case .clock: (title, w, h) = ("Reloj", 0.52, 0.32)
        case .settings: (title, w, h) = ("Ajustes VR", 0.66, 0.48)
        case .keyboard: (title, w, h) = ("Teclado 3D", 0.78, 0.30)
        case .menu: (title, w, h) = ("Menú", 0.62, 0.28)
        }

        let win = Window3D(
            kind: kind,
            title: title,
            position: pos,
            rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            width: w,
            height: h
        )
        win.faceHead(headPose.position)
        win.isFocused = true
        windows.append(win)
        isPalmMenuOpen = false
        return win
    }

    public func closeWindow(id: UUID) {
        lock.lock()
        windows.removeAll { $0.id == id }
        if isPalmMenuOpen && palmMenuWindow?.id == id {
            isPalmMenuOpen = false
        }
        if let last = windows.last, !windows.contains(where: { $0.isFocused }) {
            last.isFocused = true
        }
        lock.unlock()
    }

    public func updatePointer(headPose: HeadPose, hand3D: HandSkeleton3D?) {
        lock.lock()
        defer { lock.unlock() }

        let all = windows + (isPalmMenuOpen && palmMenuWindow != nil ? [palmMenuWindow!] : [])
        for w in all { w.cursorUV = nil }
        activeHover = nil

        guard let hand = hand3D,
              let thumb = hand.joints[.thumbTip],
              let index = hand.joints[.indexTip] else {
            return
        }

        let pinchMid = (thumb + index) * 0.5
        let ray = RaycastMath.headToPinchRay(headPosition: headPose.position, pinchWorldPoint: pinchMid)

        var bestHit: (Window3D, RayPlaneHit)?
        for win in all {
            if let hit = RaycastMath.intersectQuad(
                ray: ray,
                center: win.position,
                right: win.right,
                up: win.up,
                width: win.width,
                height: win.height
            ) {
                if bestHit == nil || hit.distance < bestHit!.1.distance {
                    bestHit = (win, hit)
                }
            }
        }

        if let (win, hit) = bestHit {
            win.cursorUV = hit.uv
            activeHover = (win.id, hit.uv)
        }
    }

    public func handleGestureEvents(_ events: [GestureEvent], headPose: HeadPose, device: MTLDevice) {
        for event in events {
            switch event {
            case .palmMenuTriggered:
                togglePalmMenu(headPose: headPose, device: device)

            case .pinchBegan:
                lock.lock()
                if let hover = activeHover {
                    let all = windows + (isPalmMenuOpen && palmMenuWindow != nil ? [palmMenuWindow!] : [])
                    if let win = all.first(where: { $0.id == hover.windowID }), win.isTitleBarHit(uv: hover.uv) {
                        draggingWindowID = win.id
                    }
                }
                lock.unlock()

            case .dragMoved(_, let delta):
                lock.lock()
                if let dragID = draggingWindowID,
                   let win = windows.first(where: { $0.id == dragID }) {
                    win.position += headPose.right * (delta.x * 1.4) + headPose.up * (-delta.y * 1.4)
                    win.faceHead(headPose.position)
                } else if let hover = activeHover,
                          let win = windows.first(where: { $0.id == hover.windowID }),
                          win.kind == .browser {
                    lock.unlock()
                    onWindowScroll?(win, delta)
                    continue
                }
                lock.unlock()

            case .twoHandResize(let scaleDelta):
                lock.lock()
                if let win = windows.first(where: { $0.isFocused }) ?? windows.last {
                    win.resize(by: scaleDelta)
                }
                lock.unlock()

            case .pinchEnded(_, let isShortClick):
                lock.lock()
                draggingWindowID = nil
                guard isShortClick, let hover = activeHover else {
                    lock.unlock()
                    continue
                }
                let all = windows + (isPalmMenuOpen && palmMenuWindow != nil ? [palmMenuWindow!] : [])
                guard let win = all.first(where: { $0.id == hover.windowID }) else {
                    lock.unlock()
                    continue
                }
                if win.isCloseButtonHit(uv: hover.uv) {
                    lock.unlock()
                    closeWindow(id: win.id)
                    continue
                }
                if win.kind == .menu {
                    let u = hover.uv.x
                    let target: WindowAppKind = u < 0.34 ? .browser : (u < 0.67 ? .clock : .settings)
                    isPalmMenuOpen = false
                    lock.unlock()
                    onMenuAction?(target)
                    continue
                }
                for w in windows { w.isFocused = false }
                win.isFocused = true
                let uv = hover.uv
                lock.unlock()
                onWindowClick?(win, uv)
            }
        }
    }
}
