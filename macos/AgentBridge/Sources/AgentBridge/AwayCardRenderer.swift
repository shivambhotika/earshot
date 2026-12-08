import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AppKit

// MARK: - Part K: Shareable "Away Card" (Nothing dot-matrix PNG, privacy by default)

public struct AwayCardStats: Equatable, Sendable {
    public let awayMinutes: Int
    public let tasksDone: Int
    public let safeStepsFromEars: Int
    public let riskyStepsOnScreen: Int
    public let projectName: String?
    public let includeProjectName: Bool

    public init(
        awayMinutes: Int,
        tasksDone: Int,
        safeStepsFromEars: Int,
        riskyStepsOnScreen: Int,
        projectName: String? = nil,
        includeProjectName: Bool = false
    ) {
        self.awayMinutes = max(1, awayMinutes)
        self.tasksDone = max(0, tasksDone)
        self.safeStepsFromEars = max(0, safeStepsFromEars)
        self.riskyStepsOnScreen = max(0, riskyStepsOnScreen)
        self.projectName = projectName
        self.includeProjectName = includeProjectName
    }

    /// Lines drawn onto the card. Strictly numbers-only unless `includeProjectName == true`.
    public func renderedLines() -> [String] {
        var lines: [String] = []
        lines.append("WALKED AWAY  \(awayMinutes) MIN")
        if includeProjectName, let proj = projectName?.trimmingCharacters(in: .whitespacesAndNewlines), !proj.isEmpty {
            lines.append("PROJECT  \(proj.uppercased().prefix(36))")
        }
        lines.append("\(tasksDone) \(tasksDone == 1 ? "TASK" : "TASKS") DONE")
        lines.append("\(safeStepsFromEars) SAFE \(safeStepsFromEars == 1 ? "STEP" : "STEPS") — APPROVED FROM MY EARS")
        lines.append("\(riskyStepsOnScreen) RISKY \(riskyStepsOnScreen == 1 ? "STEP" : "STEPS") — ON SCREEN")
        return lines
    }
}

public enum AwayCardAspect: Sendable {
    case landscape1200x675
    case square1080x1080

    public var size: CGSize {
        switch self {
        case .landscape1200x675: return CGSize(width: 1200, height: 675)
        case .square1080x1080: return CGSize(width: 1080, height: 1080)
        }
    }

    public var filenameSuffix: String {
        switch self {
        case .landscape1200x675: return "1200x675"
        case .square1080x1080: return "1080x1080"
        }
    }
}

public enum AwayCardRenderer {
    /// Renders a Nothing dot-matrix PNG (black, white, one Nothing Red `#D71921` dot).
    public static func renderPNGData(stats: AwayCardStats, aspect: AwayCardAspect = .landscape1200x675) -> Data? {
        let size = aspect.size
        let width = Int(size.width)
        let height = Int(size.height)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        // Flip coordinates so (0, 0) is top-left for clean NSAttributedString drawing
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        // 1. Pure OLED black background
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))

        // 2. Subtle Nothing dot-matrix grid border
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08))
        let step: CGFloat = 24
        var y: CGFloat = 24
        while y < size.height - 16 {
            var x: CGFloat = 24
            while x < size.width - 16 {
                if x < 56 || x > size.width - 56 || y < 56 || y > size.height - 56 {
                    ctx.fillEllipse(in: CGRect(x: x, y: y, width: 2, height: 2))
                }
                x += step
            }
            y += step
        }

        // 3. Outer crisp 1px border
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16))
        ctx.setLineWidth(1.5)
        ctx.stroke(CGRect(x: 40, y: 40, width: size.width - 80, height: size.height - 80))

        // 4. Typography (Doto if installed, else clean geometric monospace)
        let heroFont = NSFont(name: "Doto-SemiBold", size: aspect == .square1080x1080 ? 54 : 46)
            ?? NSFont.monospacedSystemFont(ofSize: aspect == .square1080x1080 ? 50 : 42, weight: .bold)
        let bodyFont = NSFont(name: "Doto-Regular", size: aspect == .square1080x1080 ? 34 : 30)
            ?? NSFont.monospacedSystemFont(ofSize: aspect == .square1080x1080 ? 30 : 26, weight: .medium)
        let footerFont = NSFont.monospacedSystemFont(ofSize: 22, weight: .semibold)

        let lines = stats.renderedLines()
        var cursorY: CGFloat = aspect == .square1080x1080 ? 180 : 120
        let leftX: CGFloat = 92

        for (idx, line) in lines.enumerated() {
            let isHero = (idx == 0)
            let color = isHero ? NSColor.white : NSColor(white: 0.88, alpha: 1.0)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: isHero ? heroFont : bodyFont,
                .foregroundColor: color,
                .kern: 1.4
            ]
            NSAttributedString(string: line, attributes: attrs).draw(at: CGPoint(x: leftX, y: cursorY))
            cursorY += isHero ? 84 : 62
        }

        // 5. Footer: One Nothing Red (#D71921) dot + EARSHOT + tryearshot.vercel.app
        let footerY = size.height - 110
        ctx.setFillColor(CGColor(srgbRed: 0.843, green: 0.098, blue: 0.129, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: leftX, y: footerY + 5, width: 16, height: 16))

        let brandAttrs: [NSAttributedString.Key: Any] = [
            .font: footerFont,
            .foregroundColor: NSColor.white,
            .kern: 2.0
        ]
        NSAttributedString(string: "EARSHOT", attributes: brandAttrs).draw(at: CGPoint(x: leftX + 28, y: footerY))

        let urlAttrs: [NSAttributedString.Key: Any] = [
            .font: footerFont,
            .foregroundColor: NSColor(white: 0.55, alpha: 1.0),
            .kern: 1.0
        ]
        let urlStr = NSAttributedString(string: "tryearshot.vercel.app", attributes: urlAttrs)
        let urlSize = urlStr.size()
        urlStr.draw(at: CGPoint(x: size.width - 92 - urlSize.width, y: footerY))

        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = ctx.makeImage() else { return nil }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    /// Saves both 1200x675 and 1080x1080 PNGs to `~/Downloads` and copies the 1200x675 PNG to the macOS clipboard.
    @discardableResult
    public static func exportToDownloadsAndClipboard(
        stats: AwayCardStats,
        downloadsDir: URL? = nil
    ) -> (landscapeURL: URL?, squareURL: URL?) {
        let dir = downloadsDir
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = df.string(from: Date())

        var landscapeURL: URL? = nil
        var squareURL: URL? = nil

        if let png = renderPNGData(stats: stats, aspect: .landscape1200x675) {
            let url = dir.appendingPathComponent("Earshot-Away-\(stamp)-1200x675.png")
            if (try? png.write(to: url, options: .atomic)) != nil {
                landscapeURL = url
            }
            if let img = NSImage(data: png) {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([img])
            }
        }
        if let pngSq = renderPNGData(stats: stats, aspect: .square1080x1080) {
            let url = dir.appendingPathComponent("Earshot-Away-\(stamp)-1080x1080.png")
            if (try? pngSq.write(to: url, options: .atomic)) != nil {
                squareURL = url
            }
        }
        return (landscapeURL, squareURL)
    }
}
