import CoreGraphics
import Foundation
import Metal
import simd

public enum KeyboardAction: Sendable, Equatable {
    case text(String)
    case backspace
    case enter
}

/// 3D virtual keyboard rendered to MTLTexture; dispatches keys to the focused BrowserApp input field.
public final class VirtualKeyboard {
    public let window: Window3D
    public var onAction: ((KeyboardAction) -> Void)?

    private let rows: [[String]] = [
        ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
        ["a", "s", "d", "f", "g", "h", "j", "k", "l", "."],
        ["z", "x", "c", "v", "b", "n", "m", "/", "⌫", "⏎"],
        [" ", ".com", "https://"]
    ]

    public init(window: Window3D, device: MTLDevice) {
        self.window = window
        self.window.texture = TextureCanvas.makeTexture(device: device, width: 780, height: 300) { ctx, size in
            self.draw(ctx: ctx, size: size)
        }
    }

    public func handleClick(uv: SIMD2<Float>) {
        guard uv.y > 0.14 else { return }
        let bodyY = (uv.y - 0.14) / 0.86
        let rowIdx = min(max(Int(bodyY * Float(rows.count)), 0), rows.count - 1)
        let row = rows[rowIdx]
        let colIdx = min(max(Int(uv.x * Float(row.count)), 0), row.count - 1)
        let key = row[colIdx]

        switch key {
        case "⌫": onAction?(.backspace)
        case "⏎": onAction?(.enter)
        default: onAction?(.text(key))
        }
    }

    private func draw(ctx: CGContext, size: CGSize) {
        ctx.setFillColor(red: 0.06, green: 0.07, blue: 0.11, alpha: 0.96)
        ctx.fill(CGRect(origin: .zero, size: size))
        TextureCanvas.drawTitleBar(
            ctx: ctx,
            size: size,
            title: "Teclado 3D",
            accent: CGColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1)
        )

        let top = size.height * 0.15
        let areaH = size.height * 0.83
        let rowH = areaH / CGFloat(rows.count)

        for (r, row) in rows.enumerated() {
            let keyW = (size.width - 20) / CGFloat(row.count)
            let y = top + CGFloat(r) * rowH
            for (c, key) in row.enumerated() {
                let x = 10 + CGFloat(c) * keyW
                let rect = CGRect(x: x + 3, y: y + 3, width: keyW - 6, height: rowH - 6)
                ctx.setFillColor(red: 0.18, green: 0.21, blue: 0.29, alpha: 0.95)
                ctx.fill(rect)
                let display = key == " " ? "ESPACIO" : key.uppercased()
                TextureCanvas.drawText(
                    ctx: ctx,
                    text: display,
                    rect: CGRect(x: rect.minX, y: rect.minY + rect.height * 0.25, width: rect.width, height: rect.height * 0.6),
                    fontSize: display.count > 2 ? 17 : 22,
                    color: CGColor(red: 0.96, green: 0.98, blue: 1, alpha: 1),
                    alignment: .center
                )
            }
        }
    }
}
