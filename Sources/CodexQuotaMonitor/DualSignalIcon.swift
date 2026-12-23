import AppKit

extension QuotaStatus {
    // 同一个动态颜色同时用于菜单栏、详情状态和差额。浅色背景使用较深的色值。
    var tint: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            switch self {
            case .surplus:
                return dark ? .systemGreen : NSColor(srgbRed: 0.04, green: 0.49, blue: 0.25, alpha: 1)
            case .expiring:
                return dark ? .systemOrange : NSColor(srgbRed: 0.72, green: 0.32, blue: 0.02, alpha: 1)
            case .onTrack, .unrated, .planEnded:
                return dark ? .systemBlue : NSColor(srgbRed: 0.03, green: 0.36, blue: 0.78, alpha: 1)
            case .overPlan:
                return dark ? .systemRed : NSColor(srgbRed: 0.78, green: 0.15, blue: 0.16, alpha: 1)
            case .loading, .unavailable:
                return .systemGray
            }
        }
    }
}

enum DualSignalIcon {
    // 两圈与理论进度刻线共用同一段 270° 圆弧。
    private static let center = CGPoint(x: 10, y: 7.75)
    private static let start = CGFloat.pi * 5 / 4
    private static let sweep = CGFloat.pi * 3 / 2

    @MainActor
    static func image(for display: QuotaDisplay) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.setLineCap(.round)
            context.setLineWidth(2)
            drawArc(in: context, radius: 8.5, remaining: display.actualRemaining, color: display.status.tint)
            let inner = display.fiveHourQuota?.actualRemaining ?? display.plannedRemaining
            drawArc(in: context, radius: 5, remaining: inner, color: .labelColor)
            if display.fiveHourQuota != nil, let planned = display.plannedRemaining {
                drawPlanTick(in: context, remaining: planned)
            }
            return true
        }
        // 模板图标会把两圈统一着色，需保留绘制时分别解析的前景色。
        image.isTemplate = false
        return image
    }

    private static func drawArc(in context: CGContext, radius: CGFloat, remaining: Double?, color: NSColor) {
        func stroke(fraction: CGFloat, alpha: CGFloat) {
            context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
            context.beginPath()
            context.addArc(center: center, radius: radius, startAngle: start,
                           endAngle: start - sweep * fraction, clockwise: true)
            context.strokePath()
        }

        stroke(fraction: 1, alpha: 0.28)
        guard let remaining, remaining > 0 else { return }
        stroke(fraction: min(1, CGFloat(remaining / 100)), alpha: 1)
    }

    private static func drawPlanTick(in context: CGContext, remaining: Double) {
        let angle = start - sweep * CGFloat(remaining / 100)
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: angle)
        context.setLineCap(.butt)
        // 留出内圈间隙，用反差描边让刻线在实色和半透明弧段上都可见。
        let tick = [CGPoint(x: 6.75, y: 0), CGPoint(x: 9.9, y: 0)]
        context.setStrokeColor(NSColor.controlBackgroundColor.cgColor)
        context.setLineWidth(2.5)
        context.strokeLineSegments(between: tick)
        context.setStrokeColor(NSColor.labelColor.cgColor)
        context.setLineWidth(1.25)
        context.strokeLineSegments(between: tick)
    }
}
