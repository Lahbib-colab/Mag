import Foundation
import CoreGraphics
import simd

/// Géométrie du recalage plan ↔ monde réel, sans ARKit : testée dans GitHub Actions (tools/ar-test).
/// Plan : x vers la droite, y vers le bas de l'écran, en unités. AR : mètres, sol dans le plan x/z, y vers le haut.
enum ARPlanMath {
    /// Place le plan dans le monde AR : rotation `theta` autour de la verticale, décalage `t` au sol, `scale` mètres par unité.
    struct Pose: Equatable {
        var theta: Float
        var t: SIMD2<Float>
        var scale: Float

        func toAR(_ p: CGPoint) -> SIMD2<Float> { rotate(SIMD2(Float(p.x), Float(p.y)) * scale, theta) + t }
        func toPlan(_ a: SIMD2<Float>) -> CGPoint {
            let v = rotate(a - t, -theta) / scale
            return CGPoint(x: CGFloat(v.x), y: CGFloat(v.y))
        }
        func matrix(floorY: Float) -> simd_float4x4 {
            let c = cos(theta) * scale, s = sin(theta) * scale
            return simd_float4x4(SIMD4(c, 0, -s, 0), SIMD4(0, scale, 0, 0), SIMD4(s, 0, c, 0), SIMD4(t.x, floorY, t.y, 1))
        }
    }

    static func rotate(_ v: SIMD2<Float>, _ a: Float) -> SIMD2<Float> { SIMD2(cos(a) * v.x + sin(a) * v.y, -sin(a) * v.x + cos(a) * v.y) }
    static func heading(_ v: SIMD2<Float>) -> Float { atan2(v.x, v.y) }
    static func wrap(_ a: Float) -> Float { atan2(sin(a), cos(a)) }

    /// Un point connu et une direction connue (point de départ, QR collé sur un rack).
    static func pose(plan p: CGPoint, planDir: SIMD2<Float>, ar: SIMD2<Float>, arDir: SIMD2<Float>, scale: Float) -> Pose {
        var q = Pose(theta: wrap(heading(arDir) - heading(planDir)), t: .zero, scale: scale)
        q.t = ar - q.toAR(p)
        return q
    }

    /// Deux points connus (les deux pieds d'un rack). Renvoie aussi les longueurs mesurée et attendue, en mètres.
    static func pose(planA: CGPoint, planB: CGPoint, arA: SIMD2<Float>, arB: SIMD2<Float>, scale: Float) -> (pose: Pose, measured: Float, expected: Float) {
        let d = SIMD2(Float(planB.x - planA.x), Float(planB.y - planA.y))
        let mid = CGPoint(x: (planA.x + planB.x) / 2, y: (planA.y + planB.y) / 2)
        return (pose(plan: mid, planDir: d, ar: (arA + arB) / 2, arDir: arB - arA, scale: scale), simd_length(arB - arA), simd_length(d) * scale)
    }

    /// Face d'un rack vue depuis l'allée où se trouve `toward`.
    struct RackFace {
        var front: CGPoint            // milieu de la face, au sol
        var normal: SIMD2<Float>      // du rack vers l'allée
        var right: SIMD2<Float>       // vers la droite pour qui regarde le rack
        var length: Float
        var leftFoot: CGPoint { shift(-length / 2) }
        var rightFoot: CGPoint { shift(length / 2) }
        private func shift(_ d: Float) -> CGPoint { CGPoint(x: front.x + CGFloat(right.x * d), y: front.y + CGFloat(right.y * d)) }
    }

    static func face(x: Double, y: Double, w: Double, h: Double, rot: Double, toward p: CGPoint) -> RackFace {
        let r = Float(rot) * .pi / 180
        let axisW = SIMD2<Float>(cos(r), sin(r)), axisH = SIMD2<Float>(-sin(r), cos(r))
        let c = SIMD2<Float>(Float(x + w / 2), Float(y + h / 2))
        var n = w >= h ? axisH : axisW
        if simd_dot(SIMD2(Float(p.x), Float(p.y)) - c, n) < 0 { n = -n }
        let f = c + n * Float(min(w, h)) / 2
        return RackFace(front: CGPoint(x: CGFloat(f.x), y: CGFloat(f.y)), normal: n, right: SIMD2(n.y, -n.x), length: Float(max(w, h)))
    }

    /// Tracé mesuré : position la plus proche et avancement, en unités du plan.
    struct Track {
        let points: [CGPoint]
        let starts: [Double]
        let total: Double

        init(_ p: [CGPoint]) {
            points = p
            var acc = 0.0, s: [Double] = []
            for i in p.indices { if i > 0 { acc += Double(hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)) }; s.append(acc) }
            starts = s; total = acc
        }

        func point(at d: Double) -> CGPoint {
            guard let first = points.first, points.count > 1 else { return points.first ?? .zero }
            if d <= 0 { return first }
            for i in 1..<points.count where d <= starts[i] {
                let k = CGFloat((d - starts[i - 1]) / max(0.0001, starts[i] - starts[i - 1])), a = points[i - 1], b = points[i]
                return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
            }
            return points[points.count - 1]
        }

        /// `near` évite de sauter sur une autre allée quand le tracé repasse à côté : un écart d'avancement coûte un peu de distance.
        func project(_ p: CGPoint, near: Double?) -> (along: Double, off: Double) {
            var best = (along: 0.0, off: Double.infinity), score = Double.infinity
            guard points.count > 1 else { return (0, points.first.map { Double(hypot($0.x - p.x, $0.y - p.y)) } ?? 0) }
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i], dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy
                let k = l2 > 0 ? min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2)) : 0
                let off = Double(hypot(a.x + dx * k - p.x, a.y + dy * k - p.y)), along = starts[i - 1] + Double(k) * (starts[i] - starts[i - 1])
                let s = off + (near.map { abs(along - $0) * 0.15 } ?? 0)
                if s < score { score = s; best = (along, off) }
            }
            return best
        }
    }
}
