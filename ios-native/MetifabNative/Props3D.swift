import SceneKit
import UIKit

// MARK: - Objets réalistes : cartons, palette, transpalette, chariots, fûts
// Chaque modèle est dessiné à sa taille réelle (1 unité = 10 cm), puis mis à l'échelle de l'élément du plan.

/// Textures générées une seule fois (bois, carton, impressions).
enum PropTex {
    private static var cache: [String: UIImage] = [:]
    private static func make(_ key: String, _ w: CGFloat, _ h: CGFloat, _ draw: @escaping (CGContext, CGFloat, CGFloat) -> Void) -> UIImage {
        if let i = cache[key] { return i }
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let i = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { draw($0.cgContext, w, h) }
        cache[key] = i
        return i
    }
    /// Suite pseudo-aléatoire reproductible.
    private static func rnd(_ s: inout UInt64) -> CGFloat {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((s >> 33) % 10000) / 10000
    }

    /// Planche : veines dans la longueur, nœuds et grisaille.
    static func wood(_ v: Int, warm: Bool = false) -> UIImage {
        make("wood\(v)\(warm)", 512, 128) { g, w, h in
            var s = UInt64(v * 7919 + 17)
            let k: CGFloat = 0.92 + CGFloat(v % 4) * 0.05
            let base = warm ? UIColor(red: 0.66 * k, green: 0.47 * k, blue: 0.29 * k, alpha: 1) : UIColor(red: 0.76 * k, green: 0.62 * k, blue: 0.43 * k, alpha: 1)
            base.setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for _ in 0..<70 {
                let y = rnd(&s) * h, a = 0.05 + rnd(&s) * 0.16, amp = rnd(&s) * 5
                UIColor(red: 0.34, green: 0.22, blue: 0.11, alpha: a).setStroke()
                g.setLineWidth(0.6 + rnd(&s) * 1.8)
                g.move(to: CGPoint(x: 0, y: y))
                g.addCurve(to: CGPoint(x: w, y: y + amp), control1: CGPoint(x: w * 0.3, y: y - amp), control2: CGPoint(x: w * 0.65, y: y + amp * 2))
                g.strokePath()
            }
            for _ in 0..<(1 + v % 2) {
                let c = CGPoint(x: rnd(&s) * w, y: h * (0.25 + rnd(&s) * 0.5))
                for r in stride(from: CGFloat(13), to: 2, by: -3) {
                    UIColor(red: 0.30, green: 0.18, blue: 0.09, alpha: 0.22).setFill()
                    g.fillEllipse(in: CGRect(x: c.x - r * 1.7, y: c.y - r * 0.7, width: r * 3.4, height: r * 1.4))
                }
            }
            for _ in 0..<5 {     // traces d'usure
                UIColor(white: 0.25, alpha: 0.05).setFill()
                g.fill(CGRect(x: rnd(&s) * w, y: rnd(&s) * h, width: 40 + rnd(&s) * 90, height: 6 + rnd(&s) * 16))
            }
        }
    }

    private static func kraft(_ g: CGContext, _ w: CGFloat, _ h: CGFloat, _ tone: CGFloat, _ seed: UInt64) {
        var s = seed
        UIColor(red: 0.745 * tone, green: 0.575 * tone, blue: 0.385 * tone, alpha: 1).setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for x in stride(from: CGFloat(0), to: w, by: 7) {      // cannelures à peine visibles
            UIColor(white: 0, alpha: 0.022).setFill(); g.fill(CGRect(x: x, y: 0, width: 3, height: h))
        }
        for _ in 0..<500 {                                      // fibres du papier
            let dark = rnd(&s) > 0.5
            UIColor(white: dark ? 0.15 : 1, alpha: 0.07).setFill()
            g.fill(CGRect(x: rnd(&s) * w, y: rnd(&s) * h, width: 1 + rnd(&s) * 5, height: 1))
        }
        let edge = UIColor(red: 0.42, green: 0.29, blue: 0.16, alpha: 0.28)
        edge.setStroke(); g.setLineWidth(5); g.stroke(CGRect(x: 0, y: 0, width: w, height: h))
    }
    private static let tape = UIColor(red: 0.80, green: 0.66, blue: 0.44, alpha: 0.92)
    private static let ink = UIColor(red: 0.22, green: 0.15, blue: 0.09, alpha: 0.82)

    private static func symbol(_ name: String, _ r: CGRect) {
        let c = UIImage.SymbolConfiguration(pointSize: r.height, weight: .semibold)
        guard let i = UIImage(systemName: name, withConfiguration: c)?.withTintColor(ink, renderingMode: .alwaysOriginal) else { return }
        let k = min(r.width / i.size.width, r.height / i.size.height), z = CGSize(width: i.size.width * k, height: i.size.height * k)
        i.draw(in: CGRect(x: r.midX - z.width / 2, y: r.midY - z.height / 2, width: z.width, height: z.height))
    }

    enum Face: String { case front, side, top, plain }
    static func carton(_ face: Face, aspect: CGFloat, tone v: Int) -> UIImage {
        let a = (min(4, max(0.25, aspect)) * 4).rounded() / 4
        let w: CGFloat = a >= 1 ? 384 : (384 * a).rounded(), h: CGFloat = a >= 1 ? (384 / a).rounded() : 384
        return make("carton\(face.rawValue)\(a)\(v)", w, h) { g, w, h in
            kraft(g, w, h, 0.93 + CGFloat(v % 3) * 0.05, UInt64(v * 131 + 7))
            let u = min(w, h)
            switch face {
            case .top:
                UIColor(red: 0.35, green: 0.24, blue: 0.13, alpha: 0.7).setFill(); g.fill(CGRect(x: 0, y: h / 2 - 1.5, width: w, height: 3))
                tape.setFill(); g.fill(CGRect(x: 0, y: h / 2 - u * 0.075, width: w, height: u * 0.15))
                UIColor(white: 1, alpha: 0.16).setFill(); g.fill(CGRect(x: 0, y: h / 2 - u * 0.06, width: w, height: u * 0.03))
            case .front:
                // étiquette d'expédition
                let l = CGRect(x: w * 0.07, y: h * 0.14, width: min(w * 0.42, u * 0.62), height: u * 0.44)
                UIColor(white: 0.96, alpha: 1).setFill(); g.fill(l)
                UIColor(white: 0.1, alpha: 0.9).setFill()
                var s = UInt64(v + 3), x = l.minX + l.width * 0.08
                while x < l.maxX - l.width * 0.1 {
                    let b = 1.5 + rnd(&s) * 4
                    g.fill(CGRect(x: x, y: l.minY + l.height * 0.5, width: b, height: l.height * 0.38)); x += b + 1.5 + rnd(&s) * 4
                }
                for i in 0..<3 { g.fill(CGRect(x: l.minX + l.width * 0.08, y: l.minY + l.height * (0.1 + CGFloat(i) * 0.12), width: l.width * (0.75 - CGFloat(i) * 0.17), height: l.height * 0.05)) }
                let q = u * 0.2, y = h - q - u * 0.1
                for (i, n) in ["arrow.up", "wineglass", "umbrella"].enumerated() where w - CGFloat(i + 1) * q * 1.25 > w * 0.1 {
                    let r = CGRect(x: w - CGFloat(i + 1) * q * 1.25 - u * 0.04, y: y, width: q, height: q)
                    ink.setStroke(); g.setLineWidth(2.5); g.stroke(r)
                    symbol(n, r.insetBy(dx: q * 0.18, dy: q * 0.16))
                }
            case .side:
                tape.setFill(); g.fill(CGRect(x: w / 2 - u * 0.075, y: 0, width: u * 0.15, height: h * 0.2))
                let q = u * 0.24
                symbol("arrow.up", CGRect(x: w / 2 - q * 1.05, y: h * 0.45, width: q, height: q)); symbol("arrow.up", CGRect(x: w / 2 + q * 0.05, y: h * 0.45, width: q, height: q))
                ink.setFill(); g.fill(CGRect(x: w / 2 - q, y: h * 0.45 + q * 1.12, width: q * 2, height: 4))
            case .plain: break
            }
        }
    }
}

extension SceneBuilder {
    // MARK: Outils de forme
    private func tex(_ i: UIImage, rough: CGFloat, metal: CGFloat = 0) -> SCNMaterial {
        let m = pbr(.white, metal: metal, rough: rough)
        m.diffuse.contents = i; m.diffuse.mipFilter = .linear; m.diffuse.maxAnisotropy = 8
        return m
    }
    func woodMat(_ v: Int, warm: Bool = false) -> SCNMaterial { tex(PropTex.wood(v, warm: warm), rough: warm ? 0.5 : 0.86) }

    /// Tube entre deux points.
    @discardableResult private func rod(_ a: SCNVector3, _ b: SCNVector3, _ r: CGFloat, _ m: SCNMaterial, to p: SCNNode) -> SCNNode {
        let va = SIMD3<Float>(a.x, a.y, a.z), vb = SIMD3<Float>(b.x, b.y, b.z)
        let d = vb - va, len = simd_length(d)
        let g = SCNCapsule(capRadius: r, height: CGFloat(len) + 2 * r)      // bouts ronds : les coudes se raccordent
        g.radialSegmentCount = 14; g.capSegmentCount = 5; g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdPosition = (va + vb) / 2
        if len > 0 { n.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: d / len) }
        p.addChildNode(n)
        return n
    }
    private func tube(_ pts: [SCNVector3], _ r: CGFloat, _ m: SCNMaterial, to p: SCNNode) {
        for i in 1..<pts.count { rod(pts[i - 1], pts[i], r, m, to: p) }
    }
    /// Profil de côté (x du tracé = z du modèle, y = hauteur) extrudé sur la largeur.
    private func side(_ path: UIBezierPath, width: CGFloat, chamfer: CGFloat, _ m: SCNMaterial) -> SCNNode {
        path.flatness = 0.05
        let g = SCNShape(path: path, extrusionDepth: max(0.05, width - 2 * chamfer)); g.chamferRadius = chamfer; g.materials = [m]
        let n = SCNNode(geometry: g); n.eulerAngles = v3(0, -.pi / 2, 0)
        return n
    }
    /// Profil vu de dessus (y du tracé = z du modèle) extrudé en épaisseur.
    private func plate(_ path: UIBezierPath, thick: CGFloat, chamfer: CGFloat, _ m: SCNMaterial) -> SCNNode {
        path.flatness = 0.03
        let g = SCNShape(path: path, extrusionDepth: max(0.03, thick - 2 * chamfer)); g.chamferRadius = chamfer; g.materials = [m]
        let n = SCNNode(geometry: g); n.eulerAngles = v3(.pi / 2, 0, 0)
        return n
    }
    /// Roue : bandage, jante en retrait et moyeu.
    private func wheel(_ r: CGFloat, _ w: CGFloat, tyre: SCNMaterial, rim: SCNMaterial, bolts: Bool = false) -> SCNNode {
        let n = SCNNode()
        let inner = r * 0.58
        let t = SCNTube(innerRadius: inner, outerRadius: r * 0.96, height: w); t.radialSegmentCount = 32; t.materials = [tyre]
        n.addChildNode(SCNNode(geometry: t))
        let hole = SCNNode(geometry: SCNTube(innerRadius: inner, outerRadius: r, height: w * 0.72)); hole.geometry?.materials = [tyre]
        n.addChildNode(hole)
        n.addChildNode(cylN(inner, w * 0.6, rim))
        n.addChildNode(cylN(r * 0.2, w * 0.86, rim))
        if bolts { for i in 0..<6 {
            let a = CGFloat(i) * .pi / 3
            put(cylN(r * 0.05, w * 0.7, tyre), cos(a) * r * 0.38, 0, sin(a) * r * 0.38, to: n)
        } }
        n.eulerAngles = v3(0, 0, .pi / 2)
        return n
    }
    /// Repère local aux dimensions nominales, ajusté à la taille de l'élément.
    private func scaled(_ c: SCNNode, _ zw: CGFloat, _ H: CGFloat, _ zh: CGFloat, nominal: (w: CGFloat, h: CGFloat, d: CGFloat)) -> SCNNode {
        let n = SCNNode(); n.scale = v3(zw / nominal.w, H / nominal.h, zh / nominal.d); c.addChildNode(n)
        return n
    }

    // MARK: Cartons
    private func cartonGeometry(_ w: CGFloat, _ h: CGFloat, _ d: CGFloat, tone: Int, printed: Bool = true) -> SCNBox {
        let g = SCNBox(width: w, height: h, length: d, chamferRadius: 0)
        let front = tex(PropTex.carton(printed ? .front : .plain, aspect: w / h, tone: tone), rough: 0.88)
        let back = tex(PropTex.carton(.plain, aspect: w / h, tone: tone), rough: 0.88)
        let sd = tex(PropTex.carton(printed ? .side : .plain, aspect: d / h, tone: tone), rough: 0.88)
        let top = tex(PropTex.carton(.top, aspect: w / d, tone: tone), rough: 0.82)
        g.materials = [front, sd, back, sd, top, back]
        return g
    }

    func cartonBox(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat, tone: Int = 1) {
        put(SCNNode(geometry: cartonGeometry(zw, H, zh, tone: tone)), 0, H / 2, 0, to: c)
    }

    /// Carton ouvert, rabats écartés.
    func cartonOpen(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let t: CGFloat = 0.1
        let f = tex(PropTex.carton(.front, aspect: zw / H, tone: 1), rough: 0.88), p = tex(PropTex.carton(.plain, aspect: 1, tone: 1), rough: 0.9)
        put(box(zw, t, zh, p, chamfer: 0), 0, t / 2, 0, to: c)
        let fr = box(zw, H, t, p, chamfer: 0); fr.geometry?.materials = [f, p, p, p, p, p]
        put(fr, 0, H / 2, zh / 2 - t / 2, to: c)
        put(box(zw, H, t, p, chamfer: 0), 0, H / 2, -zh / 2 + t / 2, to: c)
        for sx in [-1, 1] as [CGFloat] {
            put(box(t, H, zh - 2 * t, p, chamfer: 0), sx * (zw / 2 - t / 2), H / 2, 0, to: c)
            let hinge = SCNNode(); hinge.position = v3(sx * (zw / 2 - t / 2), H, 0); hinge.eulerAngles = v3(0, 0, -sx * 0.45)
            put(box(zw * 0.42, t, zh * 0.98, p, chamfer: 0), sx * zw * 0.21, 0, 0, to: hinge); c.addChildNode(hinge)
        }
        for sz in [-1, 1] as [CGFloat] {
            let hinge = SCNNode(); hinge.position = v3(0, H, sz * (zh / 2 - t / 2)); hinge.eulerAngles = v3(sz * 0.75, 0, 0)
            put(box(zw * 0.98, t, zh * 0.42, p, chamfer: 0), 0, 0, sz * zh * 0.21, to: hinge); c.addChildNode(hinge)
        }
        let paper = pbr(UIColor(red: 0.86, green: 0.80, blue: 0.68, alpha: 1), rough: 0.95)     // papier de calage
        for i in 0..<5 {
            let s = SCNSphere(radius: min(zw, zh) * 0.17); s.segmentCount = 7; s.materials = [paper]
            let n = SCNNode(geometry: s); n.scale = v3(1.2, 0.6, 1)
            put(n, (CGFloat(i) - 2) * zw * 0.17, H * 0.72, (i % 2 == 0 ? 1 : -1) * zh * 0.16, to: c)
        }
    }

    /// Couches de cartons identiques, légèrement décalés comme dans la réalité.
    func cartonLayers(_ c: SCNNode, _ w: CGFloat, _ d: CGFloat, from y0: CGFloat, height H: CGFloat, jitter: CGFloat, ragged: Bool) {
        let nx = min(6, max(1, Int((w / 4).rounded()))), nz = min(6, max(1, Int((d / 4).rounded()))), ny = min(7, max(1, Int((H / 3.2).rounded())))
        let cw = w / CGFloat(nx), cd = d / CGFloat(nz), ch = H / CGFloat(ny)
        let geos = (0..<3).map { cartonGeometry(cw - 0.08, ch - 0.02, cd - 0.08, tone: $0, printed: $0 != 2) }
        for y in 0..<ny { for x in 0..<nx { for z in 0..<nz {
            if ragged, y == ny - 1, ny > 1, nx * nz > 1, (x + z) % 2 == 1 { continue }       // dernière couche entamée
            let k = x * 7 + z * 13 + y * 29
            let n = SCNNode(geometry: geos[k % 3])
            n.eulerAngles = v3(0, (z == 0 && nz > 1 ? .pi : 0) + (CGFloat(k % 5) - 2) * jitter * 0.02, 0)
            put(n, -w / 2 + cw * (CGFloat(x) + 0.5) + (CGFloat(k % 3) - 1) * jitter * 0.05, y0 + ch * (CGFloat(y) + 0.5), -d / 2 + cd * (CGFloat(z) + 0.5), to: c)
        } } }
    }

    /// Palette de cartons filmée, avec cornières.
    func palletLoad(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        euroPallet(c, zw, zh)
        let y0: CGFloat = 1.44, h = max(2, H - y0), w = zw - 0.3, d = zh - 0.3
        cartonLayers(c, w, d, from: y0, height: h, jitter: 0, ragged: false)
        let corner = pbr(UIColor(red: 0.80, green: 0.68, blue: 0.50, alpha: 1), rough: 0.8)
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] {
            put(box(0.5, h, 0.08, corner, chamfer: 0), sx * (w / 2 - 0.2), y0 + h / 2, sz * (d / 2 + 0.03), to: c)
            put(box(0.08, h, 0.5, corner, chamfer: 0), sx * (w / 2 + 0.03), y0 + h / 2, sz * (d / 2 - 0.2), to: c)
        }
        let film = pbr(UIColor(red: 0.88, green: 0.94, blue: 1, alpha: 1), metal: 0, rough: 0.12, alpha: 0.13)
        let f = box(w + 0.2, h + 0.06, d + 0.2, film, chamfer: 0.12); f.castsShadow = false; f.renderingOrder = 5
        put(f, 0, y0 + h / 2, 0, to: c)
    }

    // MARK: Palette Europe 1200 × 800 × 144
    func euroPallet(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat) {
        let root = SCNNode(); c.addChildNode(root)
        var L = zw, W = zh
        if zh > zw { L = zh; W = zw; root.eulerAngles = v3(0, .pi / 2, 0) }
        root.scale = v3(L / 12, 1, W / 8)
        let ms = (0..<4).map { woodMat($0) }
        let nail = pbr(UIColor(white: 0.35, alpha: 1), metal: 0.8, rough: 0.5)
        let tops: [(CGFloat, CGFloat)] = [(-3.27, 1.45), (-1.62, 1.0), (0, 1.45), (1.62, 1.0), (3.27, 1.45)]     // planches de dessus
        for (i, t) in tops.enumerated() { put(box(12, 0.22, t.1, ms[i % 4], chamfer: 0.03), 0, 1.33, t.0, to: root) }
        for (i, x) in ([-5.27, 0, 5.27] as [CGFloat]).enumerated() {
            let n = box(8, 0.22, 1.45, ms[(i + 1) % 4], chamfer: 0.03); n.eulerAngles = v3(0, .pi / 2, 0); put(n, x, 1.11, 0, to: root)      // traverses
            for (j, z) in ([-3.5, 0, 3.5] as [CGFloat]).enumerated() {
                put(box(1.45, 0.78, j == 1 ? 1.45 : 1.0, ms[(i + j) % 4], chamfer: 0.04), x, 0.61, z, to: root)                           // dés
                for sx in [-0.4, 0.4] as [CGFloat] { put(cylN(0.06, 0.02, nail), x + sx, 1.445, j == 1 ? 0 : z * 0.95, to: root) }
            }
        }
        for (i, b) in ([(-3.5, 1.0), (0, 1.45), (3.5, 1.0)] as [(CGFloat, CGFloat)]).enumerated() { put(box(12, 0.22, b.1, ms[(i + 2) % 4], chamfer: 0.03), 0, 0.11, b.0, to: root) }
    }

    // MARK: Transpalette manuel (fourches vers +Z)
    func palletTruck(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (6, 12, 12))
        let red = pbr(UIColor(red: 0.80, green: 0.10, blue: 0.07, alpha: 1), metal: 0.25, rough: 0.32)
        let chrome = pbr(UIColor(white: 0.85, alpha: 1), metal: 1, rough: 0.14)
        let black = pbr(UIColor(white: 0.05, alpha: 1), metal: 0, rough: 0.55)
        let steel = pbr(UIColor(white: 0.45, alpha: 1), metal: 0.85, rough: 0.35)
        let nylon = pbr(UIColor(red: 0.90, green: 0.84, blue: 0.68, alpha: 1), metal: 0, rough: 0.45)
        for sx in [-1, 1] as [CGFloat] {
            // fourche : tôle pliée, pointe effilée et arrondie
            let p = UIBezierPath()
            p.move(to: CGPoint(x: -0.8, y: -2.9)); p.addLine(to: CGPoint(x: -0.8, y: 4.9))
            p.addCurve(to: CGPoint(x: 0.8, y: 4.9), controlPoint1: CGPoint(x: -0.62, y: 6.3), controlPoint2: CGPoint(x: 0.62, y: 6.3))
            p.addLine(to: CGPoint(x: 0.8, y: -2.9)); p.close()
            put(plate(p, thick: 0.16, chamfer: 0.05, red), sx * 1.9, 0.86, 0, to: n)
            for e in [-0.74, 0.74] as [CGFloat] { put(box(0.1, 0.42, 7.6, red, chamfer: 0.03), sx * 1.9 + e, 0.62, 1.0, to: n) }
            for z in [3.7, 4.55] as [CGFloat] {      // galets tandem
                let g = cylN(0.4, 1.0, nylon); g.eulerAngles = v3(0, 0, .pi / 2); put(g, sx * 1.9, 0.4, z, to: n)
                let ax = cylN(0.09, 1.3, steel); ax.eulerAngles = v3(0, 0, .pi / 2); put(ax, sx * 1.9, 0.4, z, to: n)
            }
            put(box(0.16, 0.2, 5.6, steel, chamfer: 0.03), sx * 1.9, 0.52, 0.4, to: n)        // bielle de levage
            // gousset entre la fourche et le tablier
            let q = UIBezierPath(); q.move(to: CGPoint(x: -3.1, y: 0.8)); q.addLine(to: CGPoint(x: -1.2, y: 0.8)); q.addLine(to: CGPoint(x: -2.7, y: 3.0)); q.addLine(to: CGPoint(x: -3.1, y: 3.0)); q.close()
            put(side(q, width: 0.18, chamfer: 0.03, red), sx * 2.55, 0, 0, to: n)
        }
        put(box(5.4, 2.4, 0.35, red, chamfer: 0.14), 0, 2.0, -3.0, to: n)
        put(box(2.6, 0.5, 1.8, red, chamfer: 0.15), 0, 3.1, -3.7, to: n)
        // pompe hydraulique
        put(cylN(0.75, 2.0, black), 0, 2.4, -4.2, to: n); put(cylN(0.36, 1.4, chrome), 0, 3.7, -4.2, to: n)
        put(cylN(0.5, 0.35, steel), 0, 4.35, -4.2, to: n)
        let pump = cylN(0.22, 1.1, chrome); pump.eulerAngles = v3(0.5, 0, 0); put(pump, 0.55, 3.0, -4.8, to: n)
        // roues directrices jumelées
        for sx in [-1, 1] as [CGFloat] { put(wheel(1.0, 0.5, tyre: black, rim: steel), sx * 0.62, 1.0, -4.3, to: n) }
        let ax = cylN(0.16, 1.9, chrome); ax.eulerAngles = v3(0, 0, .pi / 2); put(ax, 0, 1.0, -4.3, to: n)
        // timon et poignée fermée
        let base = v3(0, 3.6, -4.5), neck = v3(0, 9.7, -5.35)
        put(box(1.3, 0.7, 0.8, black, chamfer: 0.15), 0, 3.6, -4.6, to: n)
        rod(base, neck, 0.27, red, to: n)
        tube([neck, v3(-1.05, 10.5, -5.46), v3(-1.0, 11.6, -5.61), v3(-0.6, 11.85, -5.65), v3(0.6, 11.85, -5.65), v3(1.0, 11.6, -5.61), v3(1.05, 10.5, -5.46), neck], 0.17, black, to: n)
        rod(v3(0, 10.2, -5.3), v3(0.5, 11.25, -5.3), 0.09, chrome, to: n)      // levier de descente
        put(box(0.62, 1.5, 0.05, pbr(UIColor(red: 1, green: 0.80, blue: 0.08, alpha: 1), rough: 0.5), chamfer: 0.02), 0, 2.2, -2.8, to: n)
    }

    // MARK: Chariot élévateur (fourches vers +Z)
    func liftTruck(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (11, 21, 25))
        let paint = pbr(UIColor(red: 0.96, green: 0.50, blue: 0.04, alpha: 1), metal: 0.15, rough: 0.3)
        let grey = pbr(UIColor(red: 0.17, green: 0.18, blue: 0.20, alpha: 1), metal: 0.3, rough: 0.45)
        let black = pbr(UIColor(white: 0.045, alpha: 1), metal: 0, rough: 0.7)
        let tyre = pbr(UIColor(white: 0.06, alpha: 1), metal: 0, rough: 0.92)
        let steel = pbr(UIColor(white: 0.36, alpha: 1), metal: 0.85, rough: 0.38)
        let chrome = pbr(UIColor(white: 0.85, alpha: 1), metal: 1, rough: 0.14)
        let rim = pbr(UIColor(white: 0.82, alpha: 1), metal: 0.5, rough: 0.35)

        // contrepoids arrondi
        let cw = UIBezierPath()
        cw.move(to: CGPoint(x: -5.6, y: 3.2)); cw.addLine(to: CGPoint(x: -6.0, y: 9.7)); cw.addLine(to: CGPoint(x: -10.2, y: 9.5))
        cw.addCurve(to: CGPoint(x: -12.2, y: 6.6), controlPoint1: CGPoint(x: -11.6, y: 9.3), controlPoint2: CGPoint(x: -12.1, y: 8.4))
        cw.addLine(to: CGPoint(x: -12.0, y: 2.2)); cw.addLine(to: CGPoint(x: -11.0, y: 1.6))
        cw.addCurve(to: CGPoint(x: -5.6, y: 3.2), controlPoint1: CGPoint(x: -10.8, y: 5.6), controlPoint2: CGPoint(x: -6.0, y: 5.6)); cw.close()
        put(side(cw, width: 9.6, chamfer: 0.55, grey), 0, 0, 0, to: n)
        put(box(6.6, 1.7, 0.1, black, chamfer: 0.02), 0, 5.4, -12.18, to: n)                 // grille
        for i in 0..<5 { put(box(6.2, 0.12, 0.1, steel, chamfer: 0.02), 0, 4.75 + CGFloat(i) * 0.33, -12.24, to: n) }
        // châssis, capot et marchepied
        let body = UIBezierPath()
        body.move(to: CGPoint(x: -6.3, y: 2.0)); body.addLine(to: CGPoint(x: -6.4, y: 8.9))
        body.addCurve(to: CGPoint(x: -5.6, y: 9.5), controlPoint1: CGPoint(x: -6.4, y: 9.3), controlPoint2: CGPoint(x: -6.1, y: 9.5))
        body.addLine(to: CGPoint(x: -1.6, y: 9.3))
        body.addCurve(to: CGPoint(x: -0.8, y: 8.3), controlPoint1: CGPoint(x: -1.1, y: 9.2), controlPoint2: CGPoint(x: -0.8, y: 8.9))
        body.addLine(to: CGPoint(x: -0.6, y: 4.2)); body.addLine(to: CGPoint(x: 2.0, y: 4.2)); body.addLine(to: CGPoint(x: 2.7, y: 9.2)); body.addLine(to: CGPoint(x: 3.7, y: 9.2))
        body.addLine(to: CGPoint(x: 3.9, y: 2.0)); body.close()
        put(side(body, width: 7.6, chamfer: 0.3, paint), 0, 0, 0, to: n)
        for sx in [-1, 1] as [CGFloat] {
            put(box(1.5, 0.35, 3.0, black, chamfer: 0.1), sx * 4.2, 2.9, -2.4, to: n)          // marchepied
            let ar = UIBezierPath(arcCenter: CGPoint(x: 1.7, y: 2.9), radius: 3.35, startAngle: 0.1, endAngle: .pi - 0.1, clockwise: true)
            ar.addArc(withCenter: CGPoint(x: 1.7, y: 2.9), radius: 3.0, startAngle: .pi - 0.1, endAngle: 0.1, clockwise: false); ar.close()
            put(side(ar, width: 2.0, chamfer: 0.06, paint), sx * 4.5, 0, 0, to: n)            // garde-boue
            put(wheel(2.85, 1.9, tyre: tyre, rim: rim, bolts: true), sx * 4.5, 2.85, 1.7, to: n)
            put(wheel(2.2, 1.6, tyre: tyre, rim: rim, bolts: true), sx * 4.4, 2.2, -8.4, to: n)
        }
        // siège, volant, leviers
        put(box(4.4, 0.9, 3.9, black, chamfer: 0.4), 0, 9.9, -3.4, to: n)
        let back = box(4.2, 4.8, 0.9, black, chamfer: 0.42); back.eulerAngles = v3(-0.16, 0, 0); put(back, 0, 12.3, -5.3, to: n)
        for sx in [-1, 1] as [CGFloat] { put(box(0.5, 0.4, 2.8, black, chamfer: 0.18), sx * 2.4, 11.5, -3.9, to: n) }
        rod(v3(0, 8.8, 2.7), v3(0, 11.7, 1.0), 0.24, black, to: n)
        let ring = SCNTorus(ringRadius: 1.45, pipeRadius: 0.17); ring.materials = [black]
        let sw = SCNNode(geometry: ring); sw.eulerAngles = v3(-0.55, 0, 0); put(sw, 0, 11.8, 0.95, to: n)
        put(box(2.8, 0.12, 0.35, steel, chamfer: 0.05), 0, 0, 0, to: sw)
        for i in 0..<3 {
            let x = 2.0 + CGFloat(i) * 0.55
            rod(v3(x, 9.1, 2.9), v3(x, 10.6, 2.5), 0.08, chrome, to: n)
            let k = SCNSphere(radius: 0.22); k.materials = [black]; put(SCNNode(geometry: k), x, 10.7, 2.5, to: n)
        }
        put(box(1.8, 1.1, 0.2, pbr(.black, rough: 0.2, emissive: UIColor(red: 0.1, green: 0.35, blue: 0.5, alpha: 1)), chamfer: 0.06), -2.3, 9.9, 3.0, to: n)
        // protège-conducteur
        for sx in [-1, 1] as [CGFloat] {
            tube([v3(sx * 3.7, 9.0, 3.3), v3(sx * 3.6, 18.6, 1.9), v3(sx * 3.55, 19.9, 1.0), v3(sx * 3.55, 20.0, -5.6), v3(sx * 3.6, 18.8, -6.5), v3(sx * 3.7, 9.4, -7.4)], 0.28, grey, to: n)
        }
        for i in 0..<7 { put(box(7.0, 0.22, 0.3, grey, chamfer: 0.05), 0, 20.0, 0.9 - CGFloat(i) * 1.08, to: n) }
        let lamp = pbr(.white, rough: 0.2, emissive: UIColor(red: 1, green: 0.95, blue: 0.8, alpha: 1))
        let red = pbr(UIColor(red: 0.8, green: 0.05, blue: 0.04, alpha: 1), rough: 0.3, emissive: UIColor(red: 0.45, green: 0, blue: 0, alpha: 1))
        for sx in [-1, 1] as [CGFloat] {
            let h = cylN(0.62, 0.7, black); h.eulerAngles = v3(.pi / 2, 0, 0); put(h, sx * 3.6, 17.6, 2.7, to: n)
            let g = cylN(0.52, 0.06, lamp); g.eulerAngles = v3(.pi / 2, 0, 0); put(g, sx * 3.6, 17.6, 3.07, to: n)
            put(box(0.5, 1.1, 0.2, red, chamfer: 0.06), sx * 3.6, 17.4, -6.75, to: n)
        }
        put(cylN(0.45, 0.8, pbr(UIColor(red: 1, green: 0.6, blue: 0.05, alpha: 1), rough: 0.2, emissive: UIColor(red: 0.9, green: 0.45, blue: 0, alpha: 1))), 0, 20.55, -4.4, to: n)
        // mât télescopique
        for sx in [-1, 1] as [CGFloat] {
            put(box(0.7, 19.6, 1.2, grey, chamfer: 0.06), sx * 2.75, 10.4, 5.0, to: n)
            put(box(0.5, 18.8, 0.9, steel, chamfer: 0.05), sx * 2.1, 10.2, 5.1, to: n)
            put(cylN(0.34, 9.5, black), sx * 1.45, 5.6, 4.8, to: n); put(cylN(0.2, 9.0, chrome), sx * 1.45, 14.6, 4.8, to: n)
            put(box(0.24, 14, 0.1, black, chamfer: 0.02), sx * 0.6, 12.0, 5.2, to: n)          // chaînes
            rod(v3(sx * 2.7, 6.6, 4.6), v3(sx * 2.7, 5.4, 3.6), 0.25, chrome, to: n)
        }
        for y in [1.3, 9.6, 19.9] as [CGFloat] { put(box(6.2, 0.7, 0.6, grey, chamfer: 0.06), 0, y, 4.5, to: n) }
        // tablier, dosseret et fourches forgées
        for y in [1.7, 4.7] as [CGFloat] { put(box(8.4, 0.85, 0.5, grey, chamfer: 0.06), 0, y, 5.95, to: n) }
        for i in 0..<7 { put(box(0.24, 6.2, 0.24, grey, chamfer: 0.04), -3.9 + CGFloat(i) * 1.3, 8.0, 5.95, to: n) }
        put(box(8.2, 0.35, 0.35, grey, chamfer: 0.06), 0, 11.1, 5.95, to: n)
        for sx in [-1, 1] as [CGFloat] {
            let f = UIBezierPath()
            f.move(to: CGPoint(x: 6.2, y: 5.3)); f.addLine(to: CGPoint(x: 6.6, y: 5.3)); f.addLine(to: CGPoint(x: 6.65, y: 1.3))
            f.addCurve(to: CGPoint(x: 7.1, y: 0.85), controlPoint1: CGPoint(x: 6.65, y: 1.0), controlPoint2: CGPoint(x: 6.8, y: 0.87))
            f.addLine(to: CGPoint(x: 12.5, y: 0.62)); f.addLine(to: CGPoint(x: 12.5, y: 0.5)); f.addLine(to: CGPoint(x: 6.7, y: 0.4))
            f.addCurve(to: CGPoint(x: 6.2, y: 0.9), controlPoint1: CGPoint(x: 6.4, y: 0.4), controlPoint2: CGPoint(x: 6.2, y: 0.55)); f.close()
            put(side(f, width: 1.15, chamfer: 0.05, steel), sx * 2.3, 0, 0, to: n)
        }
    }

    // MARK: Chariot plateforme
    func platformCart(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (6, 10, 10))
        let blue = pbr(UIColor(red: 0.10, green: 0.25, blue: 0.50, alpha: 1), metal: 0.2, rough: 0.35)
        let rubber = pbr(UIColor(white: 0.07, alpha: 1), metal: 0, rough: 0.85)
        let zinc = pbr(UIColor(white: 0.72, alpha: 1), metal: 0.9, rough: 0.3)
        put(box(6, 0.4, 9.6, blue, chamfer: 0.12), 0, 2.2, 0.1, to: n)
        put(box(5.5, 0.12, 9.0, rubber, chamfer: 0.04), 0, 2.45, 0.1, to: n)
        for i in 0..<9 { put(box(5.4, 0.05, 0.12, rubber, chamfer: 0.01), 0, 2.53, -3.9 + CGFloat(i), to: n) }
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] {
            put(wheel(0.8, 0.45, tyre: rubber, rim: zinc), sx * 2.3, 0.8, sz * 3.9 + 0.1, to: n)
            for e in [-0.33, 0.33] as [CGFloat] { put(box(0.07, 1.2, 0.7, zinc, chamfer: 0.02), sx * 2.3 + e, 1.35, sz * 3.9 + 0.1, to: n) }
            put(box(1.1, 0.1, 1.2, zinc, chamfer: 0.02), sx * 2.3, 1.95, sz * 3.9 + 0.1, to: n)
        }
        tube([v3(-2.6, 2.3, -4.5), v3(-2.6, 9.1, -4.75), v3(-2.2, 9.8, -4.8), v3(2.2, 9.8, -4.8), v3(2.6, 9.1, -4.75), v3(2.6, 2.3, -4.5)], 0.17, zinc, to: n)
        rod(v3(-1.5, 9.8, -4.8), v3(1.5, 9.8, -4.8), 0.22, rubber, to: n)
        rod(v3(-2.6, 5.4, -4.6), v3(2.6, 5.4, -4.6), 0.13, zinc, to: n)
    }

    // MARK: Fût métallique 200 L
    func drum(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (6, 8.8, 6))
        let blue = pbr(UIColor(red: 0.05, green: 0.22, blue: 0.52, alpha: 1), metal: 0.35, rough: 0.34)
        let zinc = pbr(UIColor(white: 0.7, alpha: 1), metal: 0.9, rough: 0.3)
        let b = SCNCylinder(radius: 2.85, height: 8.5); b.radialSegmentCount = 48; b.materials = [blue]
        put(SCNNode(geometry: b), 0, 4.3, 0, to: n)
        for y in [0.15, 3.0, 5.8, 8.65] as [CGFloat] {
            let t = SCNTorus(ringRadius: 2.87, pipeRadius: 0.13); t.ringSegmentCount = 48; t.materials = [blue]; put(SCNNode(geometry: t), 0, y, 0, to: n)
        }
        put(cylN(0.42, 0.16, zinc), 1.8, 8.6, 0, to: n); put(cylN(0.22, 0.16, zinc), -1.9, 8.6, 0.4, to: n)
    }
}
