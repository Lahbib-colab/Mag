import SceneKit
import UIKit

// MARK: - Équipements : transpalette, chariot à bacs, armoire ouverte, cartons cerclés, escabeau
// Dessinés à leur taille réelle (1 unité = 10 cm), face d'utilisation vers +Z.

extension SceneBuilder {
    private func paint(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, metal: CGFloat = 0.2, rough: CGFloat = 0.34) -> SCNMaterial {
        pbr(UIColor(red: r, green: g, blue: b, alpha: 1), metal: metal, rough: rough)
    }
    private var zinc: SCNMaterial { pbr(UIColor(white: 0.46, alpha: 1), metal: 0.75, rough: 0.42) }
    private var chrome: SCNMaterial { pbr(UIColor(white: 0.88, alpha: 1), metal: 1, rough: 0.12) }
    private var rubber: SCNMaterial { pbr(UIColor(white: 0.055, alpha: 1), metal: 0, rough: 0.82) }

    /// Profilé rectangulaire entre deux points.
    private func beam(_ a: SCNVector3, _ b: SCNVector3, _ w: CGFloat, _ t: CGFloat, _ m: SCNMaterial, to p: SCNNode) {
        let va = SIMD3<Float>(a.x, a.y, a.z), d = SIMD3<Float>(b.x, b.y, b.z) - va, len = simd_length(d)
        guard len > 0 else { return }
        let n = box(w, CGFloat(len), t, m, chamfer: min(w, t) * 0.2)
        n.simdPosition = va + d / 2
        n.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: d / len)
        p.addChildNode(n)
    }

    private func shape(_ path: UIBezierPath, depth: CGFloat, chamfer: CGFloat, _ m: SCNMaterial) -> SCNNode {
        path.flatness = 0.02
        let g = SCNShape(path: path, extrusionDepth: max(0.03, depth - 2 * chamfer)); g.chamferRadius = chamfer; g.materials = [m]
        return SCNNode(geometry: g)
    }

    /// Roulette pivotante : chape, platine et roue. `h` = hauteur totale.
    private func castor(_ x: CGFloat, _ z: CGFloat, height h: CGFloat, brake: Bool, to p: SCNNode) {
        let r = h * 0.41
        put(wheel(r, r * 0.55, tyre: rubber, rim: zinc), x, r, z, to: p)
        for e in [-1, 1] as [CGFloat] { put(box(0.06, h * 0.62, r * 0.9, zinc, chamfer: 0.02), x + e * r * 0.42, h * 0.62, z, to: p) }
        put(box(r * 1.2, 0.08, r * 1.3, zinc, chamfer: 0.02), x, h - 0.06, z, to: p)
        put(cylN(r * 0.32, h * 0.12, zinc), x, h - 0.12, z, to: p)
        if brake { let b = box(r * 0.7, 0.08, r * 0.8, paint(0.75, 0.1, 0.08), chamfer: 0.02); b.eulerAngles.x = 0.35; put(b, x, h * 0.72, z + r * 0.95, to: p) }
    }

    // MARK: Contenu réel des armoires, chariots et palettes
    /// Case de rangement dans le repère de l'élément ; `face` = côté où l'on lit l'étiquette (+1 : avant).
    struct StowCell { var x: CGFloat; var z: CGFloat; var w: CGFloat; var d: CGFloat; var face: CGFloat = 1 }

    static func shelfCells(width L: CGFloat, depth D: CGFloat) -> [StowCell] {
        let s = L / CGFloat(BinMove.slots)
        return (0..<BinMove.slots).map { StowCell(x: -L / 2 + s * (CGFloat($0) + 0.5), z: 0, w: s * 0.95, d: D) }
    }
    /// Plateau : colonnes 1 à 3 devant, 4 et 5 derrière.
    static func deckCells(width L: CGFloat, depth D: CGFloat) -> [StowCell] {
        let g: CGFloat = 0.15, a = L / 3, b = L / 2
        return (0..<3).map { StowCell(x: -L / 2 + a * (CGFloat($0) + 0.5), z: D / 4, w: a - g, d: D / 2 - g) }
            + (0..<2).map { StowCell(x: L / 2 - b * (CGFloat($0) + 0.5), z: -D / 4, w: b - g, d: D / 2 - g, face: -1) }
    }

    /// Pose bacs et cartons d'un niveau : étiquette avec code (et emplacement pendant un guidage), contour cyan sur celui à prendre.
    private func stow(_ p: SCNNode, _ list: [CartonSpec], cells: [StowCell], base: CGFloat, clear: CGFloat, crates: SCNGeometry, cartonRatio: CGFloat = 0.8, alwaysCrates: Bool = false) {
        guard opts.props else { return }
        let guiding = highlight != nil || !legs.isEmpty
        var placed: [(slot: Int, stack: Int, sp: CartonSpec?)] = []
        var loose = list.filter { $0.slot < 0 }
        if let h = loose.firstIndex(where: { $0.hl }), h >= cells.count { loose.swapAt(h, 0) }
        for (i, sp) in loose.prefix(cells.count).enumerated() { placed.append((i, 0, sp)) }
        for sp in list where sp.slot >= 0 && sp.kind != "pallet" { placed.append((min(sp.slot, cells.count - 1), sp.stack, sp)) }
        if alwaysCrates { for i in cells.indices where !placed.contains(where: { $0.slot == i }) { placed.append((i, 0, nil)) } }
        let floors = CGFloat((placed.map { $0.stack }.max() ?? 0) + 1)
        func height(_ c: StowCell, _ sp: CartonSpec?) -> CGFloat {
            sp?.kind == "carton" ? min(c.w * cartonRatio, clear * 0.92 / floors) : min(min(c.w, c.d * 0.75) * 0.42, clear * 0.8 / floors)
        }
        for q in placed {
            let c = cells[q.slot], isBox = q.sp?.kind == "carton", h = max(0.4, height(c, q.sp))
            var y = base
            for u in placed where u.slot == q.slot && u.stack < q.stack { y += max(0.4, height(c, u.sp)) }
            // Bac 400 × 300 : le petit côté vers l'avant ; il garde ses proportions dans une case plus grande
            let w = isBox ? c.w : min(c.w, c.d * 0.75), d = isBox ? min(c.d, c.w * 1.5) : min(c.d, w * 4 / 3)
            let z = c.z + c.face * (c.d - d) / 2
            let n = SCNNode(); n.eulerAngles.y = c.face < 0 ? .pi : 0; put(n, c.x, y, z, to: p)
            let kx = w / CGFloat(CrateData.width), ky = h / CGFloat(CrateData.height), kz = d / CGFloat(CrateData.depth)
            if isBox {
                put(SCNNode(geometry: cartonGeometry(w, h, d, tone: Int((q.sp?.seed ?? 0).magnitude % 3), printed: false)), 0, h / 2, 0, to: n)
            } else {
                let g = SCNNode(geometry: crates); g.scale = v3(kx, ky, kz); n.addChildNode(g)
            }
            let lm = SCNMaterial(); lm.lightingModel = guiding && q.sp != nil ? .constant : .physicallyBased; lm.roughness.contents = 0.8
            if let sp = q.sp { lm.diffuse.contents = SceneBuilder.labelImage(sp.code, extra: sp.extra, loc: guiding ? sp.loc : "") }
            else { lm.diffuse.contents = UIColor(white: 0.9, alpha: 1) }
            lm.diffuse.mipFilter = .linear; lm.diffuse.maxAnisotropy = 8
            let lw = isBox ? min(w * 0.62, 3.2) : (CGFloat(CrateData.labelW) - 4) * kx
            let label = SCNPlane(width: lw, height: isBox ? min(lw * 0.38, h * 0.7) : (CGFloat(CrateData.labelH) - 3) * ky); label.materials = [lm]
            put(SCNNode(geometry: label), 0, isBox ? h * 0.48 : CGFloat(CrateData.labelY) * ky, (isBox ? d / 2 : CGFloat(CrateData.labelZ) * kz) + 0.03, to: n)
            if q.sp?.hl == true { addOutline(to: n, x: 0, y: 0, z: 0, size: (w, h, d), faces: [1]) }
        }
    }

    private var crateGrey: SCNGeometry { crateGeometry(pbr(UIColor(red: 0.42, green: 0.435, blue: 0.455, alpha: 1), metal: 0, rough: 0.62)) }

    private func level(_ z: Zone, _ i: Int) -> [CartonSpec] { (cartons[z.id] ?? []).filter { min($0.level, max(1, z.levels.count) - 1) == i } }

    /// Étagère visée quand aucun bac précis ne l'est : volume orange translucide.
    private func glowLevel(_ z: Zone, _ i: Int, _ p: SCNNode, y: CGFloat, size: (w: CGFloat, h: CGFloat, d: CGFloat), z cz: CGFloat) {
        guard highlight == z.id, z.levels.indices.contains(i), z.levels[i].id == highlightLevel, !(cartons[z.id]?.contains { $0.hl } ?? false) else { return }
        let hl = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1), m = pbr(hl, rough: 0.5, emissive: hl, alpha: 0.28)
        m.isDoubleSided = true; m.writesToDepthBuffer = false
        put(box(size.w, size.h, size.d, m, chamfer: 0.1), 0, y + size.h / 2, cz, to: p)
    }

    /// Cartons posés sur un chariot plateau ou une palette, dans le sens de la longueur.
    func stowFlatbed(_ z: Zone, _ c: SCNNode, deck: CGFloat) {
        let zw = CGFloat(z.w), zh = CGFloat(z.h), cart = z.type == "cart"
        let n = SCNNode(); if zh > zw { n.eulerAngles = v3(0, .pi / 2, 0) }; c.addChildNode(n)
        let L = max(zw, zh) * (cart ? 0.88 : 0.98), D = min(zw, zh) * (cart ? 0.9 : 0.98)
        stow(n, level(z, 0), cells: SceneBuilder.deckCells(width: L, depth: D), base: deck, clear: 12, crates: crateGrey, cartonRatio: 0.75)
    }

    /// Angle de caméra face à l'élément. Sur un plateau, on se place du côté du carton visé.
    func stowFacing(_ z: Zone) -> (yaw: Float, both: Bool) {
        var y = -Float(z.rot) * .pi / 180
        if z.isFlatbed {
            if z.h > z.w { y += .pi / 2 }
            if let t = cartons[z.id]?.first(where: { $0.hl }), t.slot >= 3 { y += .pi }
        }
        return (y, false)
    }

    // MARK: Transpalette manuel (fourches vers +Z)
    /// La longueur des fourches s'adapte à celle de l'élément ; largeur réelle 54 cm, fourches de 16 cm.
    func palletTruck(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = SCNNode(); n.scale = v3(zw / 5.5, H / 12.3, 1); c.addChildNode(n)
        let red = paint(0.78, 0.07, 0.05, metal: 0.15, rough: 0.30), dark = paint(0.10, 0.10, 0.11, metal: 0.5, rough: 0.45)
        let steel = pbr(UIColor(white: 0.50, alpha: 1), metal: 0.9, rough: 0.34)
        let poly = paint(0.86, 0.52, 0.10, metal: 0, rough: 0.42)                 // galets polyuréthane
        let z0 = -zh / 2 + 3.4, zt = zh / 2, pz = z0 - 1.75                       // talon, pointe, axe de la pompe

        for sx in [-1, 1] as [CGFloat] {
            let f = SCNNode(); f.position = v3(sx * 1.9, 0, 0); n.addChildNode(f)
            // dessus de fourche : pointe effilée, ouverture au-dessus des galets
            let top = UIBezierPath()
            top.move(to: CGPoint(x: -0.8, y: z0 - 0.2)); top.addLine(to: CGPoint(x: -0.8, y: zt - 1.5))
            top.addCurve(to: CGPoint(x: -0.32, y: zt - 0.06), controlPoint1: CGPoint(x: -0.8, y: zt - 0.8), controlPoint2: CGPoint(x: -0.62, y: zt - 0.12))
            top.addQuadCurve(to: CGPoint(x: 0.32, y: zt - 0.06), controlPoint: CGPoint(x: 0, y: zt + 0.05))
            top.addCurve(to: CGPoint(x: 0.8, y: zt - 1.5), controlPoint1: CGPoint(x: 0.62, y: zt - 0.12), controlPoint2: CGPoint(x: 0.8, y: zt - 0.8))
            top.addLine(to: CGPoint(x: 0.8, y: z0 - 0.2)); top.close()
            top.append(UIBezierPath(roundedRect: CGRect(x: -0.5, y: zt - 3.45, width: 1.0, height: 2.0), cornerRadius: 0.16)); top.usesEvenOddFillRule = true
            let plate = shape(top, depth: 0.12, chamfer: 0.045, red); plate.eulerAngles.x = .pi / 2; put(plate, 0, 0.84, 0, to: f)
            // flancs pliés, relevés vers la pointe
            for e in [-0.75, 0.75] as [CGFloat] {
                let s = UIBezierPath()
                s.move(to: CGPoint(x: z0 - 0.2, y: 0.34)); s.addLine(to: CGPoint(x: z0 - 0.2, y: 0.86)); s.addLine(to: CGPoint(x: zt - 1.35, y: 0.86)); s.addLine(to: CGPoint(x: zt - 1.0, y: 0.62)); s.addLine(to: CGPoint(x: zt - 1.5, y: 0.34)); s.close()
                let w = shape(s, depth: 0.09, chamfer: 0.02, red); w.eulerAngles.y = -.pi / 2; put(w, e, 0, 0, to: f)
            }
            let nose = UIBezierPath(roundedRect: CGRect(x: -0.52, y: zt - 1.15, width: 1.04, height: 1.0), cornerRadius: 0.42)
            let ns = shape(nose, depth: 0.3, chamfer: 0.12, red); ns.eulerAngles.x = .pi / 2; put(ns, 0, 0.68, 0, to: f)
            // boggie : deux galets, flasques et axes boulonnés
            for z in [zt - 2.85, zt - 2.02] {
                let g = cylN(0.39, 0.92, poly); g.eulerAngles.z = .pi / 2; put(g, 0, 0.40, z, to: f)
                let h = cylN(0.17, 0.96, steel); h.eulerAngles.z = .pi / 2; put(h, 0, 0.40, z, to: f)
                let a = cylN(0.075, 1.62, chrome); a.eulerAngles.z = .pi / 2; put(a, 0, 0.40, z, to: f)
            }
            for e in [-0.55, 0.55] as [CGFloat] { put(box(0.09, 0.34, 1.25, steel, chamfer: 0.04), e, 0.42, zt - 2.43, to: f) }
            let entry = cylN(0.15, 0.8, poly); entry.eulerAngles.z = .pi / 2; put(entry, 0, 0.42, zt - 0.85, to: f)
            // tringle de levage sous la fourche
            beam(v3(0, 0.55, z0 - 0.1), v3(0, 0.46, zt - 3.0), 0.22, 0.12, steel, to: f)
            put(box(0.42, 0.3, 0.4, dark, chamfer: 0.06), 0, 0.5, zt - 3.2, to: f)
            for i in 1...2 { put(box(1.42, 0.1, 0.16, red, chamfer: 0.02), 0, 0.40, z0 + (zt - 3.6 - z0) * CGFloat(i) / 3, to: f) }      // traverses
            // peinture usée par les palettes
            let wear = SCNPlane(width: 1.4, height: zh * 0.42), wm = SCNMaterial()
            wm.lightingModel = .physicallyBased; wm.diffuse.contents = PropTex.scuffs(sx > 0 ? 1 : 2); wm.metalness.contents = 0.7; wm.roughness.contents = 0.5; wm.writesToDepthBuffer = false
            wear.materials = [wm]
            let wn = SCNNode(geometry: wear); wn.eulerAngles.x = -.pi / 2; wn.castsShadow = false; put(wn, 0, 0.912, (z0 + zt - 3.5) / 2, to: f)
            // talon : gousset soudé entre la fourche et le tablier
            let q = UIBezierPath()
            q.move(to: CGPoint(x: z0 - 0.45, y: 0.4)); q.addLine(to: CGPoint(x: z0 + 1.5, y: 0.86))
            q.addCurve(to: CGPoint(x: z0 - 0.15, y: 3.2), controlPoint1: CGPoint(x: z0 + 0.5, y: 1.0), controlPoint2: CGPoint(x: z0 - 0.05, y: 1.7))
            q.addLine(to: CGPoint(x: z0 - 0.45, y: 3.2)); q.close()
            let gs = shape(q, depth: 0.14, chamfer: 0.03, red); gs.eulerAngles.y = -.pi / 2; put(gs, sx * 0.68, 0, 0, to: f)
        }

        // tablier trapézoïdal et chaise
        let ap = UIBezierPath()
        ap.move(to: CGPoint(x: -2.68, y: 0.4)); ap.addLine(to: CGPoint(x: -2.68, y: 1.5)); ap.addCurve(to: CGPoint(x: -1.25, y: 4.5), controlPoint1: CGPoint(x: -2.5, y: 2.9), controlPoint2: CGPoint(x: -1.6, y: 3.6))
        ap.addQuadCurve(to: CGPoint(x: 1.25, y: 4.5), controlPoint: CGPoint(x: 0, y: 4.85))
        ap.addCurve(to: CGPoint(x: 2.68, y: 1.5), controlPoint1: CGPoint(x: 1.6, y: 3.6), controlPoint2: CGPoint(x: 2.5, y: 2.9)); ap.addLine(to: CGPoint(x: 2.68, y: 0.4)); ap.close()
        put(shape(ap, depth: 0.3, chamfer: 0.08, red), 0, 0, z0 - 0.4, to: n)
        put(box(5.0, 0.55, 0.7, red, chamfer: 0.12), 0, 0.85, z0 - 0.75, to: n)
        for sx in [-1, 1] as [CGFloat] { beam(v3(sx * 1.05, 4.3, z0 - 0.5), v3(sx * 0.7, 4.3, pz - 0.2), 0.16, 0.5, red, to: n) }
        put(box(1.7, 0.28, 1.6, red, chamfer: 0.1), 0, 4.42, z0 - 1.2, to: n)
        let sticker = SCNPlane(width: 1.7, height: 0.95), sm = SCNMaterial(); sm.lightingModel = .physicallyBased; sm.diffuse.contents = PropTex.capacity(); sm.roughness.contents = 0.45
        sticker.materials = [sm]; put(SCNNode(geometry: sticker), 0, 2.9, z0 - 0.24, to: n)

        // bloc hydraulique : corps, réservoir, vérin principal, pompe et ressort
        put(box(1.35, 0.9, 1.35, dark, chamfer: 0.22), 0, 2.0, pz, to: n)
        put(cylN(0.56, 1.5, dark), 0, 3.0, pz, to: n); put(cylN(0.62, 0.16, steel), 0, 3.72, pz, to: n)
        put(cylN(0.31, 0.7, chrome), 0, 4.0, pz, to: n)
        put(cylN(0.40, 1.3, dark), -0.72, 2.75, pz + 0.1, to: n)
        put(cylN(0.15, 1.5, chrome), 0.62, 2.9, pz - 0.45, to: n)
        for i in 0..<6 {
            let t = SCNTorus(ringRadius: 0.24, pipeRadius: 0.045); t.ringSegmentCount = 18; t.pipeSegmentCount = 8; t.materials = [steel]
            put(SCNNode(geometry: t), 0.62, 2.55 + CGFloat(i) * 0.17, pz - 0.45, to: n)
        }
        // roues directrices jumelées, fusée et carters
        for sx in [-1, 1] as [CGFloat] {
            put(wheel(0.95, 0.5, tyre: rubber, rim: zinc, bolts: true), sx * 0.66, 0.95, pz, to: n)
            put(box(0.1, 1.1, 0.7, dark, chamfer: 0.04), sx * 0.34, 1.45, pz, to: n)
        }
        let ax = cylN(0.16, 2.0, chrome); ax.eulerAngles.z = .pi / 2; put(ax, 0, 0.95, pz, to: n)
        // articulation du timon
        for sx in [-1, 1] as [CGFloat] { put(box(0.16, 1.0, 0.75, dark, chamfer: 0.07), sx * 0.42, 3.15, pz - 0.75, to: n) }
        let pin = cylN(0.12, 1.15, chrome); pin.eulerAngles.z = .pi / 2; put(pin, 0, 3.35, pz - 0.85, to: n)

        // timon et poignée en boucle, levier à trois positions
        let foot = v3(0, 3.35, pz - 0.85), knee = v3(0, 4.2, pz - 0.98), neck = v3(0, 9.55, pz - 1.35)
        tube([foot, knee, neck], 0.23, red, to: n)
        rod(v3(0.0, 4.3, pz - 1.24), v3(0.0, 9.4, pz - 1.6), 0.045, chrome, to: n)          // commande de descente
        put(box(0.72, 0.8, 0.5, rubber, chamfer: 0.18), 0, 9.65, pz - 1.36, to: n)
        var loop: [SCNVector3] = []
        for i in 0...20 {       // contour ovale fermé, pincé vers le timon
            let a = -CGFloat.pi / 2 + CGFloat(i) / 20 * 2 * .pi, w = 1.05 * (0.72 + 0.28 * min(1, (sin(a) + 1)))
            loop.append(v3(cos(a) * w, 10.95 + sin(a) * 1.15, pz - 1.45 - sin(a) * 0.08))
        }
        tube(loop, 0.17, rubber, to: n)
        rod(v3(-0.62, 12.08, pz - 1.53), v3(0.62, 12.08, pz - 1.53), 0.2, rubber, to: n)
        beam(v3(0, 10.0, pz - 1.36), v3(0.12, 11.35, pz - 1.22), 0.16, 0.07, chrome, to: n)
        let knob = SCNSphere(radius: 0.17); knob.materials = [red]; put(SCNNode(geometry: knob), 0.13, 11.42, pz - 1.21, to: n)
    }

    // MARK: Chariot à bacs
    func binCart(_ z: Zone, _ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (14, 14, 6))
        let blue = paint(0.09, 0.24, 0.48)
        let g = crateGrey, x0: CGFloat = 0.6      // la poignée occupe le côté gauche
        for sx in [-1, 1] as [CGFloat] { for sz in [-1, 1] as [CGFloat] {
            castor(x0 + sx * 5.7, sz * 2.1, height: 1.7, brake: sx < 0 && sz > 0, to: n)
            beam(v3(x0 + sx * 6.25, 1.7, sz * 2.6), v3(x0 + sx * 6.25, 13.4, sz * 2.6), 0.3, 0.3, blue, to: n)
            put(box(0.34, 0.1, 0.34, rubber, chamfer: 0.03), x0 + sx * 6.25, 13.45, sz * 2.6, to: n)
        } }
        for sx in [-1, 1] as [CGFloat] { for y in [2.0, 13.1] as [CGFloat] { beam(v3(x0 + sx * 6.25, y, -2.6), v3(x0 + sx * 6.25, y, 2.6), 0.24, 0.3, blue, to: n) } }
        beam(v3(x0 - 6.25, 13.1, -2.6), v3(x0 + 6.25, 13.1, -2.6), 0.24, 0.3, blue, to: n)
        // plateaux légèrement inclinés vers l'opérateur ; les bacs font partie du chariot, même vides
        let levels = max(1, z.levels.count), pitch = 11.7 / CGFloat(levels)
        for k in 0..<levels {
            let t = SCNNode(); t.position = v3(x0, 2.2 + CGFloat(k) * pitch, 0); t.eulerAngles.x = k == 0 ? 0 : 0.13; n.addChildNode(t)
            put(box(12.3, 0.12, 5.2, zinc, chamfer: 0.03), 0, 0, 0, to: t)
            put(box(12.3, 0.24, 0.1, zinc, chamfer: 0.03), 0, 0.0, 2.62, to: t); put(box(12.3, 0.5, 0.1, zinc, chamfer: 0.03), 0, 0.2, -2.62, to: t)
            stow(t, level(z, k), cells: SceneBuilder.shelfCells(width: 12.1, depth: 5.0), base: 0.14, clear: pitch - 0.9, crates: g, alwaysCrates: true)
            glowLevel(z, k, t, y: 0.1, size: (12.2, pitch - 1.0, 5.0), z: 0)
        }
        tube([v3(x0 - 6.3, 8.6, -2.2), v3(x0 - 7.2, 9.0, -2.2), v3(x0 - 7.35, 9.4, -1.9), v3(x0 - 7.35, 9.4, 1.9), v3(x0 - 7.2, 9.0, 2.2), v3(x0 - 6.3, 8.6, 2.2)], 0.15, zinc, to: n)
        rod(v3(x0 - 7.35, 9.4, -1.5), v3(x0 - 7.35, 9.4, 1.5), 0.2, rubber, to: n)
    }

    // MARK: Armoire de stockage, portes ouvertes (vers +Z)
    func openCabinet(_ z: Zone, _ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (12.8, 20, 11))
        let body = paint(0.62, 0.65, 0.68, metal: 0.3, rough: 0.42), door = paint(0.11, 0.30, 0.52, metal: 0.25, rough: 0.38), inside = paint(0.50, 0.52, 0.54, metal: 0.2, rough: 0.6)
        let cz: CGFloat = -5.5 + 2.35, D: CGFloat = 4.6, W: CGFloat = 12      // caisson au fond, débattement des portes devant
        for sx in [-1, 1] as [CGFloat] { put(box(0.12, 19.3, D, body, chamfer: 0.03), sx * (W / 2 - 0.06), 10.2, cz, to: n) }
        put(box(W, 0.14, D, body, chamfer: 0.04), 0, 19.9, cz, to: n)
        put(box(W, 19.3, 0.1, inside, chamfer: 0.02), 0, 10.2, cz - D / 2 + 0.05, to: n)
        put(box(W - 0.3, 0.7, D - 0.4, rubber, chamfer: 0.05), 0, 0.35, cz - 0.1, to: n)
        // étagères : une par niveau, garnies de leurs vrais bacs et cartons
        let g = crateGrey, levels = max(1, z.levels.count), pitch = 19.1 / CGFloat(levels)
        for k in 0..<levels {
            let y = 0.8 + CGFloat(k) * pitch
            put(box(W - 0.26, 0.16, D - 0.35, inside, chamfer: 0.03), 0, y, cz + 0.02, to: n)
            put(box(W - 0.26, 0.3, 0.08, inside, chamfer: 0.02), 0, y - 0.06, cz + D / 2 - 0.18, to: n)
            let shelf = SCNNode(); put(shelf, 0, y + 0.08, cz, to: n)
            stow(shelf, level(z, k), cells: SceneBuilder.shelfCells(width: W - 0.5, depth: D - 0.6), base: 0, clear: pitch - 0.35, crates: g)
            glowLevel(z, k, shelf, y: 0.05, size: (W - 0.5, pitch - 0.5, D - 0.5), z: 0)
        }
        if opts.labels {      // nom de l'armoire sur le bandeau
            let t = SCNText(string: z.label, extrusionDepth: 0.05); t.font = .boldSystemFont(ofSize: 2); t.flatness = 0.05; t.materials = [pbr(.white, rough: 0.5)]
            let tn = SCNNode(geometry: t), (mn, mx) = tn.boundingBox, s = min(0.6, 11 / max(0.1, CGFloat(mx.x - mn.x)))
            put(box(W, 1.5, 0.12, door, chamfer: 0.03), 0, 20.6, cz + D / 2 - 0.06, to: n)
            tn.pivot = SCNMatrix4MakeTranslation((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, 0); tn.scale = v3(s, s, s)
            put(tn, 0, 20.6, cz + D / 2 + 0.02, to: n)
        }
        // portes ouvertes à 95°, renforts, charnières, serrure et poignée
        for sx in [-1, 1] as [CGFloat] {
            let hinge = SCNNode(); hinge.position = v3(sx * (W / 2), 0, cz + D / 2); hinge.eulerAngles.y = Float(sx) * 1.66; n.addChildNode(hinge)
            let w = W / 2 - 0.05, m = -sx * w / 2        // la porte fermée irait vers le centre
            put(box(w, 18.9, 0.16, door, chamfer: 0.04), m, 10.2, 0.08, to: hinge)
            for e in [m - w * 0.42, m + w * 0.42] { put(box(0.35, 18.2, 0.16, door, chamfer: 0.04), e, 10.2, -0.06, to: hinge) }
            for y in [1.6, 10.2, 18.8] as [CGFloat] { put(box(w * 0.86, 0.35, 0.16, door, chamfer: 0.04), m, y, -0.06, to: hinge) }
            for y in [3.0, 10.2, 17.4] as [CGFloat] { put(cylN(0.1, 0.9, zinc), 0, y, 0.02, to: hinge) }
            for i in 0..<5 { put(box(1.8, 0.1, 0.03, rubber, chamfer: 0), m, 17.0 + CGFloat(i) * 0.28, 0.17, to: hinge) }      // aérations
            if sx > 0 {
                put(box(0.5, 1.7, 0.1, rubber, chamfer: 0.05), -w + 0.5, 10.4, 0.2, to: hinge)
                let h = cylN(0.09, 1.2, chrome); put(h, -w + 0.5, 10.4, 0.36, to: hinge)
            }
        }
    }

    // MARK: Cartons cerclés
    /// Feuillard autour d'un paquet : `across` ceinture la largeur, sinon la profondeur.
    private func strap(_ p: SCNNode, at o: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, d: CGFloat, across: Bool, _ m: SCNMaterial, _ seal: SCNMaterial) {
        let s: CGFloat = 0.16, t: CGFloat = 0.03, L = across ? w : d
        let g = SCNNode(); g.eulerAngles.y = across ? .pi / 2 : 0; g.position = across ? v3(0, y, o) : v3(o, y, 0); p.addChildNode(g)
        for q in [t / 2, h - t / 2] { put(box(s, t, L + 2 * t, m, chamfer: 0), 0, q + (q > t ? t : -0.0), 0, to: g) }
        for e in [-1, 1] as [CGFloat] {
            put(box(s, h + t, t, m, chamfer: 0), 0, h / 2, e * (L / 2 + t / 2), to: g)
            put(box(s * 1.8, 0.02, s * 1.6, m, chamfer: 0), 0, h + t * 1.6, e * (L / 2 - s), to: g)      // protège-angle
        }
        put(box(s * 1.35, 0.42, 0.05, seal, chamfer: 0.01), 0, h * 0.62, L / 2 + t + 0.02, to: g)          // chape
    }

    /// Packs de cartons cerclés, empilés sur palette.
    func strappedCartons(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        euroPallet(c, zw, zh)
        let y0: CGFloat = 1.44, h = max(1.5, H - y0), ny = max(1, Int((h / 3.4).rounded())), ph = h / CGFloat(ny)
        let m = paint(0.08, 0.42, 0.24, metal: 0, rough: 0.32), seal = zinc, w = zw - 0.35, d = zh - 0.35
        for i in 0..<ny {
            let p = SCNNode(); p.position = v3((i % 2 == 0 ? 1 : -1) * 0.05, y0 + CGFloat(i) * ph, (i % 3 == 0 ? 1 : -1) * 0.05); p.eulerAngles.y = Float(i % 3 - 1) * 0.008; c.addChildNode(p)
            cartonLayers(p, w, d, from: 0, height: ph - 0.06, jitter: 0, ragged: false)
            let k = max(2, Int((w / 5).rounded()))
            for j in 0..<k { strap(p, at: -w / 2 + w * (CGFloat(j) + 0.5) / CGFloat(k) + 0.35, y: 0, w: w, h: ph - 0.05, d: d, across: false, m, seal) }
            strap(p, at: 0.3, y: 0, w: w, h: ph - 0.05, d: d, across: true, m, seal)
        }
    }

    /// Paquets de cartons pliés à plat, cerclés, empilés sur palette.
    func flatCartons(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        euroPallet(c, zw, zh)
        let y0: CGFloat = 1.44, h = max(1, H - y0), ny = max(1, Int((h / 2.2).rounded())), ph = h / CGFloat(ny), w = zw - 0.5, d = zh - 0.5
        let m = pbr(UIColor(white: 0.92, alpha: 1), metal: 0, rough: 0.4)
        for i in 0..<ny {
            let p = SCNNode(); p.position = v3((i % 2 == 0 ? 1 : -1) * 0.08, y0 + CGFloat(i) * ph, 0); p.eulerAngles.y = Float(i % 3 - 1) * 0.015; c.addChildNode(p)
            let g = SCNBox(width: w, height: ph - 0.07, length: d, chamferRadius: 0)
            func mat(_ img: UIImage) -> SCNMaterial { let q = pbr(.white, metal: 0, rough: 0.9); q.diffuse.contents = img; q.diffuse.mipFilter = .linear; q.diffuse.maxAnisotropy = 8; return q }
            let edge = mat(PropTex.flatEdges(i)), top = mat(PropTex.carton(.plain, aspect: w / d, tone: i))
            g.materials = [edge, edge, edge, edge, top, top]
            put(SCNNode(geometry: g), 0, (ph - 0.07) / 2, 0, to: p)
            for x in [-0.26, 0.26] as [CGFloat] { strap(p, at: x * w, y: 0, w: w, h: ph - 0.06, d: d, across: false, m, zinc) }
        }
    }

    // MARK: Escabeau (montée côté +Z)
    func stepLadder(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let n = scaled(c, zw, H, zh, nominal: (5.4, 16, 9.5))
        let alu = pbr(UIColor(white: 0.78, alpha: 1), metal: 0.85, rough: 0.36), yellow = paint(0.96, 0.74, 0.04, metal: 0, rough: 0.45)
        let yT: CGFloat = 9.6, zF: CGFloat = 4.4, zP: CGFloat = 0.5       // hauteur de la plateforme, pied et tête de l'échelle
        for sx in [-1, 1] as [CGFloat] {
            beam(v3(sx * 2.35, 0.3, zF), v3(sx * 1.95, yT, zP), 0.22, 0.62, alu, to: n)                       // montants
            beam(v3(sx * 1.75, yT - 0.3, -1.5), v3(sx * 2.35, 0.3, -4.3), 0.22, 0.42, alu, to: n)           // pieds arrière
            for z in [zF, -4.3] { put(box(0.42, 0.42, 0.85, rubber, chamfer: 0.1), sx * 2.36, 0.21, z, to: n) }
            beam(v3(sx * 2.16, 5.0, 2.45), v3(sx * 2.1, 5.0, -2.85), 0.06, 0.24, zinc, to: n)               // compas de sécurité
            let hinge = cylN(0.24, 0.3, rubber); hinge.eulerAngles.z = .pi / 2; put(hinge, sx * 2.0, yT - 0.35, -0.6, to: n)
            // garde-corps
            tube([v3(sx * 1.95, yT, 0.2), v3(sx * 1.95, 14.6, -0.7), v3(sx * 1.75, 15.5, -0.95), v3(sx * 1.3, 15.8, -1.05), v3(0, 15.8, -1.05)], 0.15, alu, to: n)
        }
        for i in 1...3 {       // marches antidérapantes
            let k = CGFloat(i) / 4, y = yT * k, z = zF + (zP - zF) * k, w = 2 * (2.35 - 0.4 * k) - 0.2
            put(box(w, 0.26, 1.05, alu, chamfer: 0.06), 0, y, z, to: n)
            for r in 0..<4 { put(box(w - 0.3, 0.05, 0.1, rubber, chamfer: 0.01), 0, y + 0.14, z - 0.36 + CGFloat(r) * 0.24, to: n) }
            put(box(w, 0.27, 0.1, yellow, chamfer: 0.03), 0, y, z + 0.52, to: n)
        }
        put(box(3.95, 0.32, 2.7, alu, chamfer: 0.1), 0, yT, -0.35, to: n)                                       // plateforme
        for r in 0..<9 { put(box(3.6, 0.05, 0.12, rubber, chamfer: 0.01), 0, yT + 0.18, -1.45 + CGFloat(r) * 0.27, to: n) }
        put(box(3.95, 0.33, 0.1, yellow, chamfer: 0.03), 0, yT, 1.02, to: n)
        beam(v3(-2.1, 3.4, -3.35), v3(2.1, 3.4, -3.35), 0.2, 0.2, alu, to: n); beam(v3(-1.95, 6.6, -2.4), v3(1.95, 6.6, -2.4), 0.2, 0.2, alu, to: n)
        beam(v3(-2.05, 3.5, -3.4), v3(1.9, 6.5, -2.45), 0.05, 0.16, zinc, to: n); beam(v3(2.05, 3.5, -3.4), v3(-1.9, 6.5, -2.45), 0.05, 0.16, zinc, to: n)
        rod(v3(-1.85, 12.8, -0.4), v3(1.85, 12.8, -0.4), 0.12, alu, to: n)
        put(box(3.0, 0.9, 1.5, yellow, chamfer: 0.15), 0, 13.3, -1.2, to: n)                                    // tablette porte-outils
        put(box(2.7, 0.2, 1.2, rubber, chamfer: 0.05), 0, 13.7, -1.2, to: n)
    }
}
