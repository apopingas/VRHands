import CoreGraphics
import Foundation
import Metal
import simd

/// 3D Clock mini app rendered to MTLTexture using CoreGraphics + CoreText (updates once per second).
public final class ClockApp {
    public let window: Window3D
    private let device: MTLDevice
    private var lastSecondKey: String = ""
    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE, d MMM yyyy"
        return f
    }()

    public init(window: Window3D, device: MTLDevice) {
        self.window = window
        self.device = device
        self.window.texture = TextureCanvas.makeTexture(device: device, width: 520, height: 320) { ctx, size in
            Self.draw(ctx: ctx, size: size, time: "--:--:--", date: "", bodyState: "standing", thermal: "nominal")
        }
    }

    public func updateIfNeeded(bodyState: String, thermalState: String) {
        let now = Date()
        let timeStr = timeFormatter.string(from: now)
        let key = "\(timeStr)|\(bodyState)|\(thermalState)"
        guard key != lastSecondKey, let texture = window.texture else { return }
        lastSecondKey = key
        let dateStr = dateFormatter.string(from: now)
        TextureCanvas.update(texture: texture) { ctx, size in
            Self.draw(ctx: ctx, size: size, time: timeStr, date: dateStr, bodyState: bodyState, thermal: thermalState)
        }
    }

    private static func draw(
        ctx: CGContext,
        size: CGSize,
        time: String,
        date: String,
        bodyState: String,
        thermal: String
    ) {
        ctx.setFillColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 0.94)
        ctx.fill(CGRect(origin: .zero, size: size))
        TextureCanvas.drawTitleBar(
            ctx: ctx,
            size: size,
            title: "Reloj",
            accent: CGColor(red: 0.18, green: 0.82, blue: 0.58, alpha: 1)
        )
        TextureCanvas.drawText(
            ctx: ctx,
            text: time,
            rect: CGRect(x: 20, y: 78, width: size.width - 40, height: 110),
            fontSize: 82,
            color: CGColor(red: 0.92, green: 0.98, blue: 1.0, alpha: 1),
            alignment: .center
        )
        TextureCanvas.drawText(
            ctx: ctx,
            text: date.capitalized,
            rect: CGRect(x: 20, y: 185, width: size.width - 40, height: 42),
            fontSize: 28,
            color: CGColor(red: 0.65, green: 0.78, blue: 0.90, alpha: 1),
            alignment: .center
        )
        TextureCanvas.drawText(
            ctx: ctx,
            text: "Cuerpo: \(bodyState)  •  Térmico: \(thermal)",
            rect: CGRect(x: 20, y: 248, width: size.width - 40, height: 34),
            fontSize: 18,
            color: CGColor(red: 0.45, green: 0.88, blue: 0.68, alpha: 0.9),
            alignment: .center
        )
    }
}
