import CoreGraphics
import Foundation
import Metal
import simd
import VRHandsCore

/// 3D interactive Settings panel for IPD, lens distortion (k1, k2), scale, center, and calibration.
public final class SettingsApp {
    public let window: Window3D
    private let settingsStore: StereoCameraSettingsStore
    public var onCalibrateStanding: (() -> Void)?
    public var onCalibrateSeated: (() -> Void)?
    public var onCalibrateHand40cm: (() -> Void)?

    private struct Row {
        let label: String
        let value: (StereoLensSettings) -> String
        let decrease: (inout StereoLensSettings) -> Void
        let increase: (inout StereoLensSettings) -> Void
    }

    private let rows: [Row] = [
        Row(
            label: "IPD (mm)",
            value: { String(format: "%.1f", $0.ipdMeters * 1000) },
            decrease: { $0.ipdMeters = max(0.050, $0.ipdMeters - 0.001) },
            increase: { $0.ipdMeters = min(0.075, $0.ipdMeters + 0.001) }
        ),
        Row(
            label: "Distorsión k1",
            value: { String(format: "%.2f", $0.k1) },
            decrease: { $0.k1 = max(-0.5, $0.k1 - 0.02) },
            increase: { $0.k1 = min(1.0, $0.k1 + 0.02) }
        ),
        Row(
            label: "Distorsión k2",
            value: { String(format: "%.2f", $0.k2) },
            decrease: { $0.k2 = max(-0.5, $0.k2 - 0.02) },
            increase: { $0.k2 = min(1.0, $0.k2 + 0.02) }
        ),
        Row(
            label: "Escala lente",
            value: { String(format: "%.2f", $0.lensScale) },
            decrease: { $0.lensScale = max(0.5, $0.lensScale - 0.02) },
            increase: { $0.lensScale = min(1.3, $0.lensScale + 0.02) }
        ),
        Row(
            label: "Centro X",
            value: { String(format: "%.2f", $0.lensCenterX) },
            decrease: { $0.lensCenterX = max(0.3, $0.lensCenterX - 0.01) },
            increase: { $0.lensCenterX = min(0.7, $0.lensCenterX + 0.01) }
        ),
        Row(
            label: "Resolución",
            value: { String(format: "%.0f%%", $0.internalResolutionScale * 100) },
            decrease: { $0.internalResolutionScale = max(0.5, $0.internalResolutionScale - 0.1) },
            increase: { $0.internalResolutionScale = min(1.0, $0.internalResolutionScale + 0.1) }
        )
    ]

    public init(window: Window3D, device: MTLDevice, settingsStore: StereoCameraSettingsStore) {
        self.window = window
        self.settingsStore = settingsStore
        self.window.texture = TextureCanvas.makeTexture(device: device, width: 660, height: 480) { ctx, size in
            self.draw(ctx: ctx, size: size, settings: settingsStore.get())
        }
    }

    public func redraw() {
        guard let texture = window.texture else { return }
        let s = settingsStore.get()
        TextureCanvas.update(texture: texture) { ctx, size in
            self.draw(ctx: ctx, size: size, settings: s)
        }
    }

    public func handleClick(uv: SIMD2<Float>) {
        // Content area starts below title bar (v > 0.12).
        guard uv.y > 0.14 else { return }
        let rowAreaTop: Float = 0.16
        let rowHeight: Float = 0.11
        let rowIndex = Int((uv.y - rowAreaTop) / rowHeight)

        if rowIndex >= 0 && rowIndex < rows.count {
            let row = rows[rowIndex]
            if uv.x >= 0.56 && uv.x < 0.72 {
                settingsStore.update { row.decrease(&$0) }
                redraw()
            } else if uv.x >= 0.84 {
                settingsStore.update { row.increase(&$0) }
                redraw()
            }
            return
        }

        // Bottom action buttons (v >= 0.84)
        if uv.y >= 0.84 {
            if uv.x < 0.33 {
                onCalibrateStanding?()
            } else if uv.x < 0.66 {
                onCalibrateHand40cm?()
            } else {
                settingsStore.reset()
                redraw()
            }
        }
    }

    private func draw(ctx: CGContext, size: CGSize, settings: StereoLensSettings) {
        ctx.setFillColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 0.95)
        ctx.fill(CGRect(origin: .zero, size: size))
        TextureCanvas.drawTitleBar(
            ctx: ctx,
            size: size,
            title: "Ajustes de Visor e IPD",
            accent: CGColor(red: 0.64, green: 0.42, blue: 0.95, alpha: 1)
        )

        let rowTop = size.height * 0.16
        let rowH = size.height * 0.11

        for (i, row) in rows.enumerated() {
            let y = rowTop + CGFloat(i) * rowH
            ctx.setFillColor(red: 0.12, green: 0.14, blue: 0.21, alpha: 0.9)
            ctx.fill(CGRect(x: 18, y: y + 4, width: size.width - 36, height: rowH - 8))

            TextureCanvas.drawText(
                ctx: ctx,
                text: row.label,
                rect: CGRect(x: 34, y: y + 14, width: size.width * 0.48, height: 32),
                fontSize: 22,
                color: CGColor(red: 0.92, green: 0.94, blue: 1, alpha: 1),
                alignment: .left
            )

            // [-] button
            let minusRect = CGRect(x: size.width * 0.56, y: y + 8, width: size.width * 0.14, height: rowH - 16)
            ctx.setFillColor(red: 0.28, green: 0.34, blue: 0.48, alpha: 1)
            ctx.fill(minusRect)
            TextureCanvas.drawText(ctx: ctx, text: "−", rect: CGRect(x: minusRect.minX, y: y + 12, width: minusRect.width, height: 32), fontSize: 26, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), alignment: .center)

            // Value
            TextureCanvas.drawText(
                ctx: ctx,
                text: row.value(settings),
                rect: CGRect(x: size.width * 0.70, y: y + 14, width: size.width * 0.14, height: 32),
                fontSize: 21,
                color: CGColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 1),
                alignment: .center
            )

            // [+] button
            let plusRect = CGRect(x: size.width * 0.84, y: y + 8, width: size.width * 0.13, height: rowH - 16)
            ctx.setFillColor(red: 0.28, green: 0.34, blue: 0.48, alpha: 1)
            ctx.fill(plusRect)
            TextureCanvas.drawText(ctx: ctx, text: "+", rect: CGRect(x: plusRect.minX, y: y + 12, width: plusRect.width, height: 32), fontSize: 26, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), alignment: .center)
        }

        // Bottom buttons
        let by = size.height * 0.85
        let bh = size.height * 0.12
        let bw = (size.width - 48) / 3
        let btns: [(String, CGColor)] = [
            ("Calib. Pie 3s", CGColor(red: 0.16, green: 0.56, blue: 0.62, alpha: 1)),
            ("Mano 40 cm", CGColor(red: 0.18, green: 0.46, blue: 0.88, alpha: 1)),
            ("Restablecer", CGColor(red: 0.72, green: 0.26, blue: 0.28, alpha: 1))
        ]
        for (idx, item) in btns.enumerated() {
            let bx = 18 + CGFloat(idx) * (bw + 6)
            ctx.setFillColor(item.1)
            ctx.fill(CGRect(x: bx, y: by, width: bw, height: bh))
            TextureCanvas.drawText(ctx: ctx, text: item.0, rect: CGRect(x: bx, y: by + 16, width: bw, height: 28), fontSize: 18, color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), alignment: .center)
        }
    }
}
