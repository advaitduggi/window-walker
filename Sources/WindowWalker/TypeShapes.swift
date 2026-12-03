import AppKit

/// Little vector shapes for the type effects (flames, waves, bolts, leaves ...), drawn in a w x h box with y pointing up.
enum FlairShape {
    static func flame(_ w: CGFloat, _ h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: w * 0.5, y: 0))
        p.addCurve(to: CGPoint(x: w * 0.55, y: h), control1: CGPoint(x: -w * 0.25, y: h * 0.3), control2: CGPoint(x: w * 0.85, y: h * 0.55))
        p.addCurve(to: CGPoint(x: w * 0.5, y: 0), control1: CGPoint(x: w * 1.3, y: h * 0.4), control2: CGPoint(x: w * 1.05, y: 0))
        p.closeSubpath(); return p
    }
    static func drop(_ w: CGFloat, _ h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: w * 0.5, y: h))
        p.addCurve(to: CGPoint(x: w * 0.5, y: 0), control1: CGPoint(x: w * 1.1, y: h * 0.45), control2: CGPoint(x: w * 0.95, y: 0))
        p.addCurve(to: CGPoint(x: w * 0.5, y: h), control1: CGPoint(x: w * 0.05, y: 0), control2: CGPoint(x: -w * 0.1, y: h * 0.45))
        p.closeSubpath(); return p
    }
    static func wave(_ w: CGFloat, _ amp: CGFloat, periods: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: amp))
        var x: CGFloat = 1
        while x <= w { p.addLine(to: CGPoint(x: x, y: amp + sin(x / w * periods * 2 * .pi) * amp)); x += 1 }
        return p
    }
    static func bolt(_ len: CGFloat, segments: Int = 5) -> CGPath {
        let p = CGMutablePath(); p.move(to: .zero)
        for i in 1...segments {
            let d = len * CGFloat(i) / CGFloat(segments)
            p.addLine(to: CGPoint(x: d, y: i == segments ? 0 : CGFloat.random(in: -5...5)))
        }
        return p
    }
    static func leaf(_ w: CGFloat, _ h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: h / 2))
        p.addCurve(to: CGPoint(x: w, y: h / 2), control1: CGPoint(x: w * 0.3, y: h * 1.15), control2: CGPoint(x: w * 0.7, y: h * 1.15))
        p.addCurve(to: CGPoint(x: 0, y: h / 2), control1: CGPoint(x: w * 0.7, y: -h * 0.15), control2: CGPoint(x: w * 0.3, y: -h * 0.15))
        p.closeSubpath(); return p
    }
    static func diamond(_ w: CGFloat, _ h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w, y: h / 2)); p.addLine(to: CGPoint(x: w / 2, y: h)); p.addLine(to: CGPoint(x: 0, y: h / 2))
        p.closeSubpath(); return p
    }
    /// A four-pointed sparkle.
    static func sparkle(_ s: CGFloat) -> CGPath {
        let p = CGMutablePath(), c = s / 2, k = s * 0.12
        p.move(to: CGPoint(x: c, y: s)); p.addLine(to: CGPoint(x: c + k, y: c + k)); p.addLine(to: CGPoint(x: s, y: c)); p.addLine(to: CGPoint(x: c + k, y: c - k))
        p.addLine(to: CGPoint(x: c, y: 0)); p.addLine(to: CGPoint(x: c - k, y: c - k)); p.addLine(to: CGPoint(x: 0, y: c)); p.addLine(to: CGPoint(x: c - k, y: c + k))
        p.closeSubpath(); return p
    }
    static func snowflake(_ s: CGFloat) -> CGPath {
        let p = CGMutablePath(), c = s / 2
        for i in 0..<3 {
            let a = CGFloat(i) * .pi / 3
            p.move(to: CGPoint(x: c + cos(a) * c, y: c + sin(a) * c)); p.addLine(to: CGPoint(x: c - cos(a) * c, y: c - sin(a) * c))
        }
        return p
    }
    static func shard(_ s: CGFloat) -> CGPath {
        let p = CGMutablePath(), c = s / 2
        let pts = (0..<5).map { i -> CGPoint in
            let a = CGFloat(i) / 5 * 2 * .pi + CGFloat.random(in: -0.3...0.3), r = c * CGFloat.random(in: 0.55...1)
            return CGPoint(x: c + cos(a) * r, y: c + sin(a) * r)
        }
        p.move(to: pts[0]); pts.dropFirst().forEach { p.addLine(to: $0) }; p.closeSubpath(); return p
    }
    /// A jagged impact star.
    static func burst(_ s: CGFloat, points: Int = 9) -> CGPath {
        let p = CGMutablePath(), c = s / 2
        for i in 0..<(points * 2) {
            let a = CGFloat(i) / CGFloat(points * 2) * 2 * .pi, r = i % 2 == 0 ? c : c * 0.45
            let pt = CGPoint(x: c + cos(a) * r, y: c + sin(a) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath(); return p
    }
    static func ghost(_ w: CGFloat, _ h: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: .zero); p.addLine(to: CGPoint(x: 0, y: h * 0.55))
        p.addCurve(to: CGPoint(x: w, y: h * 0.55), control1: CGPoint(x: 0, y: h * 1.25), control2: CGPoint(x: w, y: h * 1.25))
        p.addLine(to: CGPoint(x: w, y: 0))
        let step = w / 3
        for i in 0..<3 { p.addQuadCurve(to: CGPoint(x: w - step * CGFloat(i + 1), y: 0), control: CGPoint(x: w - step * (CGFloat(i) + 0.5), y: h * 0.28)) }
        p.closeSubpath(); return p
    }
    static func crescent(_ r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .pi / 2, endAngle: .pi * 1.5, clockwise: false)
        p.addQuadCurve(to: CGPoint(x: r, y: 2 * r), control: CGPoint(x: r * 1.15, y: r))
        p.closeSubpath(); return p
    }
    static func arc(_ w: CGFloat, _ h: CGFloat) -> CGPath {   // a wind streak
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: h * 0.5))
        p.addCurve(to: CGPoint(x: w, y: h * 0.5), control1: CGPoint(x: w * 0.3, y: h), control2: CGPoint(x: w * 0.6, y: 0))
        return p
    }
}
