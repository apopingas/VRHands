import CoreGraphics
import Foundation
import Metal
import simd
import UIKit
import WebKit

/// Hidden WKWebView rendered into a 3D window MTLTexture via non-overlapping takeSnapshot (10-15 fps, 5 fps under thermal pressure).
/// Note: cross-origin iframes do not respond to elementFromPoint/JS text insertion.
@MainActor
public final class BrowserApp {
    public let window: Window3D
    public let webView: WKWebView
    private let device: MTLDevice
    private var isCapturing = false
    private var lastCaptureTime: CFTimeInterval = 0
    private var targetFPS: Double = 12.0
    public var onRequestKeyboard: (() -> Void)?

    private let viewportWidth: CGFloat = 920
    private let viewportHeight: CGFloat = 600

    public init(window: Window3D, device: MTLDevice, initialURL: URL = URL(string: "https://duckduckgo.com")!) {
        self.window = window
        self.device = device

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: viewportWidth, height: viewportHeight), configuration: config)
        self.webView.isUserInteractionEnabled = false
        self.webView.load(URLRequest(url: initialURL))

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: Int(viewportWidth),
            height: Int(viewportHeight),
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        self.window.texture = device.makeTexture(descriptor: desc)
    }

    public func setTargetFPS(_ fps: Double) {
        targetFPS = max(1.0, min(15.0, fps))
    }

    public func navigate(to urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let url = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"),
           trimmed.contains(".") {
            webView.load(URLRequest(url: url))
        } else if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let searchURL = URL(string: "https://duckduckgo.com/?q=\(encoded)") {
            webView.load(URLRequest(url: searchURL))
        }
    }

    public func captureIfNeeded() {
        guard window.isFocused, !isCapturing else { return }
        let now = CACurrentMediaTime()
        let interval = 1.0 / max(targetFPS, 1.0)
        guard (now - lastCaptureTime) >= interval else { return }

        isCapturing = true
        lastCaptureTime = now

        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: viewportWidth, height: viewportHeight)
        config.snapshotWidth = NSNumber(value: Double(viewportWidth))

        webView.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self else { return }
            self.isCapturing = false
            guard let cgImage = image?.cgImage, let texture = self.window.texture else { return }
            self.upload(cgImage: cgImage, to: texture)
        }
    }

    public func handleClick(uv: SIMD2<Float>) {
        // Reserve top title bar strip for window move/close; remaining area maps to webView.
        guard uv.y > 0.12 else { return }
        let webY = (uv.y - 0.12) / 0.88
        let px = Double(uv.x) * Double(viewportWidth)
        let py = Double(webY) * Double(viewportHeight)

        let js = """
        (function() {
            var el = document.elementFromPoint(\(px), \(py));
            if (!el) return 'none';
            el.focus && el.focus();
            el.click && el.click();
            var tag = (el.tagName || '').toLowerCase();
            return (tag === 'input' || tag === 'textarea') ? 'input' : 'ok';
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            if let str = result as? String, str == "input" {
                self?.onRequestKeyboard?()
            }
        }
    }

    public func scroll(delta: SIMD2<Float>) {
        let dx = Double(-delta.x) * 900.0
        let dy = Double(-delta.y) * 900.0
        webView.evaluateJavaScript("window.scrollBy(\(dx), \(dy));", completionHandler: nil)
    }

    public func performKeyboardAction(_ action: KeyboardAction) {
        let js: String
        switch action {
        case .text(let s):
            let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            js = """
            (function() {
                var el = document.activeElement;
                if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA')) {
                    el.value += '\(escaped)';
                    el.dispatchEvent(new Event('input', { bubbles: true }));
                }
            })();
            """
        case .backspace:
            js = """
            (function() {
                var el = document.activeElement;
                if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA')) {
                    el.value = el.value.slice(0, -1);
                    el.dispatchEvent(new Event('input', { bubbles: true }));
                }
            })();
            """
        case .enter:
            js = """
            (function() {
                var el = document.activeElement;
                if (el && el.form) { el.form.submit(); }
            })();
            """
        }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func upload(cgImage: CGImage, to texture: MTLTexture) {
        let w = texture.width
        let h = texture.height
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return
        }

        // Draw title bar at top (12%) and web snapshot below (88%).
        let barH = CGFloat(h) * 0.12
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h) - barH))

        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        TextureCanvas.drawTitleBar(
            ctx: ctx,
            size: CGSize(width: w, height: h),
            title: "Navegador 3D (WKWebView)",
            accent: CGColor(red: 0.22, green: 0.56, blue: 0.98, alpha: 1)
        )
        ctx.restoreGState()

        let region = MTLRegionMake2D(0, 0, w, h)
        texture.replace(region: region, mipmapLevel: 0, withBytes: pixels, bytesPerRow: bytesPerRow)
    }
}
